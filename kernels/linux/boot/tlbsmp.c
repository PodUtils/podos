// SPDX-License-Identifier: 0BSD
// The cross-CPU TLB flush check of SMP UML (T-067; init.c reads it from
// /checks as "tlbsmp S"). It needs 2 CPUs or more.
//
// A writer thread on CPU 1 runs guest user code without a stop. On CPU 0
// a second thread of the same process and a checker process change the
// page tables and use the pages. When a TLB flush does not stop the
// writer (its stub keeps the old host mappings until its next entry to
// the kernel), one of these counters goes up:
//
//   lost: the writer reads a value other than its last write. A THP
//   collapse (MADV_COLLAPSE) or a compaction (compact_memory) copied the
//   page while the writer wrote to the old copy.
//   fork: a child of the second thread sees a value change in its own
//   copy of the pages: the writer wrote to a page that fork made
//   copy-on-write.
//   foreign: the checker process finds the mark of the writer in its own
//   pages: the writer wrote to pages that MADV_DONTNEED freed.
//   futex: the writer adds 1 to a shared word with a locked instruction,
//   the checker process adds 1 with FUTEX_WAKE_OP; an addition went lost.
//
// The check runs S seconds and fails when a counter is not 0 or when the
// test does not end in S + 30 seconds.
#define _GNU_SOURCE
#include <fcntl.h>
#include <linux/futex.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#ifndef MADV_COLLAPSE
#define MADV_COLLAPSE 25
#endif

#define PG 4096UL
#define HUGE (2UL << 20)
#define NR 1024		// pages of the region of the lost-write test (4 MiB)
#define NU 64		// pages that MADV_DONTNEED frees
#define NC 512		// pages of the checker process
#define MARK 0x5a5a000000000000UL
#define CPAT 0xc0c0000000000000UL
#define TOPMASK 0xffff000000000000UL

struct tlbsmp {
	volatile int stop, ready;
	volatile long lost, fork, foreign, other, wpass, cpass;
	volatile long forks, dontneeds, collapses, compacts;
	volatile long lost_k, lost_v, lost_want;
	volatile long wincs, fops, futex;
	uint32_t fword, fwake;
};

static struct tlbsmp *sh;
static volatile uint64_t *reg, *unm;	// the regions of the writer

static long long now_ms(void)
{
	struct timespec t;

	syscall(SYS_clock_gettime, CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000LL + t.tv_nsec / 1000000;
}

static int pin(int cpu)
{
	cpu_set_t s;

	CPU_ZERO(&s);
	CPU_SET(cpu, &s);
	return sched_setaffinity(0, sizeof(s), &s);
}

// The writer: guest user code with no system call in its loop.
static void *writer(void *arg)
{
	static uint64_t last[NR];
	uint64_t n = 0;
	unsigned long k;

	(void)arg;
	if (pin(1) != 0) {
		sh->other++;
		return NULL;
	}
	for (k = 0; k < NR; k++)
		reg[k * PG / 8] = last[k] = ++n;
	sh->ready = 1;
	while (!sh->stop) {
		for (k = 0; k < NR; k++) {
			uint64_t v = reg[k * PG / 8];

			if (v != last[k]) {
				if (!sh->lost++) {
					sh->lost_k = k;
					sh->lost_v = v;
					sh->lost_want = last[k];
				}
			}
			reg[k * PG / 8] = last[k] = ++n;
		}
		for (k = 0; k < NU; k++)
			unm[k * PG / 8] = MARK | (n & 0xffffffffUL);
		for (k = 0; k < 1024; k++)
			__atomic_fetch_add(&sh->fword, 1, __ATOMIC_RELAXED);
		sh->wincs += 1024;
		sh->wpass++;
	}
	return NULL;
}

// A child of fork: its copy of the region must not change.
static int fork_child(void)
{
	static uint64_t snap[NR];
	unsigned long k;
	int diff = 0;

	for (k = 0; k < NR; k++)
		snap[k] = reg[k * PG / 8];
	usleep(3000);
	for (k = 0; k < NR; k++)
		diff += reg[k * PG / 8] != snap[k];
	return diff > 100 ? 100 : diff;
}

// The checker process: its pages must hold only its own values.
static void checker(void)
{
	volatile uint64_t *b;
	unsigned long k;
	int pass;

	b = mmap(NULL, NC * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	if (b == MAP_FAILED || pin(0) != 0) {
		sh->other++;
		_exit(1);
	}
	madvise((void *)b, NC * PG, MADV_NOHUGEPAGE);
	while (!sh->stop) {
		madvise((void *)b, NC * PG, MADV_DONTNEED);
		for (k = 0; k < NC; k++)
			b[k * PG / 8] = CPAT | k;
		for (pass = 0; pass < 3; pass++)
			for (k = 0; k < NC; k++) {
				uint64_t v = b[k * PG / 8];

				if (v == (CPAT | k))
					continue;
				if ((v & TOPMASK) == MARK)
					sh->foreign++;
				else
					sh->other++;
				b[k * PG / 8] = CPAT | k;
			}
		// Not this MM: no wait for the turnstile of the writer.
		for (k = 0; k < 200; k++)
			if (syscall(SYS_futex, &sh->fwake, FUTEX_WAKE_OP, 0, NULL, &sh->fword,
				    FUTEX_OP(FUTEX_OP_ADD, 1, FUTEX_OP_CMP_EQ, 0)) >= 0)
				sh->fops++;
		sh->cpass++;
	}
	_exit(0);
}

// The second thread on CPU 0: fork, free, collapse and compact in turn.
static int disturb(int secs)
{
	long long end = now_ms() + secs * 1000LL;
	pthread_t w;
	long round = 0;
	int st;

	if (pin(0) != 0 || pthread_create(&w, NULL, writer, NULL) != 0)
		return 2;
	while (!sh->ready && !sh->other)
		usleep(1000);
	while (now_ms() < end && !sh->other) {
		pid_t c;
		int fd;

		switch (round++ % 4) {
		case 0:
			c = fork();
			if (c == 0)
				_exit(fork_child());
			if (c > 0 && waitpid(c, &st, 0) == c && WIFEXITED(st))
				sh->fork += WEXITSTATUS(st);
			sh->forks++;
			break;
		case 1:
			madvise((void *)unm, NU * PG, MADV_DONTNEED);
			sh->dontneeds++;
			break;
		case 2:
			if (madvise((void *)reg, NR * PG, MADV_COLLAPSE) == 0)
				sh->collapses++;
			break;
		case 3:
			fd = open("/proc/sys/vm/compact_memory", O_WRONLY | O_CLOEXEC);
			if (fd >= 0 && write(fd, "1", 1) == 1)
				sh->compacts++;
			if (fd >= 0)
				close(fd);
			break;
		}
	}
	sh->stop = 1;
	pthread_join(w, NULL);
	return 0;
}

// 0 when no counter goes up in secs seconds of the test.
int tlbsmp_check(int secs)
{
	long long t0 = now_ms();
	pid_t t, c;
	int st = 0, cst = 0;
	char *r;

	if (sysconf(_SC_NPROCESSORS_ONLN) < 2) {
		printf("podos-boot: tlbsmp: fail: needs 2 CPUs, has %ld\n", sysconf(_SC_NPROCESSORS_ONLN));
		return 1;
	}
	sh = mmap(NULL, PG, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	// The region of the writer starts at a 2 MiB boundary, for THP.
	r = mmap(NULL, NR * PG + HUGE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	unm = mmap(NULL, NU * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	if (sh == MAP_FAILED || r == MAP_FAILED || unm == MAP_FAILED || secs <= 0) {
		printf("podos-boot: tlbsmp: fail: cannot start\n");
		return 1;
	}
	reg = (volatile uint64_t *)(((uintptr_t)r + HUGE - 1) & ~(HUGE - 1));
	madvise((void *)reg, NR * PG, MADV_HUGEPAGE);
	madvise((void *)unm, NU * PG, MADV_NOHUGEPAGE);
	fflush(stdout);
	c = fork();
	if (c == 0)
		checker();
	t = fork();
	if (t == 0)
		_exit(disturb(secs));
	if (c < 0 || t < 0) {
		printf("podos-boot: tlbsmp: fail: fork\n");
		sh->stop = 1;
		return 1;
	}
	while (waitpid(t, &st, WNOHANG) == 0) {
		if (now_ms() - t0 > (secs + 30) * 1000LL) {
			kill(t, SIGKILL);
			waitpid(t, &st, 0);
			st = -1;
			break;
		}
		usleep(50000);
	}
	sh->stop = 1;
	waitpid(c, &cst, 0);
	sh->futex = (uint32_t)(sh->wincs + sh->fops - sh->fword);
	printf("podos-boot: tlbsmp: %lld ms: %ld writer passes, %ld checker passes; %ld forks, %ld frees, "
	       "%ld collapses, %ld compactions, %ld futex ops; lost %ld, fork %ld, foreign %ld, futex %ld, other %ld\n",
	       now_ms() - t0, sh->wpass, sh->cpass, sh->forks, sh->dontneeds, sh->collapses, sh->compacts,
	       sh->fops, sh->lost, sh->fork, sh->foreign, sh->futex, sh->other);
	if (sh->lost)
		printf("podos-boot: tlbsmp: first lost write: page %ld has %#lx, not %#lx\n",
		       sh->lost_k, (unsigned long)sh->lost_v, (unsigned long)sh->lost_want);
	if (st != 0 || !WIFEXITED(cst) || WEXITSTATUS(cst) != 0) {
		printf("podos-boot: tlbsmp: fail: the test did not end in order (status %#x, checker %#x)\n", st, cst);
		return 1;
	}
	if (sh->lost || sh->fork || sh->foreign || sh->futex || sh->other || !sh->forks || !sh->wpass) {
		printf("podos-boot: tlbsmp: fail: a TLB flush or a futex operation did not reach the writer on the other CPU\n");
		return 1;
	}
	return 0;
}
