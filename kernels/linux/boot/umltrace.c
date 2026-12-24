// SPDX-License-Identifier: 0BSD
// Two checks of a UML guest whose programs have threads that run side by side
// (patch linux-7.4/0067; init.c reads each line from /checks):
//
//   threadtrace S  a debugger beside running threads: init traces a program with
//                  four busy threads. It stops one after the other, reads its
//                  registers, makes single steps, and writes into the memory
//                  of the program while the other threads run. Each thread must
//                  see the new value within a second, and keep its registers.
//   threadexec S   one thread of a program calls execve() while the others
//                  compute, map and unmap. The new program must start and end
//                  with 0, each time.
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/ptrace.h>
#include <sys/syscall.h>
#include <sys/user.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define N 4
#define PG 4096UL
#define MAGIC 0x5ca1ab1e00000000UL

int umltrace_check(const char *line);

struct shared {
	atomic_int tid[N], stop, bad;
	atomic_long ack[N], rounds[N];
};
static struct shared *sh;
// A private page: the first write of the tracer has to copy it, while the threads read.
static volatile long *word;

static long now_ms(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

#if defined(__x86_64__)
// Computes with r12 as its mark, and gives back what r12 and the sum are then.
static unsigned long spin(unsigned long mark, unsigned long *sum)
{
	unsigned long s = 0, m = mark;

	__asm__ volatile("movq %[m], %%r12\n\t"
			 "movl $20000, %%ecx\n"
			 "1: addq %%r12, %[s]\n\t"
			 "decl %%ecx\n\t"
			 "jnz 1b\n\t"
			 "movq %%r12, %[m]"
			 : [m] "+r"(m), [s] "+r"(s) : : "r12", "rcx", "cc");
	*sum = s;
	return m;
}

static void *busy(void *arg)
{
	long i = (long)arg;
	unsigned long mark = MAGIC | i, sum;

	atomic_store(&sh->tid[i], (int)syscall(SYS_gettid));
	while (!atomic_load(&sh->stop)) {
		if (spin(mark, &sum) != mark || sum != mark * 20000)
			atomic_fetch_add(&sh->bad, 1);
		atomic_store(&sh->ack[i], word[i * 8]);
		atomic_fetch_add(&sh->rounds[i], 1);
		if (atomic_load(&sh->rounds[i]) % 64 == 0) {
			// The mappings of the program change under the tracer.
			char *p = mmap(NULL, 8 * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

			if (p != MAP_FAILED) {
				p[PG] = (char)i;
				if (p[PG] != (char)i || p[2 * PG])
					atomic_fetch_add(&sh->bad, 1);
				munmap(p, 8 * PG);
			}
		}
	}
	return NULL;
}

static int traced(void)
{
	pthread_t t[N];

	for (long i = 0; i < N; i++)
		if (pthread_create(&t[i], NULL, busy, (void *)i))
			return 2;
	for (int i = 0; i < N; i++)
		pthread_join(t[i], NULL);
	return atomic_load(&sh->bad) != 0;
}

// Wait for a stop of tid: 0, or -1 when it ended or 5 s have gone.
static int stopped(int tid)
{
	long end = now_ms() + 5000;
	int st;

	while (now_ms() < end) {
		pid_t r = waitpid(tid, &st, __WALL | WNOHANG);

		if (r == tid)
			return WIFSTOPPED(st) ? 0 : -1;
		if (r < 0)
			return -1;
		usleep(200);
	}
	return -1;
}

#define FAIL(...) do { \
	printf("podos-boot: threadtrace: " __VA_ARGS__); \
	printf("\n"); \
	kill(p, SIGKILL); \
	while (waitpid(-1, &st, __WALL) > 0) \
		; \
	return 1; \
} while (0)

static int threadtrace(int secs)
{
	long end, n = 0, steps = 0, slowest = 0;
	struct user_regs_struct r;
	int st;
	pid_t p;

	sh = mmap(NULL, PG, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	word = mmap(NULL, PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	if (sh == MAP_FAILED || word == MAP_FAILED)
		return 1;
	word[0] = 0;
	fflush(stdout);
	p = fork();
	if (p == 0)
		_exit(traced());
	if (p < 0)
		return 1;
	for (int i = 0; i < N; i++) {
		int tid;

		for (int k = 0; k < 5000 && !atomic_load(&sh->tid[i]); k++)
			usleep(1000);
		tid = atomic_load(&sh->tid[i]);
		if (!tid || ptrace(PTRACE_SEIZE, tid, 0, 0))
			FAIL("PTRACE_SEIZE of thread %d: %s", i, strerror(errno));
	}
	for (end = now_ms() + secs * 1000; now_ms() < end; n++) {
		int i = n % N, other = (i + 1) % N, tid = atomic_load(&sh->tid[i]);
		long t0, took;

		if (ptrace(PTRACE_INTERRUPT, tid, 0, 0) || stopped(tid))
			FAIL("thread %d does not stop", i);
		// Written for a thread that runs, by way of one that stands still.
		if (ptrace(PTRACE_POKEDATA, tid, (void *)(word + other * 8), (void *)(n + 1)))
			FAIL("PTRACE_POKEDATA: %s", strerror(errno));
		for (t0 = now_ms(); atomic_load(&sh->ack[other]) != n + 1;)
			if (now_ms() - t0 > 1000)
				FAIL("thread %d reads %ld for 1 s after a write of %ld", other,
				     atomic_load(&sh->ack[other]), n + 1);
		took = now_ms() - t0;
		slowest = took > slowest ? took : slowest;
		for (int k = 0; k < 3; k++, steps++) {
			if (ptrace(PTRACE_GETREGS, tid, 0, &r))
				FAIL("PTRACE_GETREGS: %s", strerror(errno));
			if ((r.r12 & 0xffffffff00000000UL) == MAGIC && r.r12 != (MAGIC | i))
				FAIL("thread %d has the registers of thread %d", i, (int)(r.r12 & 0xff));
			if (ptrace(PTRACE_SINGLESTEP, tid, 0, 0) || stopped(tid))
				FAIL("no single step in thread %d", i);
		}
		if (ptrace(PTRACE_CONT, tid, 0, 0))
			FAIL("PTRACE_CONT: %s", strerror(errno));
	}
	atomic_store(&sh->stop, 1);
	for (int i = 0; i < N; i++)
		waitpid(atomic_load(&sh->tid[i]), &st, __WALL);
	if (waitpid(p, &st, 0) != p || st)
		FAIL("the program ended with status %#x, %d wrong values", st, atomic_load(&sh->bad));
	printf("podos-boot: threadtrace: %ld stops of 4 threads, %ld single steps, a write seen after at most %ld ms: ok\n",
	       n, steps, slowest);
	return 0;
}

// ---- threadexec -------------------------------------------------------------

static atomic_int up;

static void *beside(void *arg)
{
	unsigned long sum;

	(void)arg;
	atomic_fetch_add(&up, 1);
	for (;;) {
		char *p = mmap(NULL, 16 * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

		spin(MAGIC, &sum);
		if (p != MAP_FAILED) {
			p[3 * PG] = 1;
			munmap(p, 16 * PG);
		}
	}
	return NULL;
}

static void *execs(void *arg)
{
	char *const argv[] = {"/init", "-exit", NULL}, *const envp[] = {NULL};

	(void)arg;
	while (atomic_load(&up) < N - 1)
		sched_yield();
	execve("/init", argv, envp);
	_exit(3);
}

static int threadexec(int secs)
{
	long end = now_ms() + secs * 1000, n;
	int st;

	fflush(stdout);
	for (n = 0; now_ms() < end; n++) {
		pid_t p = fork();
		pthread_t t;

		if (p == 0) {
			for (int i = 0; i < N - 1; i++)
				if (pthread_create(&t, NULL, beside, NULL))
					_exit(4);
			// Each second time the first thread, whose ID the new program keeps.
			if (n % 2)
				execs(NULL);
			if (pthread_create(&t, NULL, execs, NULL))
				_exit(4);
			beside(NULL);
		}
		for (long late = now_ms() + 20000; p > 0 && waitpid(p, &st, WNOHANG) == 0;) {
			if (now_ms() > late) {
				printf("podos-boot: threadexec: program %ld does not end\n", n);
				kill(p, SIGKILL);
				waitpid(p, &st, 0);
				return 1;
			}
			usleep(200);
		}
		if (p < 0 || st) {
			printf("podos-boot: threadexec: program %ld: status %#x\n", n, p < 0 ? -1 : st);
			return 1;
		}
	}
	printf("podos-boot: threadexec: %ld programs, each replaced by execve() of one of its threads: ok\n", n);
	return 0;
}
#else
static int threadtrace(int secs) { (void)secs; return 1; }
static int threadexec(int secs) { (void)secs; return 1; }
#endif

// 0 pass, 1 fail, -1 not a check of this file.
int umltrace_check(const char *line)
{
	int a;

	if (sscanf(line, "threadtrace %d", &a) == 1)
		return threadtrace(a);
	if (sscanf(line, "threadexec %d", &a) == 1)
		return threadexec(a);
	return -1;
}
