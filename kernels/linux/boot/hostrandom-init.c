// SPDX-License-Identifier: 0BSD
// The /init of the boot "random" of hostwrite.sh (T-230): random calls on one file of
// a share, in rounds. A round begins with a known file and ends when each program of the
// guest has closed it. Then each byte on the host must be one that can be there.
//
// The guest writes at any place, adds to the end through an FD of its own, stores to a
// mapping, reads, cuts, waits, and calls fsync() and stat(). Beside that a thread looks
// at the second name of the file, and calls sync(). In half of the rounds "the host"
// does one thing at a random moment: it writes into the file, cuts it, or gives the name
// to another file. That goes through a second mount with "writethrough".
//
// Words: seed=N, seconds=N. The last line is PODOS-BOOT-OK or PODOS-BOOT-FAIL.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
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

enum { BEFORE = 1, AFTER = 2 };		// a write of the guest, before or after the host did its thing
enum what { NOTHING, WRITES, CUTS, REPLACES };

static unsigned char old[MOST], mine[MOST], theirs[MOST], got[MOST + PG], buf[MOST];
static unsigned char when[MOST];	// BEFORE and AFTER, for each byte
static unsigned char stored[MOST / PG];	// this page has had a store to its mapping, and goes to the host whole
static long old_size, size, after_end;	// at the start; as the guest sees it; the end of what it wrote after the host
static enum what did;
static long at, len;			// what the host did
static long rounds, calls;
static volatile int stop;

static long now_ms(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static void *others(void *unused)
{
	struct stat st;

	while (!stop) {
		if (random() % 4)
			stat("/h/f.two", &st);
		else
			sync();
		usleep(random() % 3000);
	}
	return NULL;
}

// May byte i have the value v, for a reader or on the host?
static int can_be(long i, unsigned char v)
{
	int w = when[i], touched = (did == WRITES && i >= at && i < at + len) || (did == CUTS && i >= at);
	unsigned char host = did == WRITES ? theirs[i] : 0;

	if (w && v == mine[i])
		return 1;
	if (w & AFTER || (w && !touched))
		return 0;
	if (touched && v == host)
		return 1;
	return !w && v == old[i] && (!touched || stored[i / PG]);
}

static int look(const char *who, const unsigned char *b, long from, long n, int final)
{
	for (long i = 0; i < n; i++) {
		// A page that the guest had before the host changed it is not read again
		if (can_be(from + i, b[i]) || (!final && !when[from + i] && b[i] == old[from + i]))
			continue;
		printf("hostrandom: round %ld, call %ld: %s has %02x at %ld; the guest wrote %02x (%d), the host %02x (%d: %ld+%ld), before %02x; size %ld, %ld\n",
		       rounds, calls, who, b[i], from + i, mine[from + i], when[from + i], theirs[from + i], did, at, len, old[from + i], old_size, size);
		return -1;
	}
	return 0;
}

static void wrote(long from, const unsigned char *b, long n)
{
	memcpy(mine + from, b, n);
	memset(when + from, did ? AFTER : BEFORE, n);
	for (long i = size; i < from; i++) {	// a hole that this makes
		mine[i] = 0;
		when[i] |= did ? AFTER : BEFORE;
	}
	if (from + n > size)
		size = from + n;
	if (did && from + n > after_end)
		after_end = from + n;
}

static long some(void)
{
	return 1 + (random() % 4 ? random() % 300 : random() % (3 * PG));
}

static int host_acts(void)
{
	enum what w = 1 + random() % 3;
	int fd, r = 0;

	at = random() % old_size;
	len = old_size - at < 600 ? old_size - at : 1 + random() % 600;
	if (w == WRITES) {
		for (long i = at; i < at + len; i++)
			theirs[i] = 0x40 | (random() & 0x3f);
		fd = open("/h2/f", O_WRONLY);
		r = pwrite(fd, theirs + at, len, at) != len || close(fd);
	} else if (w == CUTS) {
		r = truncate("/h2/f", at);
	} else {
		r = rename("/h2/f", "/h2/f.old");
		fd = open("/h2/f", O_WRONLY | O_CREAT | O_EXCL, 0644);
		r |= write(fd, "another file", 12) != 12 || close(fd);
	}
	did = w;
	return r;
}

// One call of the guest. fd is open to read and write, end with O_APPEND, m is a mapping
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
		// Below the length that the file has everywhere: a page behind the end on the host gives SIGBUS
		if (did == CUTS || o + n > size)
			return 0;
		memcpy(m + o, buf, n);
		wrote(o, buf, n);
		memset(stored + o / PG, 1, (o + n - 1) / PG - o / PG + 1);
		return random() % 3 ? 0 : msync(m, MOST, MS_ASYNC);
	case 7: case 8:
		r = pread(fd, got, n, o);
		if (r != (o >= size ? 0 : o + n > size ? size - o : n)) {
			printf("hostrandom: round %ld, call %ld: a read of %ld+%ld gave %ld, and the size is %ld\n", rounds, calls, o, n, r, size);
			return -1;
		}
		return look("the guest", got, o, r, 0);
	case 9:
		return random() % 2 ? fsync(fd) : fdatasync(end);
	case 10:
		if (fstat(fd, &st) || st.st_size != size) {
			printf("hostrandom: round %ld, call %ld: fstat() says %ld, and the size is %ld\n", rounds, calls, (long)st.st_size, size);
			return -1;
		}
		return 0;
	default:
		if (random() % 2) {
			usleep(random() % 25000);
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

static int ends(int with_host)
{
	const char *name = did == REPLACES ? "/h2/f.old" : "/h2/f";
	long low = old_size, high = size;
	int fd = open(name, O_RDONLY), r = read(fd, got, sizeof(got));

	close(fd);
	if (did == CUTS)
		low = at > after_end ? at : after_end;
	else
		low = size;
	if (r < low || r > high) {
		printf("hostrandom: round %ld: %s has %d bytes, and %ld to %ld are right (%d: %ld)\n", rounds, name, r, low, high, did, at);
		return -1;
	}
	if (did == REPLACES) {
		did = NOTHING;
		if (look("the host", got, 0, r, 1))
			return -1;
		fd = open("/h2/f", O_RDONLY);
		if (read(fd, buf, sizeof(buf)) != 12 || memcmp(buf, "another file", 12)) {
			printf("hostrandom: round %ld: the new file of the host has other bytes\n", rounds);
			return -1;
		}
		close(fd);
	} else if (look("the host", got, 0, r, 1)) {
		return -1;
	}
	return 0;
}

static int a_round(void)
{
	int with_host = random() % 2, n = 5 + random() % 40, turn = random() % n, fd, end, r = 0;
	unsigned char *m;

	rounds++;
	did = NOTHING;
	after_end = 0;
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
	if (write(fd, old, size) != size || close(fd))
		return -1;
	fd = open("/h/f", O_RDWR);
	end = open("/h/f", O_WRONLY | O_APPEND);
	m = mmap(NULL, MOST, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	if (fd < 0 || end < 0 || m == MAP_FAILED)
		return -1;
	if (!with_host && link("/h/f", "/h/f.two"))	// with a host that cuts the file, a look at the other name takes the new length
		return -1;
	for (int i = 0; i < n && !r; i++) {
		if (with_host && i == turn)
			r = host_acts();
		if (!r)
			r = guest_acts(fd, end, m, with_host);
		if (r)
			printf("hostrandom: round %ld, call %ld of the guest: %s\n", rounds, calls, strerror(errno));
	}
	munmap(m, MOST);
	r |= close(fd) | close(end);
	return r || ends(with_host);
}

int main(void)
{
	long seconds = atoi(getenv("seconds") ?: "20"), end;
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
	srandom(atoi(getenv("seed") ?: "1"));
	// A kernel without the write-back does not know the word, and does not need it
	if (mount("none", "/h", "hostfs", 0, "/") || (mount("none", "/h2", "hostfs", 0, "/,writethrough") && mount("none", "/h2", "hostfs", 0, "/"))) {
		printf("hostrandom: no hostfs: %s\n", strerror(errno));
	} else {
		pthread_create(&t, NULL, others, NULL);
		end = now_ms() + seconds * 1000;
		for (bad = 0; !bad && now_ms() < end;)
			bad = a_round();
		stop = 1;
		pthread_join(t, NULL);
		printf("hostrandom: %ld rounds with %ld calls\n", rounds, calls);
	}
	printf("\n%s\n", bad ? "PODOS-BOOT-FAIL" : "PODOS-BOOT-OK");
	reboot(RB_POWER_OFF);
	return 0;
}
