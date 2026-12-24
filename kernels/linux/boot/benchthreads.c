// SPDX-License-Identifier: 0BSD
// "benchthreads MS N" of /checks: the cost of an operation while 1, 2, ... N
// threads of one program do it at the same time, one line
// "podos-bench: NAME_THREADSt VALUE ns" each. VALUE is the time divided by the
// operations of all threads: with side-by-side threads it goes down with their
// number. It has no limit: check.sh keeps the lines in bench.txt.
//   syscall   getppid()
//   fault     the first write to a page of private memory
//   compute   1000 steps of a multiplication
//   mapunmap  mmap() of 16 pages, a write to each, munmap()
//   fork      fork() and wait of a program that has N threads (one thread forks)
#define _GNU_SOURCE
#include <pthread.h>
#include <sched.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define PG 4096UL
#define FAULTS 512

int benchthreads_check(const char *line);

static atomic_int go, stop;
static atomic_long done;
static void (*work)(void);

static long long now_ns(void)
{
	struct timespec t;

	syscall(SYS_clock_gettime, CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000000000LL + t.tv_nsec;
}

static void w_syscall(void)
{
	for (int i = 0; i < 100; i++)
		syscall(SYS_getppid);
	atomic_fetch_add(&done, 100);
}

static void w_fault(void)
{
	char *p = mmap(NULL, FAULTS * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

	if (p == MAP_FAILED)
		return;
	madvise(p, FAULTS * PG, MADV_NOHUGEPAGE);
	for (size_t i = 0; i < FAULTS; i++)
		p[i * PG] = 1;
	munmap(p, FAULTS * PG);
	atomic_fetch_add(&done, FAULTS);
}

static void w_compute(void)
{
	volatile unsigned long x = 1;

	for (int i = 0; i < 100000; i++)
		x = x * 6364136223846793005UL + 1;
	atomic_fetch_add(&done, 100);
}

static void w_mapunmap(void)
{
	for (int k = 0; k < 10; k++) {
		char *p = mmap(NULL, 16 * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

		if (p == MAP_FAILED)
			return;
		for (size_t i = 0; i < 16; i++)
			p[i * PG] = 1;
		munmap(p, 16 * PG);
	}
	atomic_fetch_add(&done, 10);
}

static void *thread(void *arg)
{
	(void)arg;
	while (!atomic_load(&go))
		sched_yield();
	while (!atomic_load(&stop))
		work();
	return NULL;
}

static void one(const char *name, void (*w)(void), int threads, int ms)
{
	pthread_t t[16];
	long long t0;
	int k = 0;

	work = w;
	go = stop = 0;
	done = 0;
	while (k < threads && pthread_create(&t[k], NULL, thread, NULL) == 0)
		k++;
	t0 = now_ns();
	go = 1;
	usleep(ms * 1000);
	stop = 1;
	for (int i = 0; i < k; i++)
		pthread_join(t[i], NULL);
	t0 = now_ns() - t0;
	printf("podos-bench: %s_%dt %lld ns\n", name, k, done ? t0 / (long long)done : -1LL);
	fflush(stdout);
}

static void *sleeper(void *arg)
{
	(void)arg;
	while (!atomic_load(&stop))
		usleep(1000);
	return NULL;
}

static void forks(int threads, int ms)
{
	pthread_t t[16];
	long long t0;
	long n = 0;
	int k = 0, st;

	stop = 0;
	while (k < threads - 1 && pthread_create(&t[k], NULL, sleeper, NULL) == 0)
		k++;
	t0 = now_ns();
	while (now_ns() - t0 < ms * 1000000LL) {
		pid_t p = fork();

		if (p == 0)
			_exit(0);
		if (p < 0 || waitpid(p, &st, 0) != p)
			break;
		n++;
	}
	t0 = now_ns() - t0;
	stop = 1;
	for (int i = 0; i < k; i++)
		pthread_join(t[i], NULL);
	printf("podos-bench: fork_%dt %lld ns\n", k + 1, n ? t0 / n : -1LL);
	fflush(stdout);
}

// 0 pass, -1 not a check of this file.
int benchthreads_check(const char *line)
{
	int ms, n;

	if (sscanf(line, "benchthreads %d %d", &ms, &n) != 2 || n < 1 || n > 16 || ms < 1)
		return -1;
	for (int k = 1; k <= n; k *= 2) {
		one("syscall", w_syscall, k, ms);
		one("fault", w_fault, k, ms);
		one("compute", w_compute, k, ms);
		one("mapunmap", w_mapunmap, k, ms);
		forks(k, ms);
	}
	return 0;
}
