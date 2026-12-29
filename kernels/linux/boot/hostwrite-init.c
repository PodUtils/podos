// SPDX-License-Identifier: 0BSD
// The /init of hostwrite.sh (T-270, T-271, T-274): programs of the guest write to a
// file on hostfs while its name, its length or its place on the host changes.
// Words of the command line:
//
//   mode=error   the host refuses what is behind 1 MiB of a file: the call says so
//   mode=edges   a write() that ends in the middle, beside older bytes of the same page;
//                a line that the host adds to a file that is open here; another file
//                of the host under the name of one that is open or mounted here
//   mode=names   appends to a file, while its other name is looked up
//
// Lines "hostwrite: ..." say what was found. The last line is PODOS-BOOT-OK or
// PODOS-BOOT-FAIL.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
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

static long now_ms(clockid_t c)
{
	struct timespec t;

	clock_gettime(c, &t);
	return t.tv_sec * 1000 + t.tv_nsec / 1000000;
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

// The host takes nothing behind 1 MiB of a file (limit-file.py)
static int errors(void)
{
	static char b[4096];
	int fd, i, bad = 0, r, err, refused = 0;
	struct stat st;

	printf("hostwrite: begins\n");
	if (!limited(1))
		return 1;
	fd = open("/h/closed", O_WRONLY | O_CREAT, 0644);
	r = pwrite(fd, b, 100, 2 << 20);
	err = r == 100 ? close(fd) ? errno : 0 : errno;
	printf("hostwrite: error: 100 bytes, then close(): %s\n", strerror(err));
	bad |= err != EFBIG;
	fd = open("/h/synced", O_WRONLY | O_CREAT, 0644);
	r = pwrite(fd, b, 100, 2 << 20);
	err = r == 100 ? fsync(fd) ? errno : 0 : errno;
	r = close(fd);
	printf("hostwrite: error: 100 bytes, then fsync(): %s; and close(): %d\n", strerror(err), r);
	bad |= err != EFBIG || r;
	fd = open("/h/forked", O_WRONLY | O_CREAT, 0644);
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
	if (fstat(fd, &st) || st.st_size != 1 << 20) {
		printf("hostwrite: error: after the refused writes the file has %ld bytes here\n", (long)st.st_size);
		bad = 1;
	}
	close(fd);
	printf("hostwrite: ends\n");
	if (!limited(0))
		return 1;
	fd = open("/h/after", O_WRONLY | O_CREAT, 0644);
	bad |= pwrite(fd, b, 10, 2 << 20) != 10 || close(fd);
	return bad;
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
	struct stat st;

	mkdir("/h2", 0755);
	if (mount("none", "/h2", "hostfs", 0, "/") || put("/h/w", "", O_CREAT) || put("/h/r", "old", O_CREAT))
		return 1;
	// It is open to write here, and somebody reads, stats, or opens O_PATH on the name (T-273, T-274)
	fd = open("/h/w", O_WRONLY);
	if (write(fd, "old", 3) != 3 || rename("/h2/w", "/h2/w.1") || put("/h2/w", "new_longer", O_CREAT | O_EXCL))
		return 1;
	bad = 0;
	if (stat("/h/w", &st) || st.st_size != 10) {
		printf("hostwrite: edges: stat(/h/w) after rename says %ld, want 10\n", (long)st.st_size);
		bad++;
	}
	int pfd = open("/h/w", O_PATH);
	if (pfd < 0 || fstat(pfd, &st) || st.st_size != 10) {
		printf("hostwrite: edges: O_PATH(/h/w) after rename says %ld, want 10\n", (long)st.st_size);
		bad++;
	}
	if (pfd >= 0)
		close(pfd);
	bad += !has("/h/w", "new_longer");	// a new reader gets what has the name now
	if (write(fd, "more", 4) != 4 || close(fd))
		return 1;
	bad += !has("/h2/w.1", "oldmore") + !has("/h2/w", "new_longer");
	// Somebody knows the file, but it is not open here, when another one gets its name
	if (put("/h2/p", "old", O_CREAT) || (fd = open("/h/p", O_PATH)) < 0 || rename("/h2/p", "/h2/p.1") ||
	    put("/h2/p", "a longer one", O_CREAT | O_EXCL))
		return 1;
	bad += !has("/h/p", "a longer one");
	if (fstat(fd, &st) || st.st_size != 3) {
		printf("hostwrite: edges: the old file has the length %ld of the new one\n", (long)st.st_size);
		bad++;
	}
	close(fd);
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
	int fd = open("/h/edge", O_RDWR), i, r, out, bad = 0;
	struct stat st;

	out = open("/h/out", O_RDONLY);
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
	// The host has moved this one out of the share, together with the line above: what is open here can be read, and that is all
	snprintf(b, sizeof(b), "/proc/self/fd/%d", out);
	r = open(b, O_RDWR);
	if (r >= 0 || pread(out, b, 100, 0) != 3 || memcmp(b, "out", 3)) {
		printf("hostwrite: edges: a file outside the share: open() to write: %s\n", r < 0 ? "refused, and it cannot be read" : "done");
		bad++;
	}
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

static int append_race(void)
{
	int fd = open("/h/race", O_WRONLY | O_CREAT | O_APPEND, 0644);
	char b[32];

	if (fd < 0)
		return 1;
	printf("hostwrite: begins\n");
	for (int i = 0; i < 1000; i++) {
		int n = snprintf(b, sizeof(b), "G%08d\n", i);

		if (write(fd, b, n) != n)
			return 1;
		if (i % 10 == 0)
			usleep(1000);
	}
	return close(fd) != 0;
}

int main(void)
{
	const char *mode = getenv("mode");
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
	if (mount("none", "/h", "hostfs", 0, "/"))
		printf("hostwrite: no hostfs: %s\n", strerror(errno));
	else if (!strcmp(mode, "error"))
		bad = errors();
	else if (!strcmp(mode, "edges"))
		bad = edges();
	else if (!strcmp(mode, "names"))
		bad = names();
	else if (!strcmp(mode, "append"))
		bad = append_race();
	printf("\n%s\n", bad ? "PODOS-BOOT-FAIL" : "PODOS-BOOT-OK");
	sync();
	reboot(RB_POWER_OFF);
	return 0;
}
