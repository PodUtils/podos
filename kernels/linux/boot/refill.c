// SPDX-License-Identifier: 0BSD
// Memory that a program gives back is gone for it (T-169; init.c reads it
// from /checks as "refill S"). It works with 1 CPU too.
//
// The program fills 4 MiB of private memory in small pages and gives them back
// with madvise(MADV_DONTNEED). The kernel removes the empty page tables too
// (CONFIG_PT_RECLAIM). Other threads read a file into one page of the range at
// the same time: that puts a new page table there before the host mappings of
// the old pages are gone. Then each other page of the range must read as
// zeros. A kernel with the fault shows the old pages, which are free by then and
// can belong to another program.
// The check runs S seconds and fails when one page has old contents.
#define _GNU_SOURCE
#include <pthread.h>
#include <sched.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define PAGE 4096L
#define PART (2L << 20)
#define LEN (2 * PART)
#define SPOT (5 * PAGE)	// the page of the user copies

int refill_check(int secs);

static char *map;
static int src;
static volatile int stop, go;
static long copies;

static void *copier(void *arg)
{
	while (!stop) {
		if (!go) {
			usleep(100);
			continue;
		}
		if (pread(src, map + SPOT, 8, 0) == 8)
			__sync_fetch_and_add(&copies, 1);
	}
	return arg;
}

static int fresh(void)
{
	if (mmap(map, LEN, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0) != map)
		return -1;
	madvise(map, LEN, MADV_NOHUGEPAGE);
	return 0;
}

static int run(int secs)
{
	char *area = mmap(NULL, LEN + PART, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	long rounds = 0, stale = 0, pages = 0;
	struct timespec t0, t;
	pthread_t th[2];

	map = (char *)(((unsigned long)area + PART - 1) & ~(PART - 1UL));
	src = memfd_create("refill", 0);
	if (area == MAP_FAILED || fresh() || src < 0 || write(src, "contents", 8) != 8 ||
	    pthread_create(&th[0], NULL, copier, NULL) || pthread_create(&th[1], NULL, copier, NULL)) {
		printf("podos-boot: refill: fail: cannot start\n");
		return 1;
	}
	clock_gettime(CLOCK_MONOTONIC, &t0);
	do {
		long bad = 0;

		for (long i = 0; i < LEN; i += PAGE)
			if (i != SPOT)
				map[i] = 9;
		go = 1;
		sched_yield();
		madvise(map, LEN, MADV_DONTNEED);
		go = 0;
		for (long i = 0; i < LEN; i += PAGE)
			bad += i != SPOT && map[i];
		rounds++;
		stale += !!bad;
		pages += bad;
		if (bad && fresh())
			break;
		clock_gettime(CLOCK_MONOTONIC, &t);
	} while (t.tv_sec - t0.tv_sec < secs);
	stop = 1;
	pthread_join(th[0], NULL);
	pthread_join(th[1], NULL);
	printf("podos-boot: refill: %ld rounds, %ld user copies; memory that was given back was still there in %ld (%ld pages)\n", rounds, copies, stale, pages);
	if (stale || rounds < 5 || !copies) {
		printf("podos-boot: refill: fail: %s\n", stale ? "the program sees pages that were freed" : "the test did not run");
		return 1;
	}
	return 0;
}

int refill_check(int secs)
{
	pid_t p;
	int st = 0;

	fflush(stdout);
	p = fork();
	if (!p) {
		st = run(secs);
		fflush(stdout);
		_exit(st);
	}
	if (p < 0 || waitpid(p, &st, 0) != p || !WIFEXITED(st)) {
		printf("podos-boot: refill: fail: the test did not end in order (status %#x)\n", st);
		return 1;
	}
	return WEXITSTATUS(st);
}
