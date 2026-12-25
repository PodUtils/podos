// SPDX-License-Identifier: 0BSD
// The /init of hostwrite.sh (T-230, T-270, T-271, T-274): programs of the guest write
// to files on hostfs, and the bytes stay in the guest for some milliseconds.
// hostwrite-user.py is the other half, on the host. Words of the command line:
//
//   mode=log     append records to /h/log, and make files under other names with a
//                rename, until the host kills the guest. "ack log N": the host has
//                N bytes. "ack file N": the host has the file /h/f/N
//   mode=both    write to the even slots of /h/both, while a program of the host
//                writes to the odd ones. At the end /h/want has the even ones
//   mode=error   the host refuses what is behind 1 MiB of a file: the call says so
//   mode=seen    lines with the time of day to /h/seen, and no close()
//   mode=order   append to /h/order for 4 s, while three programs call fsync(): the
//                bytes get to the host in their order
//   mode=edges   a write() that ends in the middle, beside older bytes of the same page;
//                a line that the host adds to a file that is open here; another file
//                of the host under the name of one that is open or mounted here
//   mode=names   appends to a file, while its other name is looked up
//   mode=times   the time of a file before and after its close()
//   through=1    mount with "writethrough"
//
// Lines "hostwrite: ..." say what was found. The last line is PODOS-BOOT-OK or
// PODOS-BOOT-FAIL.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define SLOT	64
#define SLOTS	8192

static long now_ms(clockid_t c)
{
	struct timespec t;

	clock_gettime(c, &t);
	return t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

// Record n: "R%08d", then n * 7919 % 300 letters and a line end. hostwrite-user.py has the same.
static int record(char *b, int n)
{
	int len = sprintf(b, "R%08d", n), more = (long)n * 7919 % 300;

	memset(b + len, 'a' + n % 26, more);
	b[len + more] = '\n';
	return len + more + 1;
}

static int log_until_killed(int through)
{
	char b[400];
	long size = 0;
	int fd, n, k;

	mkdir("/h/f", 0755);
	printf("hostwrite: begins\n");
	if (fork() == 0) {
		for (n = 0;; n++) {
			char tmp[32], name[32];

			sprintf(tmp, "/h/f/%d.new", n);
			sprintf(name, "/h/f/%d", n);
			fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, 0644);
			for (k = n; k < n + n % 40 + 1; k++)
				if (write(fd, b, record(b, k)) < 0)
					_exit(1);
			if (rename(tmp, name) || close(fd))
				_exit(1);
			printf("ack file %d\n", n);
			usleep(2000);
		}
	}
	fd = open("/h/log", O_WRONLY | O_CREAT | O_APPEND, 0644);
	for (n = 0;; n++) {
		k = record(b, n);
		if (write(fd, b, k) != k)
			return 1;
		size += k;
		if (through) {
			printf("ack log %ld\n", size);
		} else if (n % 97 == 0) {
			if (n % 2) {
				if (fsync(fd))
					return 1;
			} else {
				if (close(fd))
					return 1;
				fd = open("/h/log", O_WRONLY | O_APPEND);
			}
			printf("ack log %ld\n", size);
		}
		if (n % 13 == 0)
			usleep(300);
	}
}

static int both_sides(void)
{
	static uint64_t mine[SLOTS], b[SLOT / 8];
	long end = now_ms(CLOCK_MONOTONIC) + 6000, n = 0;
	int fd = open("/h/both", O_RDWR), i, k;

	if (fd < 0)
		return 1;
	srandom(230);
	printf("hostwrite: begins\n");
	while (now_ms(CLOCK_MONOTONIC) < end) {
		i = random() % (SLOTS / 2) * 2;
		if (random() % 8 == 0) {	// what this side wrote last, whatever the host does
			if (pread(fd, b, SLOT, (long)i * SLOT) != SLOT || b[0] != mine[i] || b[7] != mine[i]) {
				printf("hostwrite: both: slot %d has %lu, and this program wrote %lu\n", i, (long)b[0], (long)mine[i]);
				return 1;
			}
			continue;
		}
		mine[i] = ++n;
		for (k = 0; k < SLOT / 8; k++)
			b[k] = n;
		if (pwrite(fd, b, SLOT, (long)i * SLOT) != SLOT)
			return 1;
		if (n % 5000 == 0 && fsync(fd))
			return 1;
		if (n % 64 == 0)
			usleep(200);
	}
	if (close(fd))
		return 1;
	fd = open("/h/want", O_WRONLY | O_CREAT, 0644);
	if (write(fd, mine, sizeof(mine)) != sizeof(mine) || close(fd))
		return 1;
	printf("hostwrite: both: %ld writes\n", n);
	return 0;
}

// Until the host refuses what is behind 1 MiB of a file, or takes it again. 0: it did not come to that in 30 s
static int limited(int want)
{
	long end = now_ms(CLOCK_MONOTONIC) + 30000;
	int fd, is = !want;

	while (is != want && now_ms(CLOCK_MONOTONIC) < end) {
		usleep(50000);
		fd = open("/h/probe", O_WRONLY | O_CREAT | O_TRUNC, 0644);
		is = pwrite(fd, "", 1, 2 << 20) < 0 && errno == EFBIG;
		close(fd);
	}
	return is == want;
}

// A file whose next write() stays in the guest: it is not the first one, and the last error is longer ago than the kernel remembers it
static int late(const char *name)
{
	int fd = open(name, O_WRONLY | O_CREAT, 0644);

	sleep(11);
	return write(fd, "first", 5) == 5 ? fd : -1;
}

// The host takes nothing behind 1 MiB of a file (limit-file.py)
static int errors(void)
{
	static char b[4096];
	int fd, i, bad = 0, r, err, refused = 0;

	printf("hostwrite: begins\n");
	if (!limited(1))
		return 1;
	fd = late("/h/closed");
	r = pwrite(fd, b, 100, 2 << 20);
	err = r == 100 ? close(fd) ? errno : 0 : errno;
	printf("hostwrite: error: 100 bytes, then close(): %s\n", strerror(err));
	bad |= err != EFBIG;
	fd = late("/h/synced");
	r = pwrite(fd, b, 100, 2 << 20);
	err = r == 100 ? fsync(fd) ? errno : 0 : errno;
	r = close(fd);
	printf("hostwrite: error: 100 bytes, then fsync(): %s; and close(): %d\n", strerror(err), r);
	bad |= err != EFBIG || r;
	fd = late("/h/forked");
	r = pwrite(fd, b, 100, 2 << 20);
	if (fork() == 0)
		_exit(0);	// it closes the file too, and must not take the error with it
	wait(NULL);
	err = r == 100 ? fsync(fd) ? errno : 0 : errno;
	close(fd);
	printf("hostwrite: error: 100 bytes, the end of a child, then fsync(): %s\n", strerror(err));
	bad |= err != EFBIG;
	memset(b, 'x', sizeof(b));
	fd = open("/h/full", O_WRONLY | O_CREAT, 0644);
	for (i = 0; i < 4096 && write(fd, b, sizeof(b)) == sizeof(b); i++)
		usleep(100);
	err = errno;
	printf("hostwrite: error: write() number %d of 4096 says: %s\n", i, i < 4096 ? strerror(err) : "nothing");
	bad |= i < 256 || i == 4096 || err != EFBIG;
	for (i = 0; i < 20; i++)	// and from then on each one that the host refuses
		refused += pwrite(fd, b, 10, 3 << 20) < 0 && errno == EFBIG;
	printf("hostwrite: error: %d of 20 writes after that say it at once\n", refused);
	bad |= refused != 20;
	close(fd);
	printf("hostwrite: ends\n");
	if (!limited(0))
		return 1;
	fd = open("/h/after", O_WRONLY | O_CREAT, 0644);
	bad |= pwrite(fd, b, 10, 2 << 20) != 10 || close(fd);
	return bad;
}

static int seen(void)
{
	int fd = open("/h/seen", O_WRONLY | O_CREAT | O_APPEND, 0644);

	for (int i = 0; i < 100; i++) {
		if (dprintf(fd, "%013ld\n", now_ms(CLOCK_REALTIME)) != 14)
			return 1;
		usleep(30000);
	}
	return 0;
}

static int order(void)
{
	static char b[20000];
	long end = now_ms(CLOCK_MONOTONIC) + 4000, size = 0;
	int fd = open("/h/order", O_WRONLY | O_CREAT | O_APPEND, 0644), i, r;
	pid_t p[3];

	memset(b, 'x', sizeof(b));
	for (i = 0; i < 3; i++) {
		p[i] = fork();
		if (p[i] == 0)
			for (;;)
				if (fsync(fd))
					_exit(1);
	}
	while (now_ms(CLOCK_MONOTONIC) < end && size < 1L << 30) {
		r = write(fd, b, sizeof(b));
		if (r != sizeof(b))
			return 1;
		size += r;
	}
	for (i = 0; i < 3; i++) {
		kill(p[i], SIGKILL);
		waitpid(p[i], NULL, 0);
	}
	if (write(fd, "\n", 1) != 1)
		return 1;
	printf("hostwrite: order: %ld bytes\n", size);
	return close(fd);
}

static int has(const char *name, const char *want)
{
	char b[64];
	int fd = open(name, O_RDONLY), n = fd < 0 ? 0 : read(fd, b, sizeof(b));

	if (n == (int)strlen(want) && !memcmp(b, want, n))
		return 1;
	printf("hostwrite: edges: %s has %d bytes \"%.*s\", and not \"%s\"\n", name, n, n < 0 ? 0 : n, b, want);
	return 0;
}

static int put(const char *name, const char *text, int flags)
{
	int fd = open(name, O_WRONLY | flags, 0644), n = strlen(text);

	return fd < 0 || write(fd, text, n) != n || close(fd);
}

// A file is renamed and made again, as for a log, while a program here has it open. The second mount is the host.
static int rotate(void)
{
	char b[8];
	int fd, bad;

	mkdir("/h2", 0755);
	if (mount("none", "/h2", "hostfs", 0, "/") || put("/h/w", "", O_CREAT) || put("/h/r", "old", O_CREAT))
		return 1;
	// It is open to write here, and somebody reads the name
	fd = open("/h/w", O_WRONLY);
	if (write(fd, "old", 3) != 3 || rename("/h2/w", "/h2/w.1") || put("/h2/w", "new", O_CREAT | O_EXCL))
		return 1;
	close(open("/h/w", O_RDONLY));
	if (write(fd, "more", 4) != 4 || close(fd))
		return 1;
	bad = !has("/h2/w.1", "oldmore") + !has("/h2/w", "new");
	// It is open to read here, and somebody writes to the name
	fd = open("/h/r", O_RDONLY);
	if (rename("/h2/r", "/h2/r.1") || put("/h2/r", "new", O_CREAT | O_EXCL) || put("/h/r", "NEW", 0))
		return 1;
	if (pread(fd, b, sizeof(b), 0) != 3 || memcmp(b, "old", 3)) {
		printf("hostwrite: edges: a program that reads a file got another one\n");
		bad++;
	}
	close(fd);
	return bad + !has("/h2/r.1", "old") + !has("/h2/r", "NEW");
}

// The host gives the name NAME to another file, and calls the old one NAME.1
static int replaced(const char *name, const char *text)
{
	char from[32], to[32];

	snprintf(from, sizeof(from), "/h2/%s", name);
	snprintf(to, sizeof(to), "/h2/%s.1", name);
	return rename(from, to) || put(from, text, O_CREAT | O_EXCL);
}

// The same with a file that the guest cannot look up by its name again: one that is mounted by itself, as "docker run -v FILE:FILE" does, and /proc/self/fd
static int no_name(void)
{
	char b[64], link[32];
	int fd, again, n;

	mkdir("/proc", 0755);
	if (mount("proc", "/proc", "proc", 0, NULL) || put("/used", "", O_CREAT) || put("/fresh", "", O_CREAT) ||
	    put("/h/used", "old", O_CREAT) || put("/h/fresh", "old", O_CREAT) || put("/h/fd", "old", O_CREAT) ||
	    mount("/h/used", "/used", NULL, MS_BIND, NULL) || mount("/h/fresh", "/fresh", NULL, MS_BIND, NULL))
		return 1;
	fd = open("/used", O_RDONLY);
	n = read(fd, b, sizeof(b));
	close(fd);
	if (n != 3 || replaced("used", "new") || replaced("fresh", "a longer one"))
		return 1;
	n = put("/used", "more", O_APPEND) || put("/fresh", "+", O_APPEND);
	if (n)
		printf("hostwrite: edges: a mounted file cannot be opened to write: %s\n", strerror(errno));
	fd = open("/h/fd", O_RDONLY);
	if (replaced("fd", "new"))
		return 1;
	snprintf(link, sizeof(link), "/proc/self/fd/%d", fd);
	again = open(link, O_RDWR | O_APPEND);
	if (again < 0 || write(again, "more", 4) != 4) {
		printf("hostwrite: edges: an open file cannot be opened to write: %s\n", strerror(errno));
		n++;
	}
	close(again);
	again = open(link, O_RDONLY);
	n += again < 0 || close(again) || close(fd);
	n += !has("/used", "oldmore");
	umount("/used");
	umount("/fresh");
	return n + !has("/h2/used.1", "oldmore") + !has("/h2/used", "new") + !has("/h2/fresh.1", "old") + !has("/h2/fresh", "a longer one+") +
	       !has("/h2/fd.1", "oldmore") + !has("/h2/fd", "new");
}

static int edges(void)
{
	char *m = mmap(NULL, 8192, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0), b[8192];
	int fd = open("/h/edge", O_RDWR), i, r, bad = 0;
	struct stat st;

	// The host made the file, with 8192 times 'h'. Ten bytes are there, and then the buffer ends.
	if (fd < 0 || m == MAP_FAILED || mprotect(m + 4096, 4096, PROT_NONE))
		return 1;
	// Such a write() never ends on uml-inproc, on each file system (T-272)
	if (getenv("noshort"))
		goto shared;
	memset(m, 'g', 4096);
	r = pwrite(fd, m, 10, 4096 + 200) == 10 ? pwrite(fd, m + 4086, 100, 4096 + 110) : -1;
	if (r != 10 || close(fd))
		return 1;
	fd = open("/h/edge", O_RDONLY);
	if (read(fd, b, sizeof(b)) != sizeof(b))
		return 1;
	for (i = 0; i < 8192; i++)
		bad += b[i] != ((i >= 4206 && i < 4216) || (i >= 4296 && i < 4306) ? 'g' : 'h');
	close(fd);
	printf("hostwrite: edges: %d bytes beside a short write are wrong\n", bad);

shared:
	fd = open("/h/shared", O_RDWR | O_CREAT, 0644);
	// The read brings the page into the cache, with zeros behind the line
	if (write(fd, "guest\n", 6) != 6 || pread(fd, b, 100, 0) != 6 || link("/h/shared", "/h/shared2"))
		return 1;
	printf("hostwrite: begins\n");
	for (i = 0; i < 600 && access("/h/added", F_OK); i++)	// the host adds "host\n", and says so
		usleep(50000);
	r = fstat(fd, &st) ? -1 : pread(fd, b, 100, 0);
	if (r != st.st_size || (r != 6 && r != 11) || memcmp(b, "guest\nhost\n", r)) {
		printf("hostwrite: edges: after the host has added a line, fstat() says %d bytes, and byte 6 of %d is %d\n", (int)st.st_size, r, b[6]);
		bad++;
	}
	// The look at the other name takes the length of the host
	r = stat("/h/shared2", &st) ? -1 : pread(fd, b, 100, 0);
	if (st.st_size != 11 || r != 11 || memcmp(b, "guest\nhost\n", 11)) {
		printf("hostwrite: edges: the other name has %d bytes, and byte 6 of %d is %d\n", (int)st.st_size, r, b[6]);
		bad++;
	}
	bad += rotate();
	bad += no_name();
	return bad || close(fd);
}

static int names(void)
{
	struct stat st;
	long want = 0, lost = 0, end;
	int fd = open("/h/one", O_WRONLY | O_CREAT | O_APPEND, 0644);
	pid_t p;

	if (fd < 0 || link("/h/one", "/h/two"))
		return 1;
	p = fork();
	if (p == 0)
		for (;;)
			stat("/h/two", &st);
	end = now_ms(CLOCK_MONOTONIC) + 3000;
	while (now_ms(CLOCK_MONOTONIC) < end) {
		if (write(fd, "0123456789", 10) != 10)
			return 1;
		want += 10;
		if (lseek(fd, 0, SEEK_END) != want) {
			lost++;
			want = lseek(fd, 0, SEEK_END);
		}
	}
	kill(p, SIGKILL);
	waitpid(p, NULL, 0);
	if (close(fd) || stat("/h/one", &st) || st.st_size != want)
		lost++;
	printf("hostwrite: names: %ld bytes; %ld times the file was cut by a look at its other name\n", want, lost);
	return lost;
}

static int times(void)
{
	struct stat st, later;
	int fd, i, moved = 0;

	for (i = 0; i < 50; i++) {
		fd = open("/h/time", O_WRONLY | O_CREAT | O_TRUNC, 0644);
		if (write(fd, "0123456789", 10) != 10 || write(fd, "more", 4) != 4 || fstat(fd, &st) || close(fd) || stat("/h/time", &later))
			return 1;
		moved += st.st_mtim.tv_sec != later.st_mtim.tv_sec || st.st_mtim.tv_nsec != later.st_mtim.tv_nsec || st.st_size != 14;
		usleep(5000);
	}
	printf("hostwrite: times: %d of 50 files had another time after close()\n", moved);
	return moved;
}

int main(void)
{
	const char *mode = getenv("mode"), *through = getenv("through");
	int bad = 1, fd;

	mkdir("/dev", 0755);
	mkdir("/h", 0755);
	mount("dev", "/dev", "devtmpfs", 0, NULL);
	fd = open("/dev/console", O_RDWR);
	for (int i = 0; i < 3; i++)
		dup2(fd, i);
	setvbuf(stdout, NULL, _IONBF, 0);
	if (!mode)
		mode = "";
	if (mount("none", "/h", "hostfs", 0, through ? "/,writethrough" : "/"))
		printf("hostwrite: no hostfs: %s\n", strerror(errno));
	else if (!strcmp(mode, "error"))
		bad = errors();
	else if (!strcmp(mode, "edges"))
		bad = edges();
	else if (!strcmp(mode, "log"))
		bad = log_until_killed(!!through);
	else if (!strcmp(mode, "both"))
		bad = both_sides();
	else if (!strcmp(mode, "seen"))
		bad = seen();
	else if (!strcmp(mode, "order"))
		bad = order();
	else if (!strcmp(mode, "times"))
		bad = times();
	else if (!strcmp(mode, "names"))
		bad = names();
	printf("\n%s\n", bad ? "PODOS-BOOT-FAIL" : "PODOS-BOOT-OK");
	reboot(RB_POWER_OFF);	// with no sync(): the kernel does what is needed
	return 0;
}
