// SPDX-License-Identifier: 0BSD
// The check "swapwin" (init.c), for uml-inproc: a page of a program file that the
// program has written is on its way to the swap, and another access is the first
// one in the same 256 KiB of the file. The host then maps that part of the file.
// The bytes of the file must not lie over the written page, not even for a moment
// (patch inproc/0145). um.test_unmap_us= holds reclaim between the unmap of a page
// and its swap entry, so that the moment is long enough to be met.
//
// Reclaim takes the pages in some order. When two of them are gone, the next ones are
// known. The kernel holds the first access back for as long as reclaim, before it looks
// at the page beside it. So this program touches the page beside the second next
// one: the look comes when that one is on its way.
#define _GNU_SOURCE
#include <fcntl.h>
#include <linux/futex.h>
#include <pthread.h>
#include <sched.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include "kcheck.h"

#define PAGE 4096L
#define PART 64L	// pages of the file that the host maps at once
#define SPOTS 16
#define PARTS (20 + 8 * SPOTS)	// a new mapping gets the first 16 parts at once
#define ENOUGH 50	// looks: with fewer the check says nothing
#define HOLD "/sys/module/um/parameters/test_unmap_us"

static volatile int phase;	// 1: reclaim is asked for, 2: it is done, 3: the end
static char *map;
static int pagemap;

static volatile int *spot(int i) { return (void *)(map + ((20 + 8 * i) * PART + 9) * PAGE); }

static double msec(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

static int put(const char *path, const char *text)
{
	int fd = open(path, O_WRONLY), n = strlen(text), ok = fd >= 0 && write(fd, text, n) == n;

	if (fd >= 0)
		close(fd);
	return ok;
}

static void stay_on(int cpu)
{
	cpu_set_t s;

	CPU_ZERO(&s);
	CPU_SET(cpu, &s);
	sched_setaffinity(0, sizeof(s), &s);
}

static void *reclaim(void *arg)
{
	stay_on(1);
	while (phase != 3) {
		if (phase != 1) {
			usleep(50);
			continue;
		}
		put("/swapped/one/memory.reclaim", "64M swappiness=200");
		phase = 2;
	}
	return arg;
}

static int in_swap(int i)
{
	unsigned long v = 0;

	if (pread(pagemap, &v, 8, (unsigned long)spot(i) / PAGE * 8) != 8)
		return 0;
	return v >> 62 & 1;
}

static int child(int seconds)
{
	long looks = 0, wrong = 0, lost = 0;
	double end = msec() + seconds * 1e3;
	char me[32];
	pthread_t t;
	int round = 0;

	mkdir("/swapped", 0755);
	mount("cg", "/swapped", "cgroup2", 0, NULL);
	put("/swapped/cgroup.subtree_control", "+memory");
	mkdir("/swapped/one", 0755);
	snprintf(me, sizeof(me), "%d", getpid());
	pagemap = open("/proc/self/pagemap", O_RDONLY);
	if (!put("/swapped/one/cgroup.procs", me) || pagemap < 0 || pthread_create(&t, NULL, reclaim, NULL) != 0) {
		printf("podos-boot: swapwin: fail: no cgroup with a memory limit\n");
		return 1;
	}
	/* a slow host meets the moment less often: 38 times in 12 s on a runner that did half of the rounds of others */
	for (; msec() < end || (looks < ENOUGH && msec() < end + 48e3); round++) {
		int fd = open("/chunk", O_RDWR | O_CREAT | O_TRUNC, 0700), seen[SPOTS] = {0}, last = -1;
		double most = msec() + 400;

		if (ftruncate(fd, PARTS * PART * PAGE) != 0 || write(fd, "\177ELF", 4) != 4)
			return 1;
		map = mmap(NULL, PARTS * PART * PAGE, PROT_READ | PROT_WRITE, MAP_PRIVATE, fd, 0);
		if (map == MAP_FAILED)
			return 1;
		stay_on(1);
		for (int i = 0; i < SPOTS; i++) {
			syscall(SYS_futex, spot(i), FUTEX_WAKE, 1, 0, 0, 0);	// the kernel takes the page over
			*spot(i) = -7 - round;
		}
		stay_on(0);
		phase = 1;
		while (msec() < most && phase != 2) {
			int now = -1, next;
			double wait;

			for (int i = 0; i < SPOTS; i++)
				if (!seen[i] && in_swap(i))
					seen[i] = 1, now = i;
			if (now < 0)
				continue;
			next = last < 0 ? -1 : 3 * now - 2 * last;
			last = now;
			if (next < 0 || next >= SPOTS || seen[next])
				continue;
			wait = msec() + round % 6 * 0.4;
			while (msec() < wait)
				;
			(void)*(volatile char *)(spot(next) + 21 * PAGE / 4);	// the first access beside it
			looks++;
			wrong += *spot(next) != -7 - round;
		}
		while (phase != 2)
			usleep(100);
		phase = 0;
		for (int i = 0; i < SPOTS; i++)
			lost += *spot(i) != -7 - round;
		munmap(map, PARTS * PART * PAGE);
		close(fd);
		unlink("/chunk");
	}
	phase = 3;
	pthread_join(t, NULL);
	printf("podos-boot: swapwin: %d rounds, %ld looks beside a page on its way to the swap: %ld saw the bytes of the file, %ld pages lost\n",
	       round, looks, wrong, lost);
	if (looks < ENOUGH)
		printf("podos-boot: swapwin: fail: too few looks\n");
	return looks < ENOUGH || wrong || lost;
}

int swapwin_check(void)
{
	int st = 1;
	pid_t k;

	if (!put(HOLD, "3000") || !zram_swap()) {
		printf("podos-boot: swapwin: fail: no %s, or no swap\n", HOLD);
		return 1;
	}
	fflush(stdout);
	k = fork();
	if (k == 0) {
		st = child(12);
		fflush(stdout);
		_exit(st);
	}
	if (k < 0 || waitpid(k, &st, 0) != k)
		st = 1;
	put(HOLD, "0");
	return st != 0;
}
