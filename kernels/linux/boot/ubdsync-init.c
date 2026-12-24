// SPDX-License-Identifier: 0BSD
// /init of ubdsync.sh: what a flush of the disk does to the other requests
// (T-202, patch 0122). The word flushpart= of the command line gives the part:
//   lat    one process flushes /dev/ubda (the host makes that take 2 s), others
//          read and write other blocks: the longest of each, in ms
//   hold   640 MiB of writes with no flush (to 256 MiB of the disk), then two
//          flushes: their results
//   sync   /dev/ubda has an ext4: one process appends to a file for 20 s, and after
//          4 s another one calls sync(): how long that takes
//   kill   write a number, flush, print the number, for ever (the host kills us)
//   check  the largest number on the disk
//   mix    write each block one time while another process reads it. A block
//          has the words of the backing file (all ones) or those of the write,
//          never zero: a hole of the COW file must not be seen.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <sched.h>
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

#define BS 4096L
#define MIB (1L << 20)
#define MIX 6000L

static int fd;
static unsigned long *buf;	// one MiB

static long now_ms(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static void die(const char *what)
{
	printf("ubdsync: fail: %s: %s\n", what, strerror(errno));
	fflush(stdout);
	reboot(RB_POWER_OFF);
}

static void fill(unsigned long v, long n)
{
	for (long i = 0; i < n / 8; i++)
		buf[i] = v;
}

// The longest of the requests of 4 KiB at from + 0, 1, ... for ms.
static long longest(int write, long from, long ms)
{
	long end = now_ms() + ms, max = 0, n = 0;

	for (long t = now_ms(), u; t < end; t = u, n++) {
		long off = from + n % 4096 * BS;

		if ((write ? pwrite(fd, buf, BS, off) : pread(fd, buf, BS, off)) != BS)
			die(write ? "write" : "read");
		u = now_ms();
		if (u - t > max)
			max = u - t;
	}
	return max;
}

static void lat(void)
{
	long *r = mmap(NULL, BS, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0), t;

	if (pwrite(fd, buf, MIB, 0) != MIB)
		die("write");
	for (int i = 0; i < 2; i++)
		if (fork() == 0) {
			usleep(200000);	// the flush is under way
			r[i] = longest(i, (64 + 32 * i) * MIB, 1500);
			_exit(0);
		}
	t = now_ms();
	if (fsync(fd) != 0)
		die("flush");
	t = now_ms() - t;
	while (wait(NULL) > 0)
		;
	printf("ubdsync: flush %ld ms, longest read %ld ms, longest write %ld ms\n", t, r[0], r[1]);
}

static void append_and_sync(void)
{
	pid_t p;
	long t;

	mkdir("/m", 0755);
	if (mount("/dev/ubda", "/m", "ext4", 0, NULL) != 0)
		die("mount");
	p = fork();
	if (p == 0) {
		int f = open("/m/f", O_WRONLY | O_CREAT, 0600);

		t = now_ms() + 20000;
		while (now_ms() < t)
			if (write(f, buf, MIB) != MIB)
				die("append");
		_exit(0);
	}
	sleep(4);
	t = now_ms();
	sync();
	t = now_ms() - t;
	printf("ubdsync: sync %ld ms, beside a process that %s\n", t,
	       waitpid(p, NULL, WNOHANG) == 0 ? "still appends" : "has ended");
	kill(p, SIGKILL);
	waitpid(p, NULL, 0);
	umount("/m");
}

static void mix(void)
{
	volatile long *at = mmap(NULL, BS, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	long bad = 0, both = 0;

	at[0] = at[1] = -1;
	if (fork() == 0) {
		for (long k = 0; k < MIX; k++) {
			fill(k + 1, BS);
			at[0] = k;	// go
			if (pwrite(fd, buf, BS, k * BS) != BS)
				die("write");
			while (at[1] != k)	// the reader is done with it
				sched_yield();
		}
		_exit(0);
	}
	for (long k = 0; k < MIX; k++) {
		while (at[0] != k)
			sched_yield();	// one CPU: the writer must run
		if (pread(fd, buf, BS, k * BS) != BS)
			die("read");
		for (long i = 0; i < BS / 8; i++)
			if (buf[i] != ~0UL && buf[i] != (unsigned long)k + 1) {
				bad++;
				break;
			}
		both += buf[0] == ~0UL;
		at[1] = k;
	}
	wait(NULL);
	for (long k = 0; k < MIX; k++)
		if (pread(fd, buf, BS, k * BS) != BS || buf[0] != (unsigned long)k + 1 || buf[BS / 8 - 1] != (unsigned long)k + 1)
			bad++;
	printf("ubdsync: mix: %ld blocks, %ld read as they were before the write, %ld bad\n", MIX, both, bad);
}

int main(void)
{
	const char *part = getenv("flushpart");
	unsigned long max = 0;

	mkdir("/dev", 0755);
	mount("devtmpfs", "/dev", "devtmpfs", 0, NULL);
	setvbuf(stdout, NULL, _IONBF, 0);
	fd = open("/dev/ubda", O_RDWR | O_DIRECT);
	if (fd < 0 || posix_memalign((void **)&buf, BS, MIB) || !part)
		die("/dev/ubda");
	fill(~0UL, MIB);
	if (!strcmp(part, "lat"))
		lat();
	else if (!strcmp(part, "sync"))
		append_and_sync();
	else if (!strcmp(part, "mix"))
		mix();
	else if (!strcmp(part, "hold")) {
		for (long i = 0; i < 640; i++)
			if (pwrite(fd, buf, MIB, i % 256 * MIB) != MIB)
				die("write");
		printf("ubdsync: hold: flush: %s\n", fsync(fd) ? strerror(errno) : "ok");
		printf("ubdsync: hold: flush again: %s\n", fsync(fd) ? strerror(errno) : "ok");
	} else if (!strcmp(part, "kill")) {
		for (unsigned long n = 1;; n++) {
			fill(n, BS);
			if (pwrite(fd, buf, BS, n % 2048 * BS) != BS || fsync(fd))
				die("write");
			printf("ubdsync: synced %lu\n", n);
		}
	} else if (!strcmp(part, "check")) {
		for (long i = 0; i < 2048; i++) {
			if (pread(fd, buf, BS, i * BS) != BS)
				die("read");
			if (buf[0] != ~0UL && buf[0] > max)
				max = buf[0];
		}
		printf("ubdsync: check: %lu\n", max);
	}
	printf("ubdsync: END\n");
	reboot(RB_POWER_OFF);
	return 1;
}
