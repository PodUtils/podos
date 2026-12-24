// SPDX-License-Identifier: 0BSD
// Memory that a program gives back stays unreadable in the upper page tables
// and at the lowest address (T-169; init.c reads it from /checks as "upper S"
// and "low S"). It works with 1 CPU too.
//
// "upper": the program maps anonymous memory R alone in its 1 GiB, writes its
// pages, and then maps a one-page file over all of R in one call, with
// MAP_FIXED, MAP_SHARED and MAP_POPULATE. The kernel frees the old pages and
// tables and flushes the range. MAP_POPULATE faults page 0 and stops at page
// 1, behind the end of the file. The fault puts a new table at the emptied
// 1 GiB entry (or, at a 512 GiB boundary, at the emptied 512 GiB entry).
// Without 0101 the mark of the entry is lost, and the host mappings of pages 1
// and up stay over the freed pages. A read of page 1 and up then returns the
// old contents instead of SIGBUS. The rounds use both boundaries.
//
// "low": thread A loops over MADV_DONTNEED of a large range. Thread B maps a
// page at 0x10000, writes it, unmaps it and reads it. The VMA of that page is
// the lowest mapping and is gone when tlb_finish_mmu() sees the open batch of
// A and makes a full flush. 0102 makes flush_tlb_mm() mark all user addresses.
// With the current configuration, tlb_end_vma() marks the range of the
// removed VMA before tlb_finish_mmu(), so this part also passes without 0102.
// It stays as a guard against a full flush that misses a detached address.
//
// The check runs S seconds. A stale page is a failure. The check prints one
// result line for each part and, on a failure, a line with the reason.
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <setjmp.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define PAGE 4096L
#define PART (2L << 20)		// one PMD: the range of R
#define UPPER_ADDR (1UL << 36)	// 64 GiB: R alone in its 1 GiB
#define TOP_ADDR (1UL << 39)	// 512 GiB: R alone in its 512 GiB
#define LEN (32L << 20)		// the range of thread A
#define LOW 0x10000UL		// the lowest mapping of the program

int refill_upper_check(const char *part, int secs);
int shmem_huge(const char *how);	// filemap.c

static sigjmp_buf back;
static volatile sig_atomic_t armed;

static void on_fault(int sig)
{
	(void)sig;
	if (!armed)
		_exit(2);
	armed = 0;
	siglongjmp(back, 1);
}

static void catch_signals(void)
{
	struct sigaction sa = { 0 };

	sa.sa_handler = on_fault;
	sa.sa_flags = SA_NODEFER;
	sigemptyset(&sa.sa_mask);
	sigaction(SIGBUS, &sa, NULL);
	sigaction(SIGSEGV, &sa, NULL);
}

// 1 when the read gives a signal, 0 when it returns the byte.
static int read_byte(volatile unsigned char *p, unsigned char *out)
{
	int faulted;

	armed = 1;
	faulted = sigsetjmp(back, 1) != 0;
	if (!faulted) {
		*out = *p;
		armed = 0;
	}
	return faulted;
}

// One round of "upper": 0 when page 1 and up cannot be read, 1 when one can
// be read, -1 when the test cannot run.
static int upper_round(unsigned long base, int fd, unsigned char want)
{
	volatile unsigned char *r;
	const long spots[] = { PAGE, 2 * PAGE, PART / 2, PART - PAGE };
	long i;

	r = mmap((void *)base, PART, PROT_READ | PROT_WRITE,
		 MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED_NOREPLACE, -1, 0);
	if (r == MAP_FAILED)
		return -1;
	if ((unsigned long)r != base || madvise((void *)base, PART, MADV_NOHUGEPAGE)) {
		munmap((void *)r, PART);
		return -1;
	}
	for (i = 0; i < PART; i += PAGE)
		r[i] = 0x5a;
	if (mmap((void *)base, PART, PROT_READ | PROT_WRITE,
		 MAP_SHARED | MAP_FIXED | MAP_POPULATE, fd, 0) != (void *)base) {
		munmap((void *)base, PART);
		return -1;
	}
	if (r[0] != want) {
		munmap((void *)base, PART);
		return -1;
	}
	for (i = 0; i < (long)(sizeof(spots) / sizeof(spots[0])); i++) {
		unsigned char v;

		if (!read_byte(r + spots[i], &v)) {
			munmap((void *)base, PART);
			return 1;
		}
	}
	if (munmap((void *)base, PART))
		return -1;
	return 0;
}

static int upper_run(int secs)
{
	struct timespec t0, t;
	unsigned long rounds = 0, bad = 0, at1g = 0, at512g = 0;
	const char *where = "";
	unsigned char want = 0xa5;
	int fd;

	fd = memfd_create("refill-upper", 0);
	if (fd < 0 || ftruncate(fd, PAGE) || pwrite(fd, &want, 1, 0) != 1) {
		printf("podos-boot: upper: fail: cannot start\n");
		if (fd >= 0)
			close(fd);
		return 1;
	}
	catch_signals();
	clock_gettime(CLOCK_MONOTONIC, &t0);
	do {
		unsigned long base = (rounds & 1) ? TOP_ADDR : UPPER_ADDR;
		int r = upper_round(base, fd, want);

		if (r < 0) {
			printf("podos-boot: upper: fail: cannot map the test range\n");
			close(fd);
			return 1;
		}
		if (base == UPPER_ADDR)
			at1g++;
		else
			at512g++;
		rounds++;
		if (r) {
			bad++;
			where = base == UPPER_ADDR ? "1 GiB" : "512 GiB";
			break;
		}
		clock_gettime(CLOCK_MONOTONIC, &t);
	} while (t.tv_sec - t0.tv_sec < secs || rounds < 2);
	close(fd);
	printf("podos-boot: upper: %lu rounds (%lu at 1 GiB, %lu at 512 GiB), %lu bad rounds\n",
	       rounds, at1g, at512g, bad);
	if (bad) {
		printf("podos-boot: upper: fail: memory that was given back is still readable at the %s boundary\n",
		       where);
		return 1;
	}
	if (!at1g || !at512g) {
		printf("podos-boot: upper: fail: the test did not run both boundaries\n");
		return 1;
	}
	return 0;
}

static unsigned char *dontneed_buf;
static volatile int low_stop;
static volatile int low_errno;

static void *dontneed_loop(void *arg)
{
	volatile unsigned char *m = dontneed_buf;

	(void)arg;
	while (!low_stop) {
		long i;

		for (i = 0; i < LEN; i += PAGE)
			m[i] = 1;
		if (madvise(dontneed_buf, LEN, MADV_DONTNEED) && !low_errno)
			low_errno = errno;
	}
	return NULL;
}

static int low_run(int secs)
{
	struct timespec t0, t;
	unsigned long rounds = 0, bad = 0;
	pthread_t th;
	int st = 0;

	dontneed_buf = mmap(NULL, LEN, PROT_READ | PROT_WRITE,
			    MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	if (dontneed_buf == MAP_FAILED) {
		printf("podos-boot: low: fail: cannot start\n");
		return 1;
	}
	madvise(dontneed_buf, LEN, MADV_NOHUGEPAGE);
	catch_signals();
	low_stop = 0;
	low_errno = 0;
	if (pthread_create(&th, NULL, dontneed_loop, NULL)) {
		printf("podos-boot: low: fail: cannot start\n");
		munmap(dontneed_buf, LEN);
		return 1;
	}
	clock_gettime(CLOCK_MONOTONIC, &t0);
	do {
		unsigned char v;
		void *p;

		p = mmap((void *)LOW, PAGE, PROT_READ | PROT_WRITE,
			 MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0);
		if (p != (void *)LOW) {
			st = -1;
			break;
		}
		*(volatile unsigned char *)LOW = 0x3c;
		if (munmap((void *)LOW, PAGE)) {
			st = -1;
			break;
		}
		rounds++;
		if (!read_byte((volatile unsigned char *)LOW, &v)) {
			bad++;
			break;
		}
		if (low_errno) {
			st = -2;
			break;
		}
		clock_gettime(CLOCK_MONOTONIC, &t);
	} while (t.tv_sec - t0.tv_sec < secs);
	low_stop = 1;
	pthread_join(th, NULL);
	munmap(dontneed_buf, LEN);
	printf("podos-boot: low: %lu rounds, %lu bad rounds\n", rounds, bad);
	if (st == -1) {
		printf("podos-boot: low: fail: cannot map the low page\n");
		return 1;
	}
	if (st == -2 || low_errno) {
		printf("podos-boot: low: fail: madvise failed (errno %d)\n", low_errno);
		return 1;
	}
	if (bad) {
		printf("podos-boot: low: fail: the unmapped page at 0x10000 is still readable\n");
		return 1;
	}
	if (!rounds) {
		printf("podos-boot: low: fail: the test did not run\n");
		return 1;
	}
	return 0;
}

int refill_upper_check(const char *part, int secs)
{
	int upper = !strcmp(part, "upper");
	pid_t p;
	int st = 0;

	if (!upper && strcmp(part, "low")) {
		printf("podos-boot: %s: fail: unknown check\n", part);
		return 1;
	}
	// With huge pages in shared memory (uml-inproc: always) the file of one
	// page is a page of 2 MiB: a read behind its end gives 0, not SIGBUS.
	if (upper)
		shmem_huge("never");
	fflush(stdout);
	p = fork();
	if (!p) {
		alarm(secs + 10);
		st = upper ? upper_run(secs) : low_run(secs);
		fflush(stdout);
		_exit(st);
	}
	p = p < 0 || waitpid(p, &st, 0) != p ? -1 : p;
	if (upper)
		shmem_huge(NULL);
	if (p < 0 || !WIFEXITED(st)) {
		printf("podos-boot: %s: fail: the test did not end in order (status %#x)\n",
		       part, st);
		return 1;
	}
	return WEXITSTATUS(st);
}
