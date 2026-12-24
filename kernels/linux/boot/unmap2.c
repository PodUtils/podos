// SPDX-License-Identifier: 0BSD
// Two threads unmap at the same time (T-096; init.c reads it from /checks
// as "unmap2 S"). It needs 2 CPUs or more.
//
// Thread A unmaps a file range while thread B gives memory back all the
// time. tlb_finish_mmu() of A sees that and flushes the whole address
// space. The VMA of the range is gone by then: a flush that looks at the
// VMAs only leaves the range out. Two faults follow, one for each mode:
//
//   stale: the host mapping of the range is still there. A reads it with no
//   SIGSEGV, and the pages belong to somebody else by now (uml-smp).
//   lost: a later flush over the range finds the old mark in the empty page
//   table, and unmaps the private memory that A has put there
//   (uml-inproc, where private memory belongs to the host).
//
// The range lies below the program, because the flush marks from the first
// VMA to the last and would cover it. The file is mapped one page off, so
// that the range is never one huge page, whose mark the first flush takes.
// The check runs S seconds and fails when a counter is not 0.
#define _GNU_SOURCE
#include <pthread.h>
#include <sched.h>
#include <setjmp.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define LEN (2L << 20)

int unmap2_check(int secs);
extern char __executable_start[];
static volatile int stop;
static int fd;
static sigjmp_buf back;

static void on_cpu(int c)
{
	cpu_set_t s;

	CPU_ZERO(&s);
	CPU_SET(c, &s);
	sched_setaffinity(0, sizeof(s), &s);
}

static char *file_at(char *at, long len)
{
	char *p = mmap(at, len, PROT_READ | PROT_WRITE, MAP_SHARED | (at ? MAP_FIXED : 0), fd, 4096);

	return p == MAP_FAILED ? NULL : p;
}

static void *giver(void *arg)
{
	char *m = file_at(NULL, 64 << 10);

	(void)arg;
	on_cpu(1);
	while (m && !stop) {
		for (int i = 0; i < 64 << 10; i += 4096)
			(void)*(volatile char *)(m + i);
		madvise(m, 64 << 10, MADV_DONTNEED);
	}
	return NULL;
}

static void fault(int sig)
{
	(void)sig;
	siglongjmp(back, 1);
}

static int run(int secs)
{
	char *range = (char *)(((unsigned long)__executable_start & ~(LEN - 1)) - LEN), *low = range - LEN;
	struct sigaction sa = { .sa_handler = fault, .sa_flags = SA_NODEFER };
	long rounds = 0, stale = 0, lost = 0;
	struct timespec t0, t;
	pthread_t b;

	if (low < (char *)LEN) {
		printf("podos-boot: unmap2: skipped: no room below the program (%p)\n", (void *)__executable_start);
		return 0;
	}
	fd = memfd_create("unmap2", 0);
	if (fd < 0 || ftruncate(fd, LEN + 4096) || pthread_create(&b, NULL, giver, NULL)) {
		printf("podos-boot: unmap2: fail: cannot start\n");
		return 1;
	}
	on_cpu(0);
	clock_gettime(CLOCK_MONOTONIC, &t0);
	do {
		volatile long bad = 0;	// it lives over siglongjmp()
		long *q;
		char *l;
		pid_t k;

		if (!file_at(range, LEN))
			break;
		for (long i = 0; i < LEN; i += 65536)
			range[i] = 1;
		munmap(range, LEN);
		signal(SIGSEGV, SIG_DFL);
		sigaction(SIGSEGV, &sa, NULL);
		for (volatile long i = 0; i < LEN; i += 65536)
			if (!sigsetjmp(back, 0)) {
				(void)*(volatile char *)(range + i);
				bad++;
			}
		signal(SIGSEGV, SIG_DFL);
		stale += !!bad;

		q = mmap(range, LEN, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0);
		if (q == MAP_FAILED)
			break;
		for (long i = 0; i < LEN / 8; i += 512)
			q[i] = i + 1;
		// A file mapping below, then a fork: its flush goes over the range.
		l = file_at(low, 8192);
		if (l)
			*l = 1;
		k = fork();
		if (!k)
			_exit(0);
		waitpid(k, NULL, 0);
		bad = 0;
		for (long i = 0; i < LEN / 8; i += 512)
			bad += ((volatile long *)q)[i] != i + 1;
		lost += !!bad;
		munmap(low, 8192);
		munmap(q, LEN);
		rounds++;
		clock_gettime(CLOCK_MONOTONIC, &t);
		// 10 rounds are the least that tests something. A loaded host needs
		// more time for them: seen 1.7 s for one round.
	} while (t.tv_sec - t0.tv_sec < secs || (rounds < 10 && t.tv_sec - t0.tv_sec < 6 * secs));
	stop = 1;
	pthread_join(b, NULL);
	printf("podos-boot: unmap2: %ld rounds; an unmapped range was readable in %ld, private memory was lost in %ld\n", rounds, stale, lost);
	if (rounds < 10) {
		printf("podos-boot: unmap2: fail: fewer than 10 rounds in %d s: too few to test the flush\n", 6 * secs);
		return 1;
	}
	if (stale || lost) {
		printf("podos-boot: unmap2: fail: a flush did not reach a range that two threads unmapped at once\n");
		return 1;
	}
	return 0;
}

int unmap2_check(int secs)
{
	pid_t p;
	int st = 0;

	if (sysconf(_SC_NPROCESSORS_ONLN) < 2) {
		printf("podos-boot: unmap2: fail: needs 2 CPUs\n");
		return 1;
	}
	fflush(stdout);
	p = fork();
	if (!p) {
		st = run(secs);
		fflush(stdout);
		_exit(st);
	}
	if (p < 0 || waitpid(p, &st, 0) != p || !WIFEXITED(st)) {
		printf("podos-boot: unmap2: fail: the test did not end in order (status %#x)\n", st);
		return 1;
	}
	return WEXITSTATUS(st);
}

#ifdef UNMAP2_MAIN
int main(int argc, char **argv)
{
	setvbuf(stdout, NULL, _IONBF, 0);
	return unmap2_check(argc > 1 ? atoi(argv[1]) : 10);
}
#endif
