// SPDX-License-Identifier: 0BSD
// /init of ubdsync.sh: what a flush of the disk does to the other requests
// (T-202, patch 0122). The word flushpart= of the command line gives the part:
//   lat    one process flushes /dev/ubda (the host makes that take 2 s), others
//          read and write other blocks: the longest of each, in ms
//   hold   640 MiB of writes with no flush (to 256 MiB of the disk), then two
//          flushes: their results
//   flood  96 processes write 128 KiB at a time, more than the disk of the host
//          takes: the longest read of another one, in ms
//   full   40 processes read the block that another one writes, for 15 s, with room
//          for few requests on the way to the host threads: the longest write
//   order  200 times: write a block, flush
//   lost   16 writes of 4 KiB, one after the other: which ones fail, and how
//   two    640 MiB to /dev/ubda and to /dev/ubdb at the same time, each block with
//          its number, then read both: the blocks that are not as written
//   again  write 64 blocks and flush, then restart the kernel in place while 8
//          processes write; the second boot reads all: each block is whole, and
//          the 64 are there
//   kill   write a number, flush, print the number, for ever (the host kills us)
//   check  the largest number on the disk
//   mix    write each block one time while another process reads it. A block
//          has the words of the backing file (all ones) or those of the write,
//          never zero: a hole of the COW file must not be seen.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <sched.h>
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

static void flood(void)
{
	long *stop = mmap(NULL, BS, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0), max;

	for (int i = 0; i < 96; i++)
		if (fork() == 0) {
			for (long n = i; !__atomic_load_n(stop, __ATOMIC_RELAXED); n += 96)
				if (pwrite(fd, buf, 32 * BS, n * 32 % 32768 * BS) != 32 * BS)
					die("write");
			_exit(0);
		}
	sleep(3);
	max = longest(0, 200 * MIB, 8000);
	__atomic_store_n(stop, 1, __ATOMIC_RELAXED);
	while (wait(NULL) > 0)
		;
	printf("ubdsync: flood: longest read %ld ms\n", max);
}

static void full(void)
{
	long *w = mmap(NULL, BS, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0), max = 0;

	for (int i = 0; i < 41; i++)
		if (fork() == 0)
			for (;;) {
				if ((i ? pread(fd, buf, BS, 0) : pwrite(fd, buf, BS, 0)) != BS)
					die(i ? "read" : "write");
				if (!i)
					__atomic_store_n(w, now_ms(), __ATOMIC_RELAXED);
			}
	usleep(500000);
	for (long end = now_ms() + 15000, t; now_ms() < end; usleep(50000)) {
		t = now_ms() - __atomic_load_n(w, __ATOMIC_RELAXED);
		if (t > max)
			max = t;
	}
	printf("ubdsync: full: longest write %ld ms\n", max);
	fflush(stdout);
	reboot(RB_POWER_OFF);	// a write that sleeps for good cannot be killed
}

static void two(void)
{
	long *bad = mmap(NULL, BS, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);

	for (int d = 0; d < 2; d++)
		if (fork() == 0) {
			if (d && (fd = open("/dev/ubdb", O_RDWR | O_DIRECT)) < 0)
				die("/dev/ubdb");
			for (long i = 0; i < 640; i++) {
				for (long k = 0; k < MIB / BS; k++)
					buf[k * BS / 8] = d << 20 | (i * 256 + k);
				if (pwrite(fd, buf, MIB, i % 256 * MIB) != MIB)
					die("write");
			}
			if (fsync(fd))
				die("flush");
			for (long i = 384; i < 640; i++) {
				if (pread(fd, buf, MIB, i % 256 * MIB) != MIB)
					die("read");
				for (long k = 0; k < MIB / BS; k++)
					bad[d] += buf[k * BS / 8] != (unsigned long)(d << 20 | (i * 256 + k));
			}
			_exit(0);
		}
	while (wait(NULL) > 0)
		;
	printf("ubdsync: two: %ld bad\n", bad[0] + bad[1]);
}

static void again(void)
{
	long bad = 0;

	if (pread(fd, buf, BS, 0) != BS)
		die("read");
	if (buf[0] == ~0UL) {
		for (unsigned long i = 0; i < 64; i++) {
			fill(i + 1, BS);
			if (pwrite(fd, buf, BS, i * BS) != BS)
				die("write");
		}
		if (fsync(fd))
			die("flush");
		for (long i = 0; i < 8; i++)
			if (fork() == 0)
				for (long n = i;; n += 8) {
					fill(n + 1, 32 * BS);
					if (pwrite(fd, buf, 32 * BS, 64 * MIB + n % 1024 * 32 * BS) != 32 * BS)
						die("write");
				}
		sleep(2);
		reboot(RB_AUTOBOOT);
	}
	for (long i = 0; i < 64; i++)
		bad += pread(fd, buf, BS, i * BS) != BS || buf[0] != (unsigned long)i + 1;
	for (long i = 0; i < 128; i++) {
		if (pread(fd, buf, MIB, (64 + i) * MIB) != MIB)
			die("read");
		for (long k = 0; k < MIB / 8; k++)
			if (buf[k] != buf[k / (BS / 8) * (BS / 8)]) {
				bad++;
				break;
			}
	}
	printf("ubdsync: again: %ld bad\n", bad);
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
	else if (!strcmp(part, "mix"))
		mix();
	else if (!strcmp(part, "hold")) {
		for (long i = 0; i < 640; i++)
			if (pwrite(fd, buf, MIB, i % 256 * MIB) != MIB)
				die("write");
		printf("ubdsync: hold: flush: %s\n", fsync(fd) ? strerror(errno) : "ok");
		printf("ubdsync: hold: flush again: %s\n", fsync(fd) ? strerror(errno) : "ok");
	} else if (!strcmp(part, "flood")) {
		flood();
	} else if (!strcmp(part, "again")) {
		again();
	} else if (!strcmp(part, "full")) {
		full();
	} else if (!strcmp(part, "two")) {
		two();
	} else if (!strcmp(part, "order")) {
		for (long i = 0; i < 200; i++)
			if (pwrite(fd, buf, BS, i * BS) != BS || fsync(fd))
				die("write");
	} else if (!strcmp(part, "lost")) {
		for (long i = 0; i < 16; i++)
			if (pwrite(fd, buf, BS, i * BS) != BS)
				printf("ubdsync: lost: write %ld: %s\n", i + 1, strerror(errno));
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
