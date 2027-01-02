// SPDX-License-Identifier: 0BSD
// "smaps" (T-333): /proc/PID/smaps and smaps_rollup say as much as /proc/PID/status, for
// this program and for another one. A program has 50 MB of its own and shares them with a
// child, and it has a file mapped with MAP_PRIVATE, half of it written. It also checks
// that read-only host zero pages are excluded and that a 16 GiB sparse mapping scans in
// under 100 ms with exact resident count.
#define _GNU_SOURCE
#include <errno.h>
#include <linux/futex.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

int smaps_check(void);

#define ANON_LEN (50UL << 20)
#define FILE_LEN (8UL << 20)
#define ZERO_LEN (8UL << 20)
#define SPARSE_LEN (16ULL << 30)

enum field { RSS, ANON, PSS, DIRTY, FIELDS };

struct sample {
	long total[FIELDS];
	long file[FIELDS];
	long large[FIELDS];
};

static int near(long value, long expected)
{
	long diff = value - expected;

	return (diff < 0 ? -diff : diff) * 20 <= expected;
}

static int sample(pid_t pid, const char *name, unsigned long file_addr,
		  unsigned long large_addr, struct sample *s)
{
	static const char *const keys[] = {
		"Rss:", "Anonymous:", "Pss:", "Private_Dirty:"
	};
	char path[80], line[512], key[40];
	int file = 0, large = 0, status = !strcmp(name, "status");
	unsigned long lo, hi;
	unsigned int seen = 0;
	long kb;
	FILE *fp;

	snprintf(path, sizeof(path), "/proc/%d/%s", pid, name);
	fp = fopen(path, "r");
	if (!fp)
		return -1;
	while (fgets(line, sizeof(line), fp)) {
		if (!status && sscanf(line, "%lx-%lx", &lo, &hi) == 2) {
			file = lo <= file_addr && file_addr < hi;
			large = lo <= large_addr && large_addr < hi;
			continue;
		}
		if (sscanf(line, "%39s %ld", key, &kb) != 2)
			continue;
		for (int i = 0; i < FIELDS; i++) {
			const char *want = keys[i];

			if (status) {
				if (i > ANON)
					break;
				want = i == RSS ? "VmRSS:" : "RssAnon:";
			}
			if (strcmp(key, want))
				continue;
			seen |= 1U << i;
			s->total[i] += kb;
			if (file)
				s->file[i] += kb;
			if (large)
				s->large[i] += kb;
		}
	}
	if (ferror(fp))
		seen = 0;
	fclose(fp);
	return seen == (status ? 3U : (1U << FIELDS) - 1) ? 0 : -1;
}

static int sample_vma(unsigned long addr, long *rss_kb, long *anon_kb)
{
	char line[512], key[40];
	unsigned long lo, hi;
	int hit = 0, got = 0;
	long kb;
	FILE *fp = fopen("/proc/self/smaps", "r");

	if (!fp)
		return -1;
	*rss_kb = *anon_kb = 0;
	while (fgets(line, sizeof(line), fp)) {
		if (sscanf(line, "%lx-%lx", &lo, &hi) == 2) {
			hit = lo <= addr && addr < hi;
			continue;
		}
		if (!hit || sscanf(line, "%39s %ld", key, &kb) != 2)
			continue;
		if (!strcmp(key, "Rss:")) {
			*rss_kb = kb;
			got |= 1;
		} else if (!strcmp(key, "Anonymous:")) {
			*anon_kb = kb;
			got |= 2;
		}
	}
	fclose(fp);
	return got == 3 ? 0 : -1;
}

static long mono_ms(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec * 1000L + ts.tv_nsec / 1000000L;
}

static int check_zero_and_sparse(long page)
{
	volatile unsigned char *zero, *sparse;
	unsigned char sum = 0;
	long rss, anon, t0, ms;

	zero = mmap(NULL, ZERO_LEN, PROT_READ | PROT_WRITE,
		    MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	if (zero == MAP_FAILED)
		return 20;
	/* Reading untouched anonymous pages faults in the host zero page. */
	for (size_t i = 0; i < ZERO_LEN; i += page)
		sum += zero[i];
	if (sum != 0 || sample_vma((unsigned long)zero, &rss, &anon)) {
		munmap((void *)zero, ZERO_LEN);
		return 21;
	}
	munmap((void *)zero, ZERO_LEN);
	if (rss != 0 || anon != 0) {
		printf("podos-boot: smaps: zero pages counted: rss %ld anon %ld kB\n", rss, anon);
		return 22;
	}

	sparse = mmap(NULL, SPARSE_LEN, PROT_READ | PROT_WRITE,
		      MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
	if (sparse == MAP_FAILED)
		return 23;
	sparse[0] = 1;
	sparse[4ULL << 30] = 2;
	sparse[8ULL << 30] = 3;
	sparse[SPARSE_LEN - page] = 4;
	t0 = mono_ms();
	if (sample_vma((unsigned long)sparse, &rss, &anon)) {
		munmap((void *)sparse, SPARSE_LEN);
		return 24;
	}
	ms = mono_ms() - t0;
	munmap((void *)sparse, SPARSE_LEN);
	printf("podos-boot: smaps: 16 GiB sparse: rss %ld anon %ld kB in %ld ms; 8 MiB zero: 0 kB\n",
	       rss, anon, ms);
	fflush(stdout);
	if (rss != (4 * page >> 10) || anon != (4 * page >> 10) || ms >= 100)
		return 25;
	return 0;
}

static int inspect(pid_t pid, unsigned long file, unsigned long large, int writer)
{
	struct sample status = {}, maps = {}, roll = {};

	if (sample(pid, "status", file, large, &status) ||
	    sample(pid, "smaps", file, large, &maps) ||
	    sample(pid, "smaps_rollup", file, large, &roll))
		return 1;
	printf("podos-boot: smaps: Rss and Anonymous in kB: status %ld %ld, smaps %ld %ld, smaps_rollup %ld %ld; the 50 MB: %ld %ld, Pss %ld; the file: %ld %ld\n",
	       status.total[RSS], status.total[ANON], maps.total[RSS], maps.total[ANON], roll.total[RSS], roll.total[ANON], maps.large[RSS], maps.large[ANON],
	       maps.large[PSS], maps.file[RSS], maps.file[ANON]);
	fflush(stdout);
	// status does not count the pages of a file that nobody has written: the host has mapped them. smaps does.
	status.total[RSS] += maps.file[RSS] - maps.file[ANON];
	for (int i = 0; i <= ANON; i++)
		if (!near(maps.total[i], status.total[i]) ||
		    !near(roll.total[i], status.total[i]))
			return 2;
	for (int i = 0; i < FIELDS; i++)
		if (!near(maps.total[i], roll.total[i]))
			return 3;
	if (!near(maps.large[RSS], ANON_LEN >> 10) ||
	    !near(maps.large[PSS], ANON_LEN >> 11) ||
	    !near(maps.large[ANON], ANON_LEN >> 10))
		return 4;
	// A fork copies no page that is only read from a file: the child has none of them yet.
	if (writer && (!near(maps.file[RSS], FILE_LEN >> 10) || !near(maps.file[ANON], FILE_LEN >> 11)))
		return 5;
	if (writer && !near(maps.file[DIRTY], FILE_LEN >> 11))
		return 6;
	return 0;
}

static int reap(pid_t pid)
{
	int status;
	pid_t got;

	do {
		got = waitpid(pid, &status, 0);
	} while (got < 0 && errno == EINTR);
	return got == pid && WIFEXITED(status) ? WEXITSTATUS(status) : 99;
}

static int exercise(void)
{
	volatile unsigned char *file, *anon;
	int fd, hold[2], ret;
	long page = sysconf(_SC_PAGESIZE);
	char byte;
	pid_t child;

	if (page <= 0 || pipe(hold))
		return 10;
	ret = check_zero_and_sparse(page);
	if (ret)
		return ret;
	anon = mmap(NULL, ANON_LEN, PROT_READ | PROT_WRITE,
		    MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	fd = memfd_create("smaps-check", 0);
	if (anon == MAP_FAILED || fd < 0 || ftruncate(fd, FILE_LEN))
		return 11;
	file = mmap(NULL, FILE_LEN, PROT_READ | PROT_WRITE, MAP_PRIVATE, fd, 0);
	close(fd);
	if (file == MAP_FAILED)
		return 12;

	for (size_t i = 0; i < ANON_LEN; i += page)
		anon[i] = 1;
	/* Guest pages inside the large mapping must count once. */
	for (size_t i = 0; i < ANON_LEN; i += 16 * page)
		if (syscall(SYS_futex, anon + i, FUTEX_WAKE, 1, NULL, NULL, 0) < 0)
			return 13;
	for (size_t i = 0; i < FILE_LEN; i += page)
		(void)file[i];
	child = fork();
	if (child < 0)
		return 14;
	if (!child) {
		close(hold[1]);
		while (read(hold[0], &byte, 1) < 0 && errno == EINTR)
			;
		_exit(0);
	}
	close(hold[0]);
	for (size_t i = 0; i < FILE_LEN / 2; i += page)
		file[i] = 1;
	ret = inspect(getpid(), (unsigned long)file, (unsigned long)anon, 1);
	if (!ret)
		ret = inspect(child, (unsigned long)file, (unsigned long)anon, 0);
	close(hold[1]);
	if (reap(child))
		return 15;
	return ret;
}

int smaps_check(void)
{
	pid_t pid = fork();
	int ret;

	if (!pid)
		_exit(exercise());
	ret = pid < 0 ? 16 : reap(pid);
	printf("podos-boot: smaps: %s\n", ret ? "fail" : "smaps and smaps_rollup agree with status to 5 %, for a program and for its child");
	return !!ret;
}
