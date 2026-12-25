// SPDX-License-Identifier: 0BSD
// The check "bigrange" (init.c), for uml-inproc: a request for a large range of
// private memory does not hold up the machine. The host does the work there. When
// the kernel gave it the whole range in one call, its CPU took no interrupt until
// the end, and a CPU that changed a mapping of the same program waited too
// (patch inproc/0130; mmap(MAP_FIXED) over memory in use: 0149). On each of two
// CPUs a thread sleeps 1 ms again and again. When the whole request is one call,
// one of them sleeps as long as that takes, on each host and each time. So a request
// is good when, in 3 of at most 9 rounds, no sleep was longer than half of it: a host
// with other work can hold up a CPU in some rounds, but not in most. A third thread, on
// the CPU beside that of the request, maps and unmaps a page. Its longest wait is
// only printed: it sleeps on the lock of the address space, as it does on a native
// kernel, and its CPU is free.
//
// The check "populate": MADV_POPULATE_WRITE is work of the host. It once took each
// page over into the memory of the guest (patch inproc/0133). And the answers are
// those of a native kernel (patch inproc/0146): mlock() of memory with no access is
// an error, mlock2(MLOCK_ONFAULT) fills nothing, a page that a fork child shares does
// not end the work, a program file that was cut gives EFAULT, and private memory of
// /dev/zero is memory like any other.
#define _GNU_SOURCE
#include <pthread.h>
#include <sched.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/sysmacros.h>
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

enum { POPULATE, ZAP, POPULATE_WRITE, ZAP2, LOCK, UNMAP, OVER, PARTS };

// One request. Its time in us, or -1.
static long request(int what, char **p)
{
	const int rw = PROT_READ | PROT_WRITE, flags = MAP_PRIVATE | MAP_ANONYMOUS;
	long t = usec(), r = 0;

	switch (what) {
	case POPULATE:
		*p = mmap(NULL, SIZE, rw, flags | MAP_POPULATE, -1, 0);
		r = *p == MAP_FAILED;
		break;
	case ZAP:
	case ZAP2:
		r = madvise(*p, SIZE, MADV_DONTNEED);
		break;
	case POPULATE_WRITE:
		r = madvise(*p, SIZE, 23);
		break;
	case LOCK:
		r = mlock(*p, SIZE);
		break;
	case UNMAP:
		r = munmap(*p, SIZE);
		break;
	case OVER:
		r = mmap(*p, SIZE, PROT_NONE, flags | MAP_FIXED | MAP_NORESERVE, -1, 0) != *p;
	}
	return r ? -1 : usec() - t;
}

static int child(void)
{
	static const char *const name[] = {"MAP_POPULATE", "MADV_DONTNEED", "MADV_POPULATE_WRITE", "MADV_DONTNEED", "mlock", "munmap", "mmap(MAP_FIXED)"};
	long took[PARTS], slept[PARTS], page[PARTS];
	int good[PARTS] = {0}, left = PARTS, round;
	pthread_t t[3];
	char *p = NULL;

	alarm(200);
	stay_on(0);
	for (long i = 0; i < 3; i++)
		if (pthread_create(&t[i], NULL, waiter, (void *)i))
			return 1;
	for (round = 0; round < 9 && left; round++) {
		for (int i = 0; i < PARTS; i++) {
			long us, most;

			if (i == OVER)	// memory in use again
				p = mmap(NULL, SIZE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_POPULATE, -1, 0);
			usleep(20000);
			worst[0] = worst[1] = worst[2] = 0;
			us = p == MAP_FAILED ? -1 : request(i, &p);
			usleep(20000);	// all have come back from a wait
			if (us < 0) {
				printf("podos-boot: bigrange: fail: %s: the call\n", name[i]);
				return 1;
			}
			most = (worst[0] > worst[1] ? worst[0] : worst[1]) - 1000;	// what is more than the sleep itself
			if (most < us / 2)
				left -= ++good[i] == 3;
			if (!round || most * took[i] < slept[i] * us)	// the best round is printed
				took[i] = us, slept[i] = most, page[i] = worst[2];
		}
		munmap(p, SIZE);
	}
	for (int i = 0; i < PARTS; i++) {
		printf("podos-boot: bigrange: %s of 384 MiB: %ld us; a CPU was held up for %ld us; a new page %ld us\n", name[i], took[i], slept[i], page[i]);
		if (good[i] < 3)
			printf("podos-boot: bigrange: fail: %s: the whole request was one call of the host, but for %d of %d rounds\n", name[i], good[i], round);
	}
	stop = 1;
	for (int i = 0; i < 3; i++)
		pthread_join(t[i], NULL);
	return left != 0;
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

// 1024 pages, one of them a page of the guest that a fork child shares: how many come?
static long shared_page(int *r)
{
	char *p = mmap(NULL, 1024 * 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	int end[2], st;
	long own;
	pid_t k;

	p[100 * 4096] = 1;
	syscall(SYS_futex, p + 100 * 4096, 1 /* FUTEX_WAKE */, 1, 0, 0, 0);	// the kernel takes the page over
	p[100 * 4096] = 2;
	if (pipe(end) != 0 || (k = fork()) < 0)
		return -1;
	if (k == 0) {
		close(end[1]);
		(void)!read(end[0], &st, 1);
		_exit(p[100 * 4096] != 2);
	}
	own = pages(NULL);
	*r = madvise(p, 1024 * 4096, 23);
	own = pages(NULL) - own;
	p[100 * 4096] = 3;
	close(end[0]), close(end[1]);
	waitpid(k, &st, 0);
	munmap(p, 1024 * 4096);
	return st ? -1 : own;	// -1 also when the child saw the write of its parent
}

// 8 MiB of a program file, all of it, then with the file cut to the half
static int program_file(int *whole, int *cut)
{
	int fd = open("/populate", O_RDWR | O_CREAT | O_TRUNC, 0700);
	char *p;

	if (ftruncate(fd, 8 << 20) != 0 || write(fd, "\177ELF", 4) != 4)
		return 1;
	p = mmap(NULL, 8 << 20, PROT_READ | PROT_WRITE, MAP_PRIVATE, fd, 0);
	*whole = madvise(p, 8 << 20, 22 /* MADV_POPULATE_READ */) ? errno : 0;
	munmap(p, 8 << 20);
	p = mmap(NULL, 8 << 20, PROT_READ | PROT_WRITE, MAP_PRIVATE, fd, 0);
	if (ftruncate(fd, 4 << 20) != 0)
		return 1;
	*cut = madvise(p, 8 << 20, 22) ? errno : 0;
	munmap(p, 8 << 20);
	close(fd);
	unlink("/populate");
	return 0;
}

// 1024 pages of private memory of /dev/zero: 0 when both requests bring all of them
static int dev_zero(void)
{
	int fd = open("/zero", O_RDWR), bad = 0;

	if (fd < 0 && (mknod("/zero", S_IFCHR | 0600, makedev(1, 5)) != 0 || (fd = open("/zero", O_RDWR)) < 0))
		return -1;
	for (int i = 0; i < 2; i++) {
		char *p = mmap(NULL, 1024 * 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE, fd, 0);
		long own = pages(NULL);

		if (i ? mlock(p, 1024 * 4096) : madvise(p, 1024 * 4096, 23))
			bad |= 1 << i;
		if (pages(NULL) - own < 1000)
			bad |= 4 << i;
		munmap(p, 1024 * 4096);
	}
	close(fd);
	return bad;
}

int populate_check(void)
{
	enum { LEN = 64 << 20, N = LEN / 4096 };
	const int prot = PROT_READ | PROT_WRITE, flags = MAP_PRIVATE | MAP_ANONYMOUS;
	char *a = mmap(NULL, LEN, prot, flags, -1, 0), *b = mmap(NULL, LEN, prot, flags, -1, 0), *c = mmap(NULL, LEN, PROT_NONE, flags, -1, 0);
	long guest = pages("nr_anon_pages "), own = pages(NULL), took, filled, lazy, came;
	int r1, r2, r3, e3, r4 = -1, whole = -1, cut = -1, bad, zero;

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
	came = shared_page(&r4);
	bad = program_file(&whole, &cut);
	zero = dev_zero();
	printf("podos-boot: populate: 1024 pages, one shared with a child: %d, %ld came; a program file: %s; cut to the half: %s; /dev/zero: %s (%d)\n", r4, came,
	       whole ? strerror(whole) : "ok", cut ? strerror(cut) : "ok", zero ? "wrong" : "ok", zero);
	if (bad || zero || r4 || came < 1000 || whole || cut != EFAULT || r1 || r2 || !r3 || e3 != ENOMEM || filled < N * 3 / 4 || took > N / 4 || lazy > N / 4) {
		printf("podos-boot: populate: fail\n");
		return 1;
	}
	return 0;
}
