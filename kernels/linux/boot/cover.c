// SPDX-License-Identifier: 0BSD
// The coverage checks of the UML boot check (T-071; init.c reads them
// from /checks) and of some QEMU targets (swapthp only, from /extra). Each runs in a child: a fault does not end init.
//
//   "thpsplit": a 4 MiB region of two huge pages gets an mprotect() of
//   part of a huge page, an mremap() of part of a huge page to a new
//   address and then a growth, an MADV_DONTNEED and a munmap() of part of
//   a huge page. After each step each page must hold its expected words,
//   a write to a read-only page must give SIGSEGV, and a forked child must
//   read the same contents. Then the same with folios of 64 KiB (folios.c).
//
//   "swapthp DEV MIB LIMIT": swap and zswap with THP. The check writes a
//   swap header to the block device DEV and turns swap on. A child in a
//   memory cgroup with memory.max LIMIT MiB writes MIB MiB of huge-page
//   memory (half of the pages compressible, for zswap; half not, for the
//   swap device), then reads each word back. The kernel must swap out
//   (zswpout or pswpout goes up), and each word must stay, with no OOM
//   kill in the cgroup (T-081, patch linux-7.4/0044).
//
//   "forkburst N MS": N children live at once, each writes 64 pages,
//   then all exit. The check prints the number of processes that have
//   memory and sleeps MS ms; check.sh (cover.sh) counts the stub
//   processes on the host then: at most that number, the CPU count and
//   the stub pool (8, seccomp mode), and none with more than 300 mappings
//   after a last child with 1200.
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/fs.h>
#include <setjmp.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/swap.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include "kcheck.h"

#define PG 4096UL
#define HUGE (2UL << 20)
#define THP "/sys/kernel/mm/transparent_hugepage/enabled"
#define NPG ((long)(2 * HUGE / PG))	// pages of the region of thpsplit

// Run fn in a child; wait at most secs seconds. 0 when it exits with 0.
static int in_child(const char *name, int (*fn)(void *), void *arg, int secs)
{
	int st = 0;
	pid_t p = fork();

	if (p == 0) {
		fflush(stdout);
		_exit(fn(arg));
	}
	if (p < 0)
		return 1;
	for (int i = 0; i < secs * 10; i++) {
		if (waitpid(p, &st, WNOHANG) == p)
			goto done;
		usleep(100000);
	}
	kill(p, SIGKILL);
	waitpid(p, &st, 0);
	printf("podos-boot: %s: no end in %d s\n", name, secs);
	return 1;
done:
	if (WIFSIGNALED(st))
		printf("podos-boot: %s: the child ended on signal %d\n", name, WTERMSIG(st));
	return !WIFEXITED(st) || WEXITSTATUS(st) != 0;
}

// thpsplit: seed[i] is the seed of page i: its word w holds seed << 32 | w;
// 0: a zero page; -1: not mapped.
static long seed[NPG];
static sigjmp_buf segv_env;

static void segv_handler(int sig)
{
	(void)sig;
	siglongjmp(segv_env, 1);
}

static uint64_t want(long s, unsigned long w)
{
	return s ? (uint64_t)s << 32 | w : 0;
}

static void fill(uint64_t *pg, long s)
{
	for (unsigned long w = 0; w < PG / 8; w++)
		pg[w] = want(s, w);
}

// The number of pages whose words differ from seed[], or that are not
// mapped as seed[] says (mincore() gives ENOMEM for a hole).
static long verify(char *a, const char *step)
{
	unsigned char v;
	long bad = 0;

	for (long i = 0; i < NPG; i++) {
		uint64_t *pg = (uint64_t *)(a + i * PG);
		int hole = mincore(pg, PG, &v) != 0 && errno == ENOMEM;

		if (hole != (seed[i] == -1)) {
			bad++;
			continue;
		}
		if (hole)
			continue;
		for (unsigned long w = 0; w < PG / 8; w++)
			if (pg[w] != want(seed[i], w)) {
				if (!bad)
					printf("podos-boot: thpsplit: %s: page %ld word %lu is %#llx, not %#llx\n", step, i,
					       w, (unsigned long long)pg[w], (unsigned long long)want(seed[i], w));
				bad++;
				break;
			}
	}
	if (bad)
		printf("podos-boot: thpsplit: %s: %ld pages wrong\n", step, bad);
	return bad;
}

// The kB of AnonHugePages of the mapping at a (/proc/self/smaps).
static long anon_huge_kb(void *a)
{
	char line[256];
	unsigned long lo, hi;
	long kb = -1, in = 0;
	FILE *f = fopen("/proc/self/smaps", "r");

	while (f && fgets(line, sizeof(line), f)) {
		if (sscanf(line, "%lx-%lx ", &lo, &hi) == 2)
			in = (uintptr_t)a >= lo && (uintptr_t)a < hi;
		else if (in && sscanf(line, "AnonHugePages: %ld kB", &kb) == 1)
			break;
	}
	if (f)
		fclose(f);
	return kb;
}

// 1 when a write to p gives no SIGSEGV.
static int writes(volatile uint64_t *p)
{
	struct sigaction sa = {.sa_handler = segv_handler};

	sigaction(SIGSEGV, &sa, NULL);
	if (sigsetjmp(segv_env, 1))
		return 0;
	*p = 1;
	return 1;
}

static int fork_verify(void *a)
{
	return verify(a, "fork") != 0;
}

static int thpsplit(void *arg)
{
	char *raw, *a, *dst;
	long bad = 0, kb, s;
	unsigned long off;

	(void)arg;
	raw = mmap(NULL, 3 * HUGE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	dst = mmap(NULL, HUGE, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	if (raw == MAP_FAILED || dst == MAP_FAILED)
		return 2;
	a = (char *)(((uintptr_t)raw + HUGE - 1) & ~(HUGE - 1));
	madvise(a, 2 * HUGE, MADV_HUGEPAGE);
	for (long i = 0; i < NPG; i++)
		fill((uint64_t *)(a + i * PG), seed[i] = 0x1000 + i);
	kb = anon_huge_kb(a);
	bad += verify(a, "fill");
	// mprotect(): 16 KiB in the middle of the first huge page.
	off = HUGE / 2;
	if (mprotect(a + off, 4 * PG, PROT_READ) != 0)
		return 3;
	bad += verify(a, "mprotect");
	if (writes((uint64_t *)(a + off + PG))) {
		printf("podos-boot: thpsplit: a write to a read-only part of a huge page gave no SIGSEGV\n");
		bad++;
	}
	if (!writes((uint64_t *)(a + off - PG)) || !writes((uint64_t *)(a + off + 4 * PG))) {
		printf("podos-boot: thpsplit: a write next to the read-only part gave SIGSEGV\n");
		bad++;
	}
	fill((uint64_t *)(a + off - PG), seed[off / PG - 1] = 0x2001);
	fill((uint64_t *)(a + off + 4 * PG), seed[off / PG + 4] = 0x2002);
	if (mprotect(a + off, 4 * PG, PROT_READ | PROT_WRITE) != 0)
		return 3;
	fill((uint64_t *)(a + off + PG), seed[off / PG + 1] = 0x2003);
	bad += verify(a, "mprotect back");
	// mremap(): 128 KiB of the second huge page to dst, then a growth.
	off = HUGE + 16 * PG;
	if (mremap(a + off, 32 * PG, 32 * PG, MREMAP_MAYMOVE | MREMAP_FIXED, dst) != dst)
		return 4;
	for (long i = 0; i < 32; i++) {
		s = seed[off / PG + i];
		seed[off / PG + i] = -1;
		for (unsigned long w = 0; w < PG / 8; w += 61)
			if (((uint64_t *)(dst + i * PG))[w] != want(s, w)) {
				printf("podos-boot: thpsplit: mremap: page %ld at the new address is wrong\n", i);
				bad++;
				break;
			}
		fill((uint64_t *)(dst + i * PG), 0x3000 + i);
	}
	bad += verify(a, "mremap");
	dst = mremap(dst, 32 * PG, 64 * PG, MREMAP_MAYMOVE);
	if (dst == MAP_FAILED)
		return 4;
	for (long i = 0; i < 64; i++)
		for (unsigned long w = 0; w < PG / 8; w += 61)
			if (((uint64_t *)(dst + i * PG))[w] != want(i < 32 ? 0x3000 + i : 0, w)) {
				printf("podos-boot: thpsplit: mremap growth: page %ld is wrong\n", i);
				bad++;
				break;
			}
	// MADV_DONTNEED and munmap() of parts of the second huge page.
	off = HUGE + HUGE / 2;
	madvise(a + off, 2 * PG, MADV_DONTNEED);
	seed[off / PG] = seed[off / PG + 1] = 0;
	munmap(a + off + 8 * PG, PG);
	seed[off / PG + 8] = -1;
	bad += verify(a, "madvise and munmap");
	bad += in_child("thpsplit", fork_verify, a, 60);
	printf("podos-boot: thpsplit: AnonHugePages %ld kB after the fill; mprotect, mremap, MADV_DONTNEED, munmap of parts of huge pages, fork: %s\n",
	       kb, bad ? "fault" : "contents as expected");
	fflush(stdout);
	// With THP on, a region with no huge page tests no split.
	if (kb == 0 && exists("/sys/kernel/mm/transparent_hugepage") &&
	    !file_has("/sys/kernel/mm/transparent_hugepage/enabled", "[never]")) {
		printf("podos-boot: thpsplit: THP is on, but the region got no huge page\n");
		bad++;
	}
	return bad != 0 || kb < 0;
}

int thpsplit_check(void)
{
	return in_child("thpsplit", thpsplit, NULL, 60) | in_child("folios", folio_check, NULL, 60);
}

// One line of a file of "NAME VALUE" lines (/proc/vmstat, memory.stat).
static long stat_of(const char *path, const char *name)
{
	char line[256], key[128];
	long v = -1, x;
	FILE *f = fopen(path, "r");

	while (f && fgets(line, sizeof(line), f))
		if (sscanf(line, "%127s %ld", key, &x) == 2 && strcmp(key, name) == 0)
			v = x;
	if (f)
		fclose(f);
	return v;
}

// The first number of a file, or -1.
static long read_long(const char *path)
{
	long v = -1;
	FILE *f = fopen(path, "r");

	if (f) {
		if (fscanf(f, "%ld", &v) != 1)
			v = -1;
		fclose(f);
	}
	return v;
}

static int write_file(const char *path, const char *s)
{
	int fd = open(path, O_WRONLY | O_CLOEXEC);
	int ok = fd >= 0 && write(fd, s, strlen(s)) == (ssize_t)strlen(s);

	if (fd >= 0)
		close(fd);
	if (!ok)
		printf("podos-boot: swapthp: write %s to %s: %s\n", s, path, strerror(errno));
	return !ok;
}

// A swap header of version 1 (mkswap) on the whole device. The header is one
// page of the kernel: 16 KiB on loongarch64, 64 KiB on ppc64le.
static int mkswap(const char *dev)
{
	static uint32_t page[65536 / 4];
	size_t pg = sysconf(_SC_PAGESIZE);
	uint64_t size = 0;
	int fd = open(dev, O_RDWR | O_CLOEXEC), bad;

	if (fd < 0 || ioctl(fd, BLKGETSIZE64, &size) != 0 || pg > sizeof(page) || size < 64 * pg) {
		printf("podos-boot: swapthp: %s: %s\n", dev, fd < 0 ? strerror(errno) : "too small or no size");
		return 1;
	}
	page[1024 / 4] = 1;			// version
	page[1024 / 4 + 1] = size / pg - 1;	// last_page
	memcpy((char *)page + pg - 10, "SWAPSPACE2", 10);
	bad = pwrite(fd, page, pg, 0) != (ssize_t)pg || fsync(fd) != 0;
	close(fd);
	return bad;
}

static long swap_mib;

// The child in the cgroup: a THP region of swap_mib MiB; odd pages (of the
// size of the kernel) get words of a xorshift, which zswap refuses (patch
// 0044), even pages one word repeated.
static int swapthp(void *arg)
{
	size_t len = swap_mib << 20, n = len / 8, wpp = sysconf(_SC_PAGESIZE) / 8;
	uint64_t *p, x = 0x9e3779b97f4a7c15ULL;
	long bad = 0;

	(void)arg;
	if (write_file("/sys/fs/cgroup/swapthp/cgroup.procs", "0"))
		return 2;
	p = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	if (p == MAP_FAILED)
		return 3;
	madvise(p, len, MADV_HUGEPAGE);
	for (int pass = 0; pass < 2; pass++) {
		x = 0x9e3779b97f4a7c15ULL;
		for (size_t i = 0; i < n; i++) {
			uint64_t v = i;

			if ((i / wpp) & 1) {
				x ^= x << 13, x ^= x >> 7, x ^= x << 17;
				v = x;
			} else {
				v = i / wpp | 0xa5a5000000000000ULL;
			}
			if (pass == 0)
				p[i] = v;
			else if (p[i] != v && bad++ == 0)
				printf("podos-boot: swapthp: word %zu is %#llx, not %#llx\n", i,
				       (unsigned long long)p[i], (unsigned long long)v);
		}
	}
	return bad != 0;
}

#define KHUGEPAGED_SLEEP "/sys/kernel/mm/transparent_hugepage/khugepaged/scan_sleep_millisecs"
int swapthp_check(const char *dev, long mib, long limit)
{
	char buf[64];
	long out0, zout0, out1, zout1, split0, oom;
	int bad;

	mkdir("/dev", 0755);
	mount("devtmpfs", "/dev", "devtmpfs", 0, NULL);	// EBUSY when mounted
	mount("sysfs", "/sys", "sysfs", 0, NULL);
	if (mkswap(dev) || swapon(dev, 0) != 0) {
		printf("podos-boot: swapthp: swapon %s: %s\n", dev, strerror(errno));
		return 1;
	}
	mkdir("/sys/fs/cgroup/swapthp", 0755);
	snprintf(buf, sizeof(buf), "%ldM", limit);
	if (write_file("/sys/fs/cgroup/cgroup.subtree_control", "+memory") || write_file("/sys/fs/cgroup/swapthp/memory.max", buf))
		return swapoff(dev), 1;
	out0 = stat_of("/proc/vmstat", "pswpout");
	zout0 = stat_of("/proc/vmstat", "zswpout");
	split0 = stat_of("/proc/vmstat", "thp_split_page");
	swap_mib = mib;
	// khugepaged looks for work all the time: it holds a lock that reclaim needs (T-215, patch 0165)
	(void)(access(KHUGEPAGED_SLEEP, W_OK) || write_file(KHUGEPAGED_SLEEP, "1"));
	bad = in_child("swapthp", swapthp, NULL, 180);
	out1 = stat_of("/proc/vmstat", "pswpout") - out0;
	zout1 = stat_of("/proc/vmstat", "zswpout") - zout0;
	oom = stat_of("/sys/fs/cgroup/swapthp/memory.events", "oom_kill");
	printf("podos-boot: swapthp: %ld MiB of THP memory under memory.max %ld MiB: pswpout %ld, zswpout %ld, zswpwb %ld, thp_fault_alloc %ld, thp_split_page %ld, peak %ld MiB, oom_kill %ld; %s\n",
	       mib, limit, out1, zout1, stat_of("/sys/fs/cgroup/swapthp/memory.stat", "zswpwb"),
	       stat_of("/sys/fs/cgroup/swapthp/memory.stat", "thp_fault_alloc"),
	       stat_of("/proc/vmstat", "thp_split_page") - split0, read_long("/sys/fs/cgroup/swapthp/memory.peak") >> 20,
	       oom, bad ? "fault" : "each word read back");
	// An OOM kill with free swap: zswap kept the pages that do not
	// compress (T-081, patch 0044).
	if (oom > 0) {
		printf("podos-boot: swapthp: an OOM kill in the cgroup with free swap\n");
		bad = 1;
	} else if (!bad && out1 <= 0 && zout1 <= 0) {
		printf("podos-boot: swapthp: the kernel did not swap out\n");
		bad = 1;
	}
	if (swapoff(dev) != 0) {
		printf("podos-boot: swapthp: swapoff %s: %s\n", dev, strerror(errno));
		bad = 1;
	}
	rmdir("/sys/fs/cgroup/swapthp");
	return bad;
}

// forkburst: N children live at once; each writes 64 pages and waits for
// the end of the pipe.
static int forkburst_n;

static int forkburst(void *arg)
{
	int fds[2], made = 0;

	(void)arg;
	if (pipe(fds) != 0)
		return 2;
	for (int i = 0; i < forkburst_n; i++) {
		pid_t p = fork();

		if (p == 0) {
			char c, *m = mmap(NULL, 64 * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

			close(fds[1]);
			if (m == MAP_FAILED)
				_exit(3);
			for (int k = 0; k < 64; k++)
				m[k * PG] = 1 + k;
			_exit(read(fds[0], &c, 1) != 0);
		}
		made += p > 0;
	}
	close(fds[0]);
	usleep(200000);
	close(fds[1]);
	int bad = made != forkburst_n, st;

	while (wait(&st) > 0)
		bad |= !WIFEXITED(st) || WEXITSTATUS(st) != 0;
	return bad;
}

// The processes with memory (a statm size that is not 0): kernel threads
// have none.
static int live_mms(void)
{
	char path[300];
	struct dirent *e;
	DIR *d = opendir("/proc");
	int n = 0;

	while (d && (e = readdir(d))) {
		if (e->d_name[0] < '1' || e->d_name[0] > '9')
			continue;
		snprintf(path, sizeof(path), "/proc/%s/statm", e->d_name);
		n += read_long(path) > 0;
	}
	if (d)
		closedir(d);
	return n;
}

// 1200 pages with a gap after each: as many mappings of the stub on the host.
static int wide(void *arg)
{
	char *m = mmap(NULL, 2400 * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

	if (m == MAP_FAILED || madvise(m, 2400 * PG, MADV_NOHUGEPAGE) != 0)
		return 1;
	for (long i = 0; i < 2400; i += 2)
		m[i * PG] = 1;
	return arg != NULL;
}

int forkburst_check(int n, int ms)
{
	unsigned long all, one;
	int bad;

	forkburst_n = n;
	bad = in_child("forkburst", forkburst, NULL, 120);
	// khugepaged keeps the MM that it scans, and an idle CPU the MM that it ran
	// last, each with its stub: stop the first, and visit each CPU. The burst
	// filled the stub pool: the next process takes a stub of it and gives it
	// back with its mappings (patch 0111).
	write_file(THP, "never");
	syscall(SYS_sched_getaffinity, 0, sizeof(all), &all);
	for (int c = sysconf(_SC_NPROCESSORS_ONLN) - 1; c >= 0; c--) {
		one = 1UL << c;
		syscall(SYS_sched_setaffinity, 0, sizeof(one), &one);
	}
	bad |= in_child("forkburst: 1200 mappings", wide, NULL, 60);
	syscall(SYS_sched_setaffinity, 0, sizeof(all), &all);
	printf("podos-boot: forkburst: %d children lived at once and ended (%s); live %d ncpus %ld; sample %d ms\n", n,
	       bad ? "fault" : "each exit 0", live_mms(), sysconf(_SC_NPROCESSORS_ONLN), ms);
	fflush(stdout);
	usleep(ms * 1000);
	write_file(THP, "always");
	return bad;
}
