// SPDX-License-Identifier: 0BSD
// The check "bigrange" (init.c), for uml-inproc: a request for a large range of
// private memory does not hold up the machine. The host does the work there. When
// the kernel gave it the whole range in one call, its CPU took no interrupt until
// the end, and a CPU that changed a mapping of the same program waited too
// (patch inproc/0130). One thread sleeps 1 ms again and again on the CPU of the
// request, another one maps and unmaps a page on the next CPU. Neither may wait
// for more than a third of the request, or 100 ms on a fast host.
#define _GNU_SOURCE
#include <pthread.h>
#include <sched.h>
#include <stdio.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include "kcheck.h"

#define SIZE (384L << 20)
static volatile long worst[2];
static volatile int stop;

static long usec(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000000L + t.tv_nsec / 1000;
}

static void stay_on(int cpu)
{
	cpu_set_t s;

	CPU_ZERO(&s);
	CPU_SET(cpu, &s);
	sched_setaffinity(0, sizeof(s), &s);
}

static void *waiter(void *arg)
{
	long i = (long)arg;

	stay_on((int)i);
	while (!stop) {
		long t = usec();

		if (i) {
			char *p = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);

			if (p == MAP_FAILED)
				continue;
			*p = 1;
			munmap(p, 4096);
		} else {
			usleep(1000);
		}
		t = usec() - t;
		if (t > worst[i])
			worst[i] = t;
	}
	return NULL;
}

static int child(void)
{
	static const char *const name[] = {"MAP_POPULATE", "MADV_DONTNEED", "mlock", "munmap"};
	pthread_t t[2];
	char *p = NULL;
	int bad = 0;

	alarm(120);
	stay_on(0);
	for (long i = 0; i < 2; i++)
		if (pthread_create(&t[i], NULL, waiter, (void *)i))
			return 1;
	for (int i = 0; i < 4; i++) {
		long took, most, r = 0;

		usleep(20000);
		worst[0] = worst[1] = 0;
		took = usec();
		if (i == 0)
			r = (p = mmap(NULL, SIZE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_POPULATE, -1, 0)) == MAP_FAILED;
		else
			r = i == 1 ? madvise(p, SIZE, MADV_DONTNEED) : i == 2 ? mlock(p, SIZE) : munmap(p, SIZE);
		took = usec() - took;
		usleep(20000);	// both have come back from a wait
		most = worst[0] > worst[1] ? worst[0] : worst[1];
		printf("podos-boot: bigrange: %s of 384 MiB: %ld ms; the longest wait on this CPU %ld us, on the other one %ld us\n",
		       name[i], took / 1000, worst[0], worst[1]);
		if (r || (most > 100000 && most > took / 3)) {
			printf("podos-boot: bigrange: fail: %s\n", r ? "the call" : "the whole request was one call of the host");
			bad = 1;
		}
		if (p == MAP_FAILED)
			break;
	}
	stop = 1;
	pthread_join(t[0], NULL);
	pthread_join(t[1], NULL);
	return bad;
}

int bigrange_check(void)
{
	int st = 0;
	pid_t k;

	fflush(stdout);
	k = fork();
	if (!k) {
		st = child();
		fflush(stdout);
		_exit(st);
	}
	return k < 0 || waitpid(k, &st, 0) != k || st;
}
