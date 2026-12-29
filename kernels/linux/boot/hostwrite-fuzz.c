// SPDX-License-Identifier: 0BSD
// Concurrent fuzzer for hostfs (T-230, T-270, T-273, T-274). Each round runs
// random pwrite, O_APPEND, mmap, pread, fsync, fstat, and ftruncate calls on a
// shared file (alternating mmap and buffered paths) while another thread calls
// stat on a hard link and sync, and a second mount writes or replaces the file.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define PG	4096
#define MOST	(24 * PG)

enum { BEFORE = 1, AFTER = 2 };
enum what { NOTHING, WRITES, REPLACES };

static unsigned char old[MOST], mine[MOST], theirs[MOST], got[MOST + PG], buf[MOST];
static unsigned char when[MOST];
static unsigned char stored[MOST / PG];
static long old_size, size;
static enum what did;
static long at, len;
static long rounds, calls;
static atomic_int stop;

static long now_ms(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static void *others(void *unused)
{
	struct stat st;

	(void)unused;
	while (!atomic_load(&stop)) {
		if (random() % 4)
			stat("/h/f.two", &st);
		else
			sync();
		usleep(random() % 3000);
	}
	return NULL;
}

static int can_be(long i, unsigned char v)
{
	int w = when[i], touched = did == WRITES && i >= at && i < at + len;

	if (w && v == mine[i])
		return 1;
	if ((w & AFTER) || (w && !touched))
		return 0;
	if (touched && v == theirs[i])
		return 1;
	return !w && v == old[i] && (!touched || stored[i / PG]);
}

static int look(const char *who, const unsigned char *b, long from, long n, int final)
{
	for (long i = 0; i < n; i++) {
		if (can_be(from + i, b[i]) || (!final && !when[from + i] && b[i] == old[from + i]))
			continue;
		printf("hostwrite: fuzz: round %ld call %ld: %s has %02x at %ld (want %02x/%02x)\n",
		       rounds, calls, who, b[i], from + i, mine[from + i], theirs[from + i]);
		return -1;
	}
	return 0;
}

static void wrote(long from, const unsigned char *b, long n)
{
	memcpy(mine + from, b, n);
	memset(when + from, did ? AFTER : BEFORE, n);
	for (long i = size; i < from; i++) {
		mine[i] = 0;
		when[i] |= did ? AFTER : BEFORE;
	}
	if (from + n > size)
		size = from + n;
}

static long some(void)
{
	return 1 + (random() % 4 ? random() % 300 : random() % (3 * PG));
}

static int host_acts(void)
{
	enum what w = (random() % 2) ? WRITES : REPLACES;
	int fd, r = 0;

	at = random() % old_size;
	len = old_size - at < 600 ? old_size - at : 1 + random() % 600;
	if (w == WRITES) {
		for (long i = at; i < at + len; i++)
			theirs[i] = 0x40 | (random() & 0x3f);
		fd = open("/h2/f", O_WRONLY);
		r = fd < 0 || pwrite(fd, theirs + at, len, at) != len || close(fd);
	} else {
		r = rename("/h2/f", "/h2/f.old");
		fd = open("/h2/f", O_WRONLY | O_CREAT | O_EXCL, 0644);
		r |= fd < 0 || write(fd, "another file", 12) != 12 || close(fd);
	}
	did = w;
	return r;
}

static int guest_acts(int fd, int end, unsigned char *m, int with_host)
{
	long o = random() % (MOST - 3 * PG - 300), n = some(), r;
	struct stat st;

	calls++;
	for (long i = 0; i < n; i++)
		buf[i] = 0x80 | random();
	switch (random() % 12) {
	case 0: case 1: case 2: case 3:
		if (pwrite(fd, buf, n, o) != n)
			return -1;
		wrote(o, buf, n);
		return 0;
	case 4: case 5:
		if (size + n > MOST)
			return 0;
		o = size;
		if (write(end, buf, n) != n)
			return -1;
		wrote(o, buf, n);
		return 0;
	case 6:
		if (!m || o + n > size)
			return 0;
		memcpy(m + o, buf, n);
		wrote(o, buf, n);
		memset(stored + o / PG, 1, (o + n - 1) / PG - o / PG + 1);
		return random() % 3 ? 0 : msync(m, MOST, MS_ASYNC);
	case 7: case 8:
		r = pread(fd, got, n, o);
		if (r != (o >= size ? 0 : o + n > size ? size - o : n)) {
			printf("hostwrite: fuzz: round %ld call %ld: read %ld+%ld gave %ld (size %ld)\n",
			       rounds, calls, o, n, r, size);
			return -1;
		}
		return look("guest", got, o, r, 0);
	case 9:
		return random() % 2 ? fsync(fd) : fdatasync(end);
	case 10:
		if (fstat(fd, &st) || st.st_size != size) {
			printf("hostwrite: fuzz: round %ld call %ld: fstat %ld (size %ld)\n",
			       rounds, calls, (long)st.st_size, size);
			return -1;
		}
		return 0;
	default:
		if (random() % 2) {
			usleep(random() % 15000);
			return 0;
		}
		if (with_host || random() % 2)
			return close(dup(fd));
		o = random() % 2 ? o : size;
		if (ftruncate(fd, o))
			return -1;
		for (long i = o; i < size; i++) {
			mine[i] = 0;
			when[i] = BEFORE;
		}
		wrote(o, buf, 0);
		size = o;
		return 0;
	}
}

static int check_end(void)
{
	const char *name = did == REPLACES ? "/h2/f.old" : "/h2/f";
	int fd = open(name, O_RDONLY), r = fd < 0 ? -1 : read(fd, got, sizeof(got));

	if (fd >= 0)
		close(fd);
	if (r != size) {
		printf("hostwrite: fuzz: round %ld: %s has %d bytes, want %ld\n", rounds, name, r, size);
		return -1;
	}
	if (did == REPLACES) {
		did = NOTHING;
		if (look("host", got, 0, r, 1))
			return -1;
		fd = open("/h2/f", O_RDONLY);
		r = fd < 0 ? -1 : read(fd, buf, sizeof(buf));
		if (fd >= 0)
			close(fd);
		if (r != 12 || memcmp(buf, "another file", 12)) {
			printf("hostwrite: fuzz: round %ld: replacement file corrupted\n", rounds);
			return -1;
		}
		return 0;
	}
	return look("host", got, 0, r, 1);
}

static int a_round(void)
{
	int with_host = random() % 2, n = 5 + random() % 40, turn = random() % n, fd, end, r = 0;
	unsigned char *m;

	rounds++;
	did = NOTHING;
	memset(when, 0, sizeof(when));
	memset(stored, 0, sizeof(stored));
	unlink("/h2/f.old");
	unlink("/h/f.two");
	unlink("/h/f");
	old_size = size = 1 + random() % (MOST / 2);
	for (long i = 0; i < size; i++)
		old[i] = 0x20 | (random() & 0x1f);
	memset(old + size, 0, MOST - size);
	fd = open("/h2/f", O_WRONLY | O_CREAT, 0644);
	if (fd < 0 || write(fd, old, size) != size || close(fd))
		return -1;
	fd = open("/h/f", O_RDWR);
	end = open("/h/f", O_WRONLY | O_APPEND);
	m = (rounds % 2) ? mmap(NULL, MOST, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0) : NULL;
	if (fd < 0 || end < 0 || m == MAP_FAILED)
		return -1;
	if (!with_host && link("/h/f", "/h/f.two"))
		return -1;
	for (int i = 0; i < n && !r; i++) {
		if (with_host && i == turn)
			r = host_acts();
		if (!r)
			r = guest_acts(fd, end, m, with_host);
	}
	if (m)
		munmap(m, MOST);
	r |= close(fd) | close(end);
	return r || check_end();
}

int main(void)
{
	long seconds = atoi(getenv("seconds") ?: "5"), end;
	int bad = 1, fd;
	pthread_t t;

	mkdir("/dev", 0755);
	mkdir("/h", 0755);
	mkdir("/h2", 0755);
	mount("dev", "/dev", "devtmpfs", 0, NULL);
	fd = open("/dev/console", O_RDWR);
	for (int i = 0; i < 3; i++)
		dup2(fd, i);
	setvbuf(stdout, NULL, _IONBF, 0);
	srandom(atoi(getenv("seed") ?: "42"));
	if (mount("none", "/h", "hostfs", 0, "/") ||
	    (mount("none", "/h2", "hostfs", 0, "/,writethrough") && mount("none", "/h2", "hostfs", 0, "/"))) {
		printf("hostwrite: fuzz: no hostfs: %s\n", strerror(errno));
	} else if (pthread_create(&t, NULL, others, NULL) != 0) {
		printf("hostwrite: fuzz: pthread_create failed\n");
	} else {
		end = now_ms() + seconds * 1000;
		for (bad = 0; !bad && now_ms() < end;)
			bad = a_round();
		atomic_store(&stop, 1);
		pthread_join(t, NULL);
		printf("hostwrite: fuzz: %ld rounds with %ld calls\n", rounds, calls);
	}
	printf("\n%s\n", bad ? "PODOS-BOOT-FAIL" : "PODOS-BOOT-OK");
	reboot(RB_POWER_OFF);
	return 0;
}
