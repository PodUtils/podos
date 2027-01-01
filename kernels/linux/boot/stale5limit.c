// SPDX-License-Identifier: 0BSD
// The parts "race", "protect" and "hardlimit" of the check "stale5" (stale5.c says what they are for)
#define _GNU_SOURCE
#include <fcntl.h>
#include <linux/futex.h>
#include <pthread.h>
#include <setjmp.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <unistd.h>
#include "stale5.h"

// How many areas of private memory the guest allows one program: its default leaves room at the host
int s5_cap(const char *n)
{
	return s5_write_str("/sys/module/um/parameters/map_cap", n);
}

// A program that gives back every other page of its memory, as the allocator of a large rustc does: 70,000 areas. munmap() says ENOMEM
// at some point, and the program goes on. What it has keeps its contents, and a large scattered file can still be read.
int s5_areas_child(const char *dir)
{
	const long n = 70000;
	long refused = 0, bad = 0, later = 0, first = 0;
	int file = s5_make_pattern_file(dir, 1), many;
	char *p, *m;

	if (file < 0 || s5_write_str("/proc/sys/vm/max_map_count", "1048576"))
		return 2;
	p = mmap(NULL, 2 * n * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	if (p == MAP_FAILED)
		return 2;
	for (long i = 0; i < 2 * n; i++)
		*(volatile uint64_t *)(p + i * PG) = OLD_TAG | (uint64_t)i;
	for (long i = 0; i < n; i++) {
		char *at = p + (2 * i + 1) * PG;

		if (munmap(at, PG)) {
			first = refused++ ? first : i;
			bad += *(volatile uint64_t *)at != (OLD_TAG | (uint64_t)(2 * i + 1));
		} else if (i % 16 == 0) {
			char *f = mmap(at, PG, PROT_READ, MAP_PRIVATE | MAP_FIXED_NOREPLACE, file, 0);

			bad += f != at || *(volatile uint64_t *)f != NEW_TAG;
		}
	}
	for (long i = 0; i < n; i++)
		bad += *(volatile uint64_t *)(p + 2 * i * PG) != (OLD_TAG | (uint64_t)(2 * i));
	if (s5_make_scattered(dir, 60000, &many, &m))
		return 2;
	// half of it goes as a whole: after that there is room again
	munmap(p, n * PG);
	usleep(200000);
	for (long i = 2 * n - 200; i < 2 * n; i += 2)
		later += munmap(p + (i + 1) * PG, PG) != 0;
	printf("podos-boot: stale5[areas]: %ld of %ld refused, the first at %ld; %ld pages wrong; %ld refused when there was room\n",
	       refused, n, first, bad, later);
	return bad || later || !refused;
}

// Fill the limit of the host with private areas of one page. The limit of the guest must not come first.
static char *fill_limit(void)
{
	const long many = 70000;
	char *m;

	if (s5_write_str("/proc/sys/vm/max_map_count", "200000") || s5_cap("1000000"))
		return NULL;
	m = mmap(NULL, many * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
	if (m == MAP_FAILED)
		return NULL;
	for (long i = 0; i < many / 2; i++)
		if (mprotect(m + 2 * i * PG, PG, PROT_READ))
			break;
	return m;
}

static sigjmp_buf denied;

static void on_segv(int sig)
{
	(void)sig;
	siglongjmp(denied, 1);
}

static int may_write(volatile char *at)
{
	if (sigsetjmp(denied, 1))
		return 0;
	*at = 1;
	return 1;
}

// What mprotect() says is what the memory does
int s5_protect_child(const char *dir)
{
	long wrong = 0, refused = 0, done = 0;
	char *p = mmap(NULL, 600 * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

	(void)dir;
	if (p == MAP_FAILED)
		return 2;
	memset(p, 1, 600 * PG);
	if (!fill_limit())
		return 2;
	signal(SIGSEGV, on_segv);
	for (long i = 1; i < 199; i++) {
		char *at = p + 3 * i * PG;
		int r = mprotect(at, PG, PROT_READ);

		refused += r != 0;
		done += r == 0;
		wrong += may_write(at) != (r != 0);
	}
	printf("podos-boot: stale5[protect]: %ld done, %ld refused, %ld wrong\n", done, refused, wrong);
	return wrong || !refused;	// none refused: this was not the limit
}

struct race {
	char *area;		// RACE_PG pages, each one alone
	atomic_int stop;
	long bad, rounds;
};
#define RACE_PG 64

// A futex that is shared makes its page one of the guest. MADV_DONTNEED empties it, and the next touch is private memory of the host.
static void *race_thread(void *arg)
{
	struct race *r = arg;
	uint64_t n = 1;

	for (; !atomic_load(&r->stop); n++) {
		for (long i = 0; i < RACE_PG; i++)
			syscall(SYS_futex, r->area + i * PG, FUTEX_WAKE, 1, NULL, NULL, 0);
		madvise(r->area, RACE_PG * PG, MADV_DONTNEED);
		for (long i = 0; i < RACE_PG; i++)
			*(volatile uint64_t *)(r->area + i * PG + 64) = n << 16 | (uint64_t)i;
		for (int k = 0; k < 8; k++)
			for (long i = 0; i < RACE_PG; i++)
				r->bad += *(volatile uint64_t *)(r->area + i * PG + 64) != (n << 16 | (uint64_t)i);
		r->rounds++;
	}
	return NULL;
}

int s5_race_child(const char *dir)
{
	long pages = 64000, pieces = 0, bad = 0;
	struct race r = { 0 };
	char *m = NULL, *p;
	long long end;
	int many = -1;
	pthread_t t;

	if (s5_write_str("/proc/sys/vm/max_map_count", "200000") || s5_make_scattered(dir, pages, &many, &m))
		return 2;
	r.area = mmap(NULL, RACE_PG * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	p = mmap(NULL, 40000 * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
	if (r.area == MAP_FAILED || p == MAP_FAILED || pthread_create(&t, NULL, race_thread, &r))
		return 2;
	for (end = s5_now_ms() + 15000; s5_now_ms() < end; ) {
		// up to the limit with the pages of the file, over it with holes
		for (long i = 0; i < pages; i++)
			bad += *(volatile uint64_t *)(m + i * PG) != (uint64_t)i;
		for (long i = 0; i < 4000 && pieces < 19999; i++, pieces++)
			bad += munmap(p + (2 * pieces + 1) * PG, PG) != 0;
		if (pieces >= 19999) {
			p = mmap(p, 40000 * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE | MAP_FIXED, -1, 0);
			pieces = 0;
		}
	}
	atomic_store(&r.stop, 1);
	pthread_join(t, NULL);
	printf("podos-boot: stale5[race]: %ld rounds, %ld pages lost, %ld other faults\n", r.rounds, r.bad, bad);
	return r.bad || bad || !r.rounds;
}

#define WRITTEN MNT_DIR "/written"
#define WRITTEN_LEN (16L << 20)
static atomic_int written;

// One thread is in the middle of a write() while the memory of the program goes
static void *write_thread(void *buf)
{
	int fd = open(WRITTEN, O_RDWR | O_CREAT | O_TRUNC, 0600);

	while (pwrite(fd, buf, WRITTEN_LEN, 0) == WRITTEN_LEN)
		atomic_fetch_add(&written, 1);
	return NULL;
}

// Does the file hold what that thread had in its memory, all of it and nothing else?
int s5_written_check(void)
{
	int fd = open(WRITTEN, O_RDONLY);
	long len = 0, bad = 0, n;
	uint64_t buf[PG / 8];

	while (fd >= 0 && (n = read(fd, buf, PG)) == PG) {
		len += n;
		for (int i = 0; i < PG / 8; i++)
			if (buf[i] != 0xa5a5a5a5a5a5a5a5ULL) {
				bad++;
				break;
			}
	}
	if (fd >= 0)
		close(fd);
	printf("podos-boot: stale5[written]: %ld of %ld bytes, %ld pages with something else\n", len, WRITTEN_LEN, bad);
	return bad || len != WRITTEN_LEN;
}

// Private areas alone: nothing can make room. Old private memory must not show. The kernel ends the program here: then the caller sees a
// signal. When munmap() worked or said no, the memory is looked at.
int s5_hardlimit_child(const char *dir)
{
	int file = s5_make_pattern_file(dir, PIECE);
	long bad = 0;
	char *p, *f, *b;
	pthread_t t;

	p = mmap(NULL, (PIECE + 2) * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	if (file < 0 || p == MAP_FAILED)
		return 2;
	for (long i = 0; i < PIECE + 2; i++)
		*(volatile uint64_t *)(p + i * PG) = OLD_TAG | (uint64_t)(uintptr_t)(p + i * PG);
	b = mmap(NULL, WRITTEN_LEN, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	if (b == MAP_FAILED)
		return 2;
	memset(b, 0xa5, WRITTEN_LEN);
	if (pthread_create(&t, NULL, write_thread, b) || !fill_limit())
		return 2;
	for (int i = 0; atomic_load(&written) < 3; i++) {
		if (i == 60000)
			return 2;	// no write came to its end in a minute
		usleep(1000);
	}
	if (munmap(p + PG, PIECE * PG)) {
		for (long i = 1; i <= PIECE; i++)
			bad += *(volatile uint64_t *)(p + i * PG) != (OLD_TAG | (uint64_t)(uintptr_t)(p + i * PG));
		return bad != 0;
	}
	f = mmap(p + PG, PIECE * PG, PROT_READ, MAP_PRIVATE | MAP_FIXED_NOREPLACE, file, 0);
	if (f != p + PG)
		return 2;
	return s5_verify_slot(f, 1, 0, PIECE) != 0;
}
