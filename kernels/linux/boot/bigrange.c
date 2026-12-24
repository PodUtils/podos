// SPDX-License-Identifier: 0BSD
// The check "bigrange" (init.c), for uml-inproc: a request for a large range of
// private memory does not hold up the machine. The host does the work there. When
// the kernel gave it the whole range in one call, its CPU took no interrupt until
// the end, and a CPU that changed a mapping of the same program waited too
// (patch inproc/0130). On each of two CPUs a thread sleeps 1 ms again and again.
// None may sleep for more than a third of the request, or 100 ms on a fast host. A
// third thread, on the CPU beside that of the request, maps and unmaps a page.
// Its longest wait is only printed: it sleeps on the lock of the address space,
// as it does on a native kernel, and its CPU is free.
// MADV_POPULATE_WRITE must not take much longer than MAP_POPULATE: it once took
// each page over into the memory of the guest (patch inproc/0133).
//
// The check "forkcost": a new host process maps some blocks of 2 MiB of the
// kernel at once, those that a fork needs. A fork must use most pages of these
// blocks. When it used one page in each, a fork took twice as long, and which
// blocks these were was a matter of chance (patch inproc/0134).
#define _GNU_SOURCE
#include <pthread.h>
#include <sched.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include "kcheck.h"

#define SIZE (384L << 20)
static volatile long worst[3];	// the sleepers on CPU 0 and 1, the thread that maps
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

	stay_on(i > 0);
	while (!stop) {
		long t = usec();

		if (i == 2) {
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
	static const char *const name[] = {"MAP_POPULATE", "MADV_DONTNEED", "MADV_POPULATE_WRITE", "MADV_DONTNEED", "mlock", "munmap"};
	pthread_t t[3];
	char *p = NULL;
	long first = 0;
	int bad = 0;

	alarm(120);
	stay_on(0);
	for (long i = 0; i < 3; i++)
		if (pthread_create(&t[i], NULL, waiter, (void *)i))
			return 1;
	for (int i = 0; i < 6; i++) {
		long took, most, r = 0;

		usleep(20000);
		worst[0] = worst[1] = worst[2] = 0;
		took = usec();
		if (i == 0)
			r = (p = mmap(NULL, SIZE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_POPULATE, -1, 0)) == MAP_FAILED;
		else
			r = i == 2 ? madvise(p, SIZE, 23 /* MADV_POPULATE_WRITE */) : i < 4 ? madvise(p, SIZE, MADV_DONTNEED) :
			    i == 4 ? mlock(p, SIZE) : munmap(p, SIZE);
		took = usec() - took;
		usleep(20000);	// both have come back from a wait
		most = worst[0] > worst[1] ? worst[0] : worst[1];
		printf("podos-boot: bigrange: %s of 384 MiB: %ld ms; the longest sleep of 1 ms on this CPU %ld us, on the other one %ld us; a new page %ld us\n",
		       name[i], took / 1000, worst[0], worst[1], worst[2]);
		if (r || (most > 100000 && most > took / 3)) {
			printf("podos-boot: bigrange: fail: %s\n", r ? "the call" : "the whole request was one call of the host");
			bad = 1;
		}
		if (p == MAP_FAILED)
			break;
		first = i ? first : took;
		if (i == 2 && took > 8 * first + 200000) {
			printf("podos-boot: bigrange: fail: MADV_POPULATE_WRITE is not work of the host\n");
			bad = 1;
		}
	}
	stop = 1;
	for (int i = 0; i < 3; i++)
		pthread_join(t[i], NULL);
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

int forkcost_check(void)
{
	char line[200];
	unsigned long blocks = 0, ranges, used = 0, pages = 0, samples = 0;
	long t = usec();
	FILE *f;

	for (int i = 0; i < 600; i++) {
		pid_t k = fork();

		if (!k)
			_exit(0);
		if (k < 0 || waitpid(k, NULL, 0) != k)
			return 1;
	}
	t = usec() - t;
	f = fopen("/proc/inproc", "r");
	while (f && fgets(line, sizeof(line), f))
		if (sscanf(line, "busy kernel memory: %lu blocks in %lu ranges, %lu of %lu pages used, %lu samples", &blocks, &ranges,
			   &used, &pages, &samples) == 5)
			break;
	if (f)
		fclose(f);
	printf("podos-boot: forkcost: fork and wait %ld us; %lu blocks, %lu of %lu pages used, %lu samples\n", t / 600, blocks, used,
	       pages, samples);
	if (samples < 4 || used * 2 < pages) {
		printf("podos-boot: forkcost: fail: %s\n", samples < 4 ? "no sample" : "each fork maps pages that it does not use");
		return 1;
	}
	return 0;
}
