// SPDX-License-Identifier: 0BSD
// Shared mappings of files (T-167, T-168; init.c reads them from /checks).
//
//   growmap    mremap() grows a mapping of a file and moves it. The pages
//              around the new part must not count as mapped after the
//              program has ended. Else the kernel writes "Bad rss-counter
//              state" and "Bad page cache", and never gives them back.
//   hugezap S  for S seconds, 2 MiB of a memfd are taken away and written
//              again, while other threads read the mapping. The mapping must
//              not show the memory that was freed. A kernel with the fault
//              fails within seconds with 4 CPUs, but not each time with 2.
//              The kernel must map huge pages, else the check says so.
#define _GNU_SOURCE
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/klog.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

#define PAGE 4096L
#define HUGE (2L << 20)
#define PARTS 16
#define WRITERS 3
#define THREADS 7

int growmap_check(void);
int hugezap_check(int secs);

static int bad_lines(void)	// what the kernel log has of leaked pages
{
	static char log[1 << 20];
	int n = klogctl(3 /* SYSLOG_ACTION_READ_ALL */, log, sizeof(log) - 1), bad = 0;

	log[n > 0 ? n : 0] = 0;
	for (char *p = log; (p = strstr(p, "Bad ")); p++)
		bad += !strncmp(p, "Bad rss-counter", 15) || !strncmp(p, "Bad page cache", 14);
	return n < 0 ? -1 : bad;
}

// The bytes of page i are i + 1. Every third page was written through the mapping.
// The new part begins 15 pages behind a multiple of 64 KiB: a fault there also
// fills the 15 entries before it, if nothing stops it.
static int grow(int file, long from, long to)
{
	char *area = mmap(NULL, 1024 * PAGE, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0), *p, *q, *place;
	int wrong = 0;

	if (area == MAP_FAILED)
		return 1;
	place = (char *)(((unsigned long)area + 512 * PAGE) & ~(16 * PAGE - 1UL)) + (127 - from) * PAGE;
	p = mmap(area, from * PAGE, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_FIXED, file, 0);
	if (p != area)
		return 1;
	for (long i = 0; i < from; i++) {
		wrong += p[i * PAGE] != (char)(i + 1);
		if (i % 3 == 0)
			p[i * PAGE + 1] = 7;
	}
	q = mremap(p, from * PAGE, to * PAGE, MREMAP_MAYMOVE | MREMAP_FIXED, place);
	if (q != place)
		return 1;
	for (long i = 0; i < to; i++)
		wrong += q[i * PAGE] != (char)(i + 1) || (i < from && i % 3 == 0 && q[i * PAGE + 1] != 7);
	return !!wrong;
}

int growmap_check(void)
{
	static const long from[] = {1, 11, 16, 31, 100};
	int before = bad_lines(), failed = 0, st, after;
	char page[PAGE];

	for (unsigned i = 0; i < sizeof(from) / sizeof(*from); i++) {
		int file = open("/growmap", O_RDWR | O_CREAT | O_TRUNC, 0600);
		pid_t k;

		for (long n = 0; n < 120; n++) {
			memset(page, (int)n + 1, sizeof(page));
			if (write(file, page, sizeof(page)) != (ssize_t)sizeof(page))
				failed++;
		}
		k = fork();
		if (!k)
			_exit(grow(file, from[i], 120));
		if (k < 0 || waitpid(k, &st, 0) != k || st)
			failed++;
		close(file);
		unlink("/growmap");	// each page that still counts as mapped gives a line
	}
	after = bad_lines();
	printf("podos-boot: growmap: %d runs with wrong contents, %d lines of the kernel about leaked pages\n", failed, after - before);
	if (failed || before < 0 || after != before) {
		printf("podos-boot: growmap: fail: a mapping of a file that grew and moved\n");
		return 1;
	}
	return 0;
}

static char *map;
static int fd;
static volatile int stop;
static long rounds, stale;

static void *reader(void *arg)
{
	for (unsigned long i = (unsigned long)arg; !stop; i++)
		(void)*(volatile char *)(map + i % PARTS * HUGE + i * 7919 % 512 * PAGE);
	return NULL;
}

static void *writer(void *arg)
{
	long round = 1, r = (long)arg, seen;

	for (; !stop; r = r + WRITERS < PARTS ? r + WRITERS : (long)arg) {
		long want = ++round << 8 | r;

		if (fallocate(fd, FALLOC_FL_PUNCH_HOLE | FALLOC_FL_KEEP_SIZE, r * HUGE, HUGE))
			return NULL;
		(void)*(volatile long *)(map + r * HUGE);
		if (pwrite(fd, &want, sizeof(want), r * HUGE) != sizeof(want))
			return NULL;
		seen = *(volatile long *)(map + r * HUGE);
		__sync_fetch_and_add(&rounds, 1);
		if (seen == want)
			continue;
		__sync_fetch_and_add(&stale, 1);
		mmap(map + r * HUGE, HUGE, PROT_READ, MAP_SHARED | MAP_FIXED, fd, r * HUGE);
	}
	return map;	// not NULL: it came to the end
}

static long huge_mapped(void)
{
	FILE *f = fopen("/proc/vmstat", "r");
	char line[128];
	long n = -1;

	while (f && fgets(line, sizeof(line), f))
		if (sscanf(line, "thp_file_mapped %ld", &n) == 1)
			break;
	if (f)
		fclose(f);
	return n;
}

int hugezap_check(int secs)
{
	long before = huge_mapped(), huge;
	int failed = 0;
	pthread_t t[THREADS];
	char *area;

	fd = memfd_create("hugezap", 0);
	area = mmap(NULL, (PARTS + 1) * HUGE, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	map = (char *)(((unsigned long)area + HUGE - 1) & ~(HUGE - 1));
	if (fd < 0 || ftruncate(fd, PARTS * HUGE) || area == MAP_FAILED ||
	    mmap(map, PARTS * HUGE, PROT_READ, MAP_SHARED | MAP_FIXED, fd, 0) != map) {
		printf("podos-boot: hugezap: fail: cannot start\n");
		return 1;
	}
	for (long i = 0; i < THREADS; i++)
		if (pthread_create(&t[i], NULL, i < WRITERS ? writer : reader, (void *)(i % WRITERS))) {
			printf("podos-boot: hugezap: fail: no thread\n");
			return 1;
		}
	sleep(secs);
	stop = 1;
	for (int i = 0; i < THREADS; i++) {
		void *end;

		pthread_join(t[i], &end);
		failed += i < WRITERS && !end;
	}
	munmap(area, (PARTS + 1) * HUGE);
	close(fd);
	huge = huge_mapped() - before;
	printf("podos-boot: hugezap: %ld rounds, %ld huge pages mapped; freed memory was still mapped in %ld\n", rounds, huge, stale);
	if (failed || stale || rounds < 10 || huge < 1) {
		printf("podos-boot: hugezap: fail: %s\n", stale ? "a huge page stayed mapped after it was freed" : "the test did not run");
		return 1;
	}
	return 0;
}

#ifdef FILEMAP_MAIN
int main(int argc, char **argv)
{
	setvbuf(stdout, NULL, _IONBF, 0);
	return growmap_check() | hugezap_check(argc > 1 ? atoi(argv[1]) : 10);
}
#endif
