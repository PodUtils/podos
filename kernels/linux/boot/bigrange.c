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
// Then mmap(MAP_FIXED) over memory in use, five times (patch inproc/0149).
//
// The check "populate": MADV_POPULATE_WRITE is work of the host. It once took each
// page over into the memory of the guest (patch inproc/0133). And the answers are
// those of a native kernel (patch inproc/0146): mlock() of memory with no access is
// an error, and mlock2(MLOCK_ONFAULT) fills nothing.
#define _GNU_SOURCE
#include <pthread.h>
#include <sched.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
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
	long best = 1L << 40, best_took = 0;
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
	}
	for (int i = 0; i < 5 && p != MAP_FAILED; i++) {
		long took, most;

		p = mmap(NULL, SIZE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_POPULATE, -1, 0);
		if (p == MAP_FAILED)
			break;
		usleep(20000);
		worst[0] = worst[1] = 0;
		took = usec();
		bad |= mmap(p, SIZE, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED | MAP_NORESERVE, -1, 0) != p;
		took = usec() - took;
		usleep(20000);
		most = worst[0] > worst[1] ? worst[0] : worst[1];
		if (most < best)
			best = most, best_took = took;
		munmap(p, SIZE);
	}
	printf("podos-boot: bigrange: mmap(MAP_FIXED) over 384 MiB in use, the best of 5: %ld us; the longest sleep of 1 ms %ld us\n", best_took, best);
	if (best > 10000 && best > best_took / 2) {
		printf("podos-boot: bigrange: fail: the whole mapping was one call of the host\n");
		bad = 1;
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

// A number of /proc/vmstat (pages of the guest) or of /proc/self/statm (field 2, the pages of this program)
static long pages(const char *name)
{
	char buf[16384], *p = buf;
	int fd = open(name ? "/proc/vmstat" : "/proc/self/statm", O_RDONLY), n = read(fd, buf, sizeof(buf) - 1);
	long v = -1;

	close(fd);
	buf[n > 0 ? n : 0] = 0;
	if (name && (p = strstr(buf, name)))
		sscanf(p + strlen(name), "%ld", &v);
	if (!name)
		sscanf(buf, "%*d %ld", &v);
	return v;
}

int populate_check(void)
{
	enum { LEN = 64 << 20, N = LEN / 4096 };
	const int prot = PROT_READ | PROT_WRITE, flags = MAP_PRIVATE | MAP_ANONYMOUS;
	char *a = mmap(NULL, LEN, prot, flags, -1, 0), *b = mmap(NULL, LEN, prot, flags, -1, 0), *c = mmap(NULL, LEN, PROT_NONE, flags, -1, 0);
	long guest = pages("nr_anon_pages "), own = pages(NULL), took, filled, lazy;
	int r1, r2, r3, e3;

	r1 = madvise(a, LEN, 23 /* MADV_POPULATE_WRITE */);
	took = pages("nr_anon_pages ") - guest;
	filled = pages(NULL) - own;
	own = pages(NULL);
	r2 = syscall(SYS_mlock2, b, LEN, 1 /* MLOCK_ONFAULT */);
	lazy = pages(NULL) - own;
	r3 = mlock(c, LEN);
	e3 = errno;
	munmap(a, LEN), munmap(b, LEN), munmap(c, LEN);
	printf("podos-boot: populate: %d pages: MADV_POPULATE_WRITE %d, %ld are there, %ld of them pages of the guest; MLOCK_ONFAULT %d, %ld are there; mlock with no access %d (%s)\n",
	       N, r1, filled, took, r2, lazy, r3, r3 ? strerror(e3) : "no error");
	if (r1 || r2 || !r3 || e3 != ENOMEM || filled < N * 3 / 4 || took > N / 4 || lazy > N / 4) {
		printf("podos-boot: populate: fail\n");
		return 1;
	}
	return 0;
}
