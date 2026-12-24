// SPDX-License-Identifier: 0BSD
// Mappings of files (T-167, T-168; init.c reads them from /checks).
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
//   around     a program maps a page of a file below the kernel image and one
//              above it (uml-inproc: 0x60000000), and gives both back with one
//              munmap(). The kernel must not go with them.
//   chunk S    pages of a private mapping of a program file that the kernel
//              took over are given back, while another thread faults beside
//              them. Each page then has the contents of the file again.
//   swapped    a page of a private mapping of a program file that the kernel
//              took over and that the program wrote goes to the swap (zram).
//              Then the program touches a page beside it. The written page must
//              keep its contents, and not show the bytes of the file.
//   remote [DEV]  a huge page of a memfd (of a file on the ext4 of DEV) is taken away from a program that no guest
//              CPU runs, and process_vm_readv() of another program then puts a
//              page table there. The program must not see the memory that was
//              freed (patch 0100).
#define _GNU_SOURCE
#include <fcntl.h>
#include <linux/futex.h>
#include <signal.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/klog.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/swap.h>
#include <sys/syscall.h>
#include <sys/uio.h>
#include <sys/wait.h>
#include <unistd.h>

#define PAGE 4096L
#define HUGE (2L << 20)
#define PARTS 16
#define WRITERS 3
#define THREADS 7

static int growmap_check(void);
static int around_check(void);
static int chunk_check(int secs);
static int swapped_check(void);
static int hugezap_check(int secs);
static int remote_check(const char *dev);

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

static int growmap_check(void)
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

static int around_check(void)
{
	char *low = (char *)0x5f000000, *high = (char *)0x7f000000;
	int file = memfd_create("around", 0);

	if (file < 0 || ftruncate(file, PAGE) ||
	    mmap(low, PAGE, PROT_READ, MAP_SHARED | MAP_FIXED_NOREPLACE, file, 0) != low ||
	    mmap(high, PAGE, PROT_READ, MAP_SHARED | MAP_FIXED_NOREPLACE, file, 0) != high) {
		printf("podos-boot: around: fail: no mapping at %p and %p\n", (void *)low, (void *)high);
		return 1;
	}
	(void)*(volatile char *)low;
	(void)*(volatile char *)high;
	printf("podos-boot: around: unmap below and above the kernel at once\n");
	fflush(stdout);
	munmap(low, high + PAGE - low);
	close(file);
	usleep(1000);
	printf("podos-boot: around: the kernel is still there\n");
	return 0;
}

static char *map;
static int fd;
static volatile int stop;
static long rounds, stale;

#define CHUNK 64	// pages that the kernel maps in one step from a program file

// A thread has every second page: the other one makes holes and faults beside it.
static void *taker(void *arg)
{
	for (long n = (long)arg; !stop; n += 2) {
		volatile int *p = (volatile int *)(map + n % CHUNK * PAGE);
		int want = (int)(n % CHUNK) + 1;

		*p = -1;
		syscall(SYS_futex, p, FUTEX_WAKE, 1, 0, 0, 0);	// the kernel takes the page over
		madvise((void *)p, PAGE, MADV_DONTNEED);
		__sync_fetch_and_add(&rounds, 1);
		if (*p != want)
			__sync_fetch_and_add(&stale, 1);
	}
	return NULL;
}

static int chunk_check(int secs)
{
	int page[PAGE / sizeof(int)] = {0};
	pthread_t t[2];

	fd = open("/chunk", O_RDWR | O_CREAT | O_TRUNC, 0700);
	for (int i = 0; i < 2 * CHUNK; i++) {
		page[0] = i % CHUNK + 1;
		if (write(fd, page, PAGE) != PAGE)
			return 1;
	}
	// 256 KiB of the file, so that one step of the kernel covers all of it
	map = mmap(NULL, CHUNK * PAGE, PROT_READ | PROT_WRITE, MAP_PRIVATE, fd, 0);
	if (map == MAP_FAILED)
		return 1;
	rounds = stale = stop = 0;
	for (long i = 0; i < 2; i++)
		if (pthread_create(&t[i], NULL, taker, (void *)i))
			return 1;
	sleep(secs);
	stop = 1;
	for (int i = 0; i < 2; i++)
		pthread_join(t[i], NULL);
	munmap(map, CHUNK * PAGE);
	close(fd);
	unlink("/chunk");
	printf("podos-boot: chunk: %ld rounds, a page that was given back was still there in %ld\n", rounds, stale);
	if (stale || rounds < 100) {
		printf("podos-boot: chunk: fail: the program sees a page that was freed\n");
		return 1;
	}
	return 0;
}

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

static int put(const char *path, const char *text)
{
	int f = open(path, O_WRONLY), ok = f >= 0 && write(f, text, strlen(text)) > 0;

	if (f >= 0)
		close(f);
	return ok;
}

static int zram_swap(void)	// 64 MiB of swap in compressed memory
{
	unsigned int head[PAGE / 4] = {0};
	char name[64];
	FILE *f = fopen("/sys/class/zram-control/hot_add", "r");
	int n = -1, dev;

	mkdir("/dev", 0755), mount("devtmpfs", "/dev", "devtmpfs", 0, NULL);	// EBUSY when mounted
	if (!f || fscanf(f, "%d", &n) != 1)
		return 0;
	fclose(f);
	snprintf(name, sizeof(name), "/sys/block/zram%d/disksize", n);
	if (!put(name, "64M"))
		return 0;
	head[256] = 1;			// version
	head[257] = (64 << 20) / PAGE - 1;	// the last page
	memcpy((char *)head + PAGE - 10, "SWAPSPACE2", 10);
	snprintf(name, sizeof(name), "/dev/zram%d", n);
	dev = open(name, O_WRONLY);
	n = dev >= 0 && write(dev, head, PAGE) == PAGE && !fsync(dev);
	if (dev >= 0)
		close(dev);
	return n && !swapon(name, 0);
}

static int swapped_check(void)
{
	enum { AT = 20 * CHUNK, PAGES = 40 * CHUNK, SPOT = AT + 9 };	// behind the 4 MiB that a new mapping gets at once
	int page[PAGE / sizeof(int)] = {0}, lost = 0, out = 0;
	volatile int *p;
	char line[64], me[32];

	if (!zram_swap()) {
		printf("podos-boot: swapped: fail: no swap\n");
		return 1;
	}
	mkdir("/swapped", 0755);
	mount("cg", "/swapped", "cgroup2", 0, NULL);
	put("/swapped/cgroup.subtree_control", "+memory");
	mkdir("/swapped/one", 0755);
	snprintf(me, sizeof(me), "%d", getpid());
	put("/swapped/one/cgroup.procs", me);
	for (int round = 0; round < 10; round++) {
		fd = open("/chunk", O_RDWR | O_CREAT | O_TRUNC, 0700);
		for (int i = 0; i < PAGES; i++) {
			page[0] = i + 1;
			if (write(fd, page, PAGE) != PAGE)
				return 1;
		}
		map = mmap(NULL, PAGES * PAGE, PROT_READ | PROT_WRITE, MAP_PRIVATE, fd, 0);
		if (map == MAP_FAILED)
			return 1;
		p = (volatile int *)(map + SPOT * PAGE);
		syscall(SYS_futex, p, FUTEX_WAKE, 1, 0, 0, 0);	// the kernel takes the page over
		*p = -7 - round;
		put("/swapped/one/memory.reclaim", "32M swappiness=200");
		FILE *f = fopen("/swapped/one/memory.swap.current", "r");
		if (f && fgets(line, sizeof(line), f))
			out += atol(line) > 0;
		if (f)
			fclose(f);
		(void)*(volatile char *)(map + (AT + 30) * PAGE);
		lost += *p != -7 - round;
		munmap(map, PAGES * PAGE);
		close(fd);
		unlink("/chunk");	// the kernel keeps its copy of a file that it has seen
	}
	put("/swapped/cgroup.procs", me);
	printf("podos-boot: swapped: 10 rounds, the page was in the swap in %d, its contents were lost in %d\n", out, lost);
	if (lost || !out) {
		printf("podos-boot: swapped: fail: %s\n", lost ? "a page in the swap lost what the program wrote" : "nothing went to the swap");
		return 1;
	}
	return 0;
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

static int hugezap_check(int secs)
{
	long before = huge_mapped(), huge;
	int failed = 0;
	pthread_t t[THREADS];
	char *area;

	rounds = stale = stop = 0;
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

#define REMOTE "/r/remote"
#define SHMEM "/sys/kernel/mm/transparent_hugepage/shmem_enabled"
// Huge pages in shared memory: how ("never", "force"), or NULL for what it was at
// the first call. 0: it is so.
int shmem_huge(const char *how)
{
	static char was[16];
	char line[128] = "", *p;
	int f = open(SHMEM, O_RDWR), r;

	if (!was[0] && read(f, line, sizeof(line) - 1) > 0 && (p = strchr(line, '[')))
		sscanf(p + 1, "%15[a-z_]", was);
	how = how ? how : was;
	r = write(f, how, strlen(how)) < 0;
	close(f);
	return r;
}

// The sleeper: 0 it sees no freed memory, 1 it does, 3 it could not run.
static int sleeper(char *at, int in, int out, int file)
{
	char c = 0;
	int old = 0;

	if (mmap(at, HUGE, PROT_READ | (file ? 0 : PROT_WRITE), MAP_SHARED | MAP_FIXED, fd, 0) != at)
		return 3;
	if (!file)
		memset(at, 0x5a, HUGE);
	else if (madvise(at, HUGE, 25 /* MADV_COLLAPSE */) || at[PAGE] != 0x5a)
		return 3;
	if (write(out, &c, 1) != 1 || read(in, &c, 1) != 1)
		return 3;
	for (long i = 0; i < HUGE; i += PAGE)
		old += at[i] != 0;
	return !!old;
}

// A file of 2 MiB that nobody has open to write.
static int new_file(void)
{
	static char data[HUGE];
	int f = open(REMOTE, O_RDWR | O_CREAT | O_TRUNC, 0600), bad;

	memset(data, 0x5a, HUGE);
	bad = write(f, data, HUGE) != HUGE || fsync(f);
	close(f);
	return bad ? -1 : open(REMOTE, O_RDONLY);
}

static int remote_check(const char *dev)
{
	char *area = mmap(NULL, 2 * HUGE, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	char *at = (char *)(((unsigned long)area + HUGE - 1) & ~(HUGE - 1)), c = 0;
	int cpus = (int)sysconf(_SC_NPROCESSORS_ONLN), ran = 0, shown = 0, st;
	pid_t busy[64], k;

	mkdir("/dev", 0755), mkdir("/r", 0755);
	mount("devtmpfs", "/dev", "devtmpfs", 0, NULL);	// EBUSY when mounted
	if (dev && mount(dev, "/r", "ext4", 0, NULL))
		return printf("podos-boot: remote: fail: cannot mount %s\n", dev), 1;
	// An idle CPU stays in the process that it ran last, and does the unmap.
	for (int i = 0; i < cpus && i < 64; i++)
		if (!(busy[i] = fork()))
			for (;;)
				;
	for (int r = 0; r < 10; r++) {
		struct iovec here = {&c, 1}, there = {at, 1};
		long before = huge_mapped();
		int go[2], up[2], ok, hole;

		fd = dev ? new_file() : memfd_create("remote", 0);
		if (shmem_huge("force") || pipe(go) || pipe(up) || fd < 0 || (!dev && ftruncate(fd, HUGE)))
			break;
		if (!(k = fork()))
			_exit(sleeper(at, go[0], up[1], !!dev));
		close(up[1]);
		ok = read(up[0], &c, 1) == 1 && huge_mapped() > before && !shmem_huge("never");
		usleep(20000);	// the other programs get its CPU
		hole = dev ? open(REMOTE, O_RDWR) : dup(fd);
		ok = ok && !fallocate(hole, FALLOC_FL_PUNCH_HOLE | FALLOC_FL_KEEP_SIZE, 0, HUGE);
		ok = ok && process_vm_readv(k, &here, 1, &there, 1, 0) == 1;
		ok = write(go[1], &c, 1) == 1 && waitpid(k, &st, 0) == k && WIFEXITED(st) && WEXITSTATUS(st) < 2 && ok;
		ran += ok;
		shown += ok && WEXITSTATUS(st);
		close(hole), close(fd), close(go[0]), close(go[1]), close(up[0]);
	}
	for (int i = 0; i < cpus && i < 64; i++)
		kill(busy[i], SIGKILL), waitpid(busy[i], &st, 0);
	shmem_huge(NULL);
	munmap(area, 2 * HUGE), unlink(REMOTE), umount("/r");
	printf("podos-boot: remote: %s: %d rounds, the program saw freed memory in %d\n", dev ? "file" : "memfd", ran, shown);
	if (ran < 10 || shown) {
		printf("podos-boot: remote: fail: %s\n", shown ? "a page table hid a huge page that was not unmapped yet" : "the test did not run");
		return 1;
	}
	return 0;
}

#ifdef FILEMAP_MAIN
int main(int argc, char **argv)
{
	setvbuf(stdout, NULL, _IONBF, 0);
	int secs = argc > 1 ? atoi(argv[1]) : 10;

	return growmap_check() | chunk_check(secs) | hugezap_check(secs) | around_check();
}
#endif

int filemap_check(const char *line)
{
	char dev[32];
	int secs;

	if (sscanf(line, "chunk %d", &secs) == 1)
		return chunk_check(secs);
	if (sscanf(line, "hugezap %d", &secs) == 1)
		return hugezap_check(secs);
	if (!strncmp(line, "growmap", 7))
		return growmap_check();
	if (!strncmp(line, "around", 6))
		return around_check();
	if (!strncmp(line, "remote", 6))
		return remote_check(sscanf(line, "remote %31s", dev) == 1 ? dev : NULL);
	return strncmp(line, "swapped", 7) ? -1 : swapped_check();	// -1: not a line of this file
}
