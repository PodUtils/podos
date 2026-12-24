// SPDX-License-Identifier: 0BSD
// Folios of 16 to 64 KiB of private memory (T-070, patch linux-7.4/0121), a part
// of the check "thpsplit" (cover.c).
//
// A mapping of 1 MiB is too small for a huge page. When the size of 64 KiB is on
// ("inherit" or "always"), its fill must take such folios. Then parts of each
// folio get a fork with writes on both sides, mprotect(), MADV_DONTNEED, munmap()
// and mremap(), and each word is compared. umlchecks.sh checks that the size is on.
#define _GNU_SOURCE
#include <signal.h>
#include <setjmp.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>
#include "kcheck.h"

#define PG 4096L
#define N 256L		// pages: 1 MiB
#define F 16L		// pages of a folio
#define DIR "/sys/kernel/mm/transparent_hugepage/hugepages-64kB/"

static sigjmp_buf env;

static void on_segv(int sig)
{
	(void)sig;
	siglongjmp(env, 1);
}

static long number(const char *path)
{
	long v = -1;
	FILE *f = fopen(path, "r");

	if (f && fscanf(f, "%ld", &v) != 1)
		v = -1;
	if (f)
		fclose(f);
	return v;
}

// Linux turns all sizes off in a guest with less than 512 MiB.
static int is_on(void)
{
	return file_has(DIR "enabled", "[always]") ||
	       (file_has(DIR "enabled", "[inherit]") && file_has("/sys/kernel/mm/transparent_hugepage/enabled", "[always]"));
}

static uint64_t word(long tag, long page, long w)
{
	return (uint64_t)tag << 48 | (uint64_t)(page + 1) << 16 | (uint64_t)w;
}

static void put(char *a, long page, long tag)
{
	for (long w = 0; w < PG / 8; w++)
		((uint64_t *)(a + page * PG))[w] = word(tag, page, w);
}

// 1 when page holds other words than those of tag (0: a zero page).
static long wrong(char *a, long page, long tag, long at)
{
	for (long w = 0; w < PG / 8; w++)
		if (((volatile uint64_t *)(a + at * PG))[w] != (tag ? word(tag, page, w) : 0))
			return 1;
	return 0;
}

static int faults(char *p, int write)
{
	if (sigsetjmp(env, 1))
		return 1;
	if (write)
		*(volatile char *)p = 1;
	else
		(void)*(volatile char *)p;
	return 0;
}

int folio_check(void *unused)
{
	struct sigaction sa = {.sa_handler = on_segv};
	long before = number(DIR "stats/anon_fault_alloc"), after, bad = 0, i, k;
	char *a = mmap(NULL, N * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0), *m;
	int st = 1, on = is_on();
	pid_t p;

	(void)unused;
	if (a == MAP_FAILED)
		return 1;
	for (i = 0; i < N; i++)
		put(a, i, 1);
	after = number(DIR "stats/anon_fault_alloc");
	if (on && after - before < 8) {
		printf("podos-boot: folios: the fill of 1 MiB took %ld folios of 64 KiB\n", after - before);
		bad++;
	}
	// A fork: each side writes another part of each folio.
	fflush(stdout);
	p = fork();
	if (p == 0) {
		for (i = 0; i < N; i++)
			if (i % F < 5)
				put(a, i, 2);
		for (i = 0; i < N; i++)
			bad += wrong(a, i, i % F < 5 ? 2 : 1, i);
		_exit(bad != 0);
	}
	for (i = 0; i < N; i++)
		if (i % F >= 3 && i % F < 9)
			put(a, i, 3);
	if (p < 0 || waitpid(p, &st, 0) != p || st != 0) {
		printf("podos-boot: folios: the child ended with %#x\n", st);
		bad++;
	}
	for (i = 0; i < N; i++)
		bad += wrong(a, i, i % F >= 3 && i % F < 9 ? 3 : 1, i);
	// Parts of each folio: page 1 read-only, 4 and 5 given back, 11 unmapped.
	sigaction(SIGSEGV, &sa, NULL);
	for (k = 0; k < N; k += F)
		if (mprotect(a + (k + 1) * PG, PG, PROT_READ) || madvise(a + (k + 4) * PG, 2 * PG, MADV_DONTNEED) ||
		    munmap(a + (k + 11) * PG, PG))
			return 1;
	for (k = 0; k < N; k += F) {
		bad += !faults(a + (k + 1) * PG, 1) + !faults(a + (k + 11) * PG, 0) + faults(a + k * PG, 0);
		for (i = 0; i < F; i++)
			if (i != 11)
				bad += wrong(a, k + i, i == 4 || i == 5 ? 0 : i >= 3 && i < 9 ? 3 : 1, k + i);
	}
	// Pages 12 to 15 of each folio move away.
	for (k = 0; k < N; k += F) {
		m = mremap(a + (k + 12) * PG, 4 * PG, 4 * PG, MREMAP_MAYMOVE | MREMAP_FIXED,
			   mmap(NULL, 4 * PG, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0));
		if (m == MAP_FAILED)
			return 1;
		for (i = 12; i < F; i++)
			bad += wrong(m, k + i, 1, i - 12);
		bad += !faults(a + (k + 12) * PG, 0);
		put(m, 0, 4);
		bad += wrong(m, 0, 4, 0) + wrong(a, k + 10, 1, k + 10);
		munmap(m, 4 * PG);
	}
	munmap(a, N * PG);
	printf("podos-boot: folios: 64 KiB %s, %ld in 1 MiB; fork, mprotect, MADV_DONTNEED, munmap, mremap of parts: %ld wrong\n",
	       on ? "on" : "off", after - before, bad);
	return bad != 0;
}
