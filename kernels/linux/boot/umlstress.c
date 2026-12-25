// SPDX-License-Identifier: 0BSD
// The thread stress check of a UML guest ("threads S N" of umlthreads.c).
// The threads of one program change its one memory at the same time: they
// map, write, check, protect and unmap, use the heap, a lock and the vector
// registers, fork and take signals. A stale host mapping, a lost flush or a
// register of another thread gives a value that is not the thread's own.
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define PG 4096UL
#define MAXT 64

int stress_check(int secs, int n);

static atomic_int stop, bad;
static atomic_long rounds[6];
static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
static long shared;
static __thread long tls;

#define BAD(...) do { \
	if (!atomic_exchange(&bad, 1)) { \
		printf("podos-boot: threads: "); \
		printf(__VA_ARGS__); \
		printf("\n"); \
		fflush(stdout); \
	} \
	atomic_store(&stop, 1); \
} while (0)

static void *t_maps(void *arg)
{
	long id = (long)arg, r = 0;
	unsigned int s = id * 7919 + 1;

	while (!stop) {
		size_t n = (1 + rand_r(&s) % 64) * PG, i;
		long *p = mmap(NULL, n, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

		if (p == MAP_FAILED) {
			BAD("mmap: %s", strerror(errno));
			break;
		}
		for (i = 0; i < n / 8; i += 64) {
			if (p[i])
				BAD("thread %ld: a new page holds %lx", id, p[i]);
			p[i] = id << 48 | r << 20 | (long)i;
		}
		if (rand_r(&s) % 4 == 0) {
			mprotect(p, n, PROT_READ);
			mprotect(p, n, PROT_READ | PROT_WRITE);
		}
		if (rand_r(&s) % 8 == 0)
			sched_yield();
		for (i = 0; i < n / 8 && !stop; i += 64)
			if (p[i] != (id << 48 | r << 20 | (long)i))
				BAD("thread %ld: a page of it changed: %lx", id, p[i]);
		munmap(p, n);
		tls = ++r;
		atomic_fetch_add(&rounds[0], 1);
		if (tls != r)
			BAD("thread %ld: another thread's storage", id);
	}
	return NULL;
}

static void *t_heap(void *arg)
{
	unsigned int s = (long)arg * 31;

	while (!stop) {
		size_t n = 1 + rand_r(&s) % 300000;
		unsigned char *p = malloc(n), c = s & 255;

		if (!p)
			continue;
		memset(p, c, n);
		for (size_t i = 0; i < n; i += 997)
			if (p[i] != c)
				BAD("heap: %x, not %x", p[i], c);
		free(p);
		atomic_fetch_add(&rounds[1], 1);
	}
	return NULL;
}

static void *t_locks(void *arg)
{
	(void)arg;
	while (!stop) {
		long v;

		pthread_mutex_lock(&mu);
		v = shared;
		if (v % 1000 == 0)
			sched_yield();
		shared = v + 1;
		pthread_mutex_unlock(&mu);
		atomic_fetch_add(&rounds[2], 1);
	}
	return NULL;
}

static double series(long id)
{
	double x = 0;

	for (int i = 1; i < 20000; i++)
		x += id / (double)i;
	return x;
}

static void *t_fpu(void *arg)
{
	double want = series((long)arg);

	while (!stop) {
		if (series((long)arg) != want)
			BAD("the vector registers of another thread");
		atomic_fetch_add(&rounds[3], 1);
	}
	return NULL;
}

static void *t_forks(void *arg)
{
	static volatile long cow[4096];
	long r = 0;

	(void)arg;
	while (!stop) {
		int st = 0, i;
		pid_t p;

		for (i = 0; i < 4096; i += 512)
			cow[i] = r;
		p = fork();
		if (p == 0) {
			usleep(500);
			for (i = 0; i < 4096; i += 512)
				if (cow[i] != r)
					_exit(1);
			_exit(0);
		}
		if (p < 0) {
			usleep(1000);
			continue;
		}
		for (i = 0; i < 4096; i += 512)
			cow[i] = -1;
		waitpid(p, &st, 0);
		if (st)
			BAD("a forked child saw another memory (status %x)", st);
		r++;
		atomic_fetch_add(&rounds[4], 1);
	}
	return NULL;
}

static void on_usr1(int sig)
{
	(void)sig;
}

static void *t_signals(void *arg)
{
	while (!stop) {
		pthread_kill(*(pthread_t *)arg, SIGUSR1);
		usleep(300);
		atomic_fetch_add(&rounds[5], 1);
	}
	return NULL;
}

// 0 when each thread saw only its own values for secs seconds.
int stress_check(int secs, int n)
{
	static void *(*const f[])(void *) = { t_maps, t_heap, t_locks, t_fpu };
	pthread_t t[MAXT];
	int k = 0;

	if (n < 1 || n > MAXT - 2 || secs < 1)
		return 1;
	signal(SIGUSR1, on_usr1);
	stop = bad = 0;
	shared = 0;
	for (int i = 0; i < 6; i++)
		rounds[i] = 0;
	for (long i = 0; i < n; i++)
		if (pthread_create(&t[k], NULL, f[i % 4], (void *)(i + 1)) == 0)
			k++;
	if (k == 0)
		return 1;
	if (pthread_create(&t[k], NULL, t_forks, NULL) == 0)
		k++;
	if (pthread_create(&t[k], NULL, t_signals, &t[0]) == 0)
		k++;
	// By the clock: with one host thread for all, each sleep ends late.
	for (time_t end = time(NULL) + secs; time(NULL) < end && !stop;)
		usleep(100000);
	stop = 1;
	// The thread that sends signals to t[0] first: t[0] must live until then.
	for (int i = k - 1; i >= 0; i--)
		pthread_join(t[i], NULL);
	if (shared != rounds[2])
		BAD("lock: %ld of %ld", shared, (long)rounds[2]);
	if (k != n + 2)
		BAD("%d of %d threads started", k, n + 2);
	printf("podos-boot: threads: %d for %d s: maps %ld heap %ld locks %ld fpu %ld forks %ld signals %ld: %s\n", n, secs,
	       rounds[0], rounds[1], rounds[2], rounds[3], rounds[4], rounds[5], bad ? "bad" : "ok");
	return bad || !rounds[0] || (n > 1 && !rounds[1]) || (n > 2 && !rounds[2]) || (n > 3 && !rounds[3]) || !rounds[4] || !rounds[5];
}
