// SPDX-License-Identifier: 0BSD
// "stale5" (GitHub #84, T-341; race, hardlimit and protect: stale5limit.c): at vm.max_map_count the host refuses an munmap() in the middle of a mapping. The old private memory must
// not show through a file that is mapped there next. The checks, on an ext4 file system on DEV:
//   plain      the example of the issue: scattered pages of a file, 3000 pieces given back, a file mapped at each, compared with pread().
//   fuzz       1500 steps in random order at the limit: munmap(), mmap(MAP_FIXED), mprotect(), mremap().
//   cgroup     as plain, in a cgroup with memory.high=1T: private memory is guest pages there.
//   areas      a program with 70,000 areas of private memory gets ENOMEM from munmap(), keeps its data, and lives.
//   race       pages that the kernel has taken over go and come back as private memory, while another thread makes the kernel drop
//              mappings to get room.
//   hardlimit  (um.map_cap= switches the limit of the guest off) private areas alone fill that of the host, so nothing can make room: munmap() works, or the program ends. No old memory, and
//              what another thread writes to a file at that moment has no zeros in it (written).
//   protect    the same with mprotect(): it works, or it says so, and nothing is half done.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include "stale5.h"

int stale5_check(const char *dev);
int stale5_cg_exec(const char *dir);

#define STEP (PIECE + 1)
#define CG_DIR "/sys/fs/cgroup"

long long s5_now_ms(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return ts.tv_sec * 1000LL + ts.tv_nsec / 1000000LL;
}

static long read_num(const char *path)
{
	char b[32];
	int fd = open(path, O_RDONLY), n = fd < 0 ? -1 : (int)read(fd, b, sizeof(b) - 1);

	if (fd >= 0)
		close(fd);
	if (n <= 0)
		return -1;
	b[n] = 0;
	return strtol(b, NULL, 10);
}

int s5_write_str(const char *path, const char *s)
{
	int fd = open(path, O_WRONLY);
	ssize_t n;

	if (fd < 0)
		return -1;
	n = write(fd, s, strlen(s));
	close(fd);
	return n < 0 ? -1 : 0;
}

static uint64_t xorshift(uint64_t *s)
{
	uint64_t x = *s;

	x ^= x << 13;
	x ^= x >> 7;
	x ^= x << 17;
	*s = x;
	return x;
}

static int make_temp(const char *dir, const char *name)
{
	char p[256];
	int fd;

	snprintf(p, sizeof(p), "%s/%s.XXXXXX", dir, name);
	fd = mkstemp(p);
	if (fd < 0)
		printf("podos-boot: stale5: mkstemp %s: %s\n", p, strerror(errno));
	else
		unlink(p);
	return fd;
}

int s5_make_scattered(const char *dir, long pages, int *fd_out, char **map_out)
{
	uint64_t buf[PG / 8], seed = 88172645463325252ULL, sum = 0;
	long *order = malloc(pages * sizeof(*order));
	int fd = make_temp(dir, "many");
	char *m;

	if (!order || fd < 0 || ftruncate(fd, pages * PG))
		goto err;
	for (long i = 0; i < pages; i++)
		order[i] = i;
	for (long i = pages - 1; i > 0; i--) {
		long k = xorshift(&seed) % (uint64_t)(i + 1), t = order[i];

		order[i] = order[k];
		order[k] = t;
	}
	memset(buf, 0, sizeof(buf));
	for (long i = 0; i < pages; i++) {
		buf[0] = (uint64_t)order[i];
		if (pwrite(fd, buf, PG, order[i] * PG) != PG)
			goto err;
	}
	free(order);
	order = NULL;
	m = mmap(NULL, pages * PG, PROT_READ, MAP_PRIVATE, fd, 0);
	if (m == MAP_FAILED)
		goto err;
	for (long i = 0; i < pages; i++)
		sum += *(volatile uint64_t *)(m + i * PG) == (uint64_t)i;
	if (sum != (uint64_t)pages) {
		printf("podos-boot: stale5: scattered read %llu != %ld\n", (unsigned long long)sum, pages);
		munmap(m, pages * PG);
		goto err;
	}
	*fd_out = fd;
	*map_out = m;
	return 0;
err:
	free(order);
	if (fd >= 0)
		close(fd);
	return -1;
}

int s5_make_pattern_file(const char *dir, long pages)
{
	uint64_t buf[PG / 8];
	int fd = make_temp(dir, "file");

	if (fd < 0)
		return -1;
	for (long i = 0; i < pages; i++) {
		for (long k = 0; k < PG / 8; k++)
			buf[k] = NEW_TAG | (uint64_t)i;
		if (pwrite(fd, buf, PG, i * PG) != PG) {
			close(fd);
			return -1;
		}
	}
	return fd;
}

static int run_plain(const char *dir, const char *tag)
{
	long limit = read_num("/proc/sys/vm/max_map_count");
	long pages = (limit < 65530 ? limit + 4000 : 65530) - 1000, pieces = 3000;
	long refused = 0, bad = 0, old = 0, zero = 0, wrong = 0, taken = 0;
	uint64_t buf[PG / 8];
	char *p, *m = NULL;
	int many = -1, file;
	long long t0 = s5_now_ms();

	if (pages < 4096)
		pages = 4096;
	file = s5_make_pattern_file(dir, PIECE);
	p = mmap(NULL, (pieces * STEP + 1) * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	if (file < 0 || p == MAP_FAILED)
		return 2;
	for (long i = 0; i < pieces * STEP + 1; i++)
		*(volatile uint64_t *)(p + i * PG) = OLD_TAG | (uint64_t)(uintptr_t)(p + i * PG);
	if (s5_make_scattered(dir, pages, &many, &m))
		return 2;
	for (long i = 0; i < pieces; i++) {
		char *at = p + (i * STEP + 1) * PG;

		if (munmap(at, PIECE * PG)) {
			refused++;
			*(volatile uint64_t *)at = 0;
		}
	}
	for (long i = 0; i < pieces; i++) {
		char *at = p + (i * STEP + 1) * PG, *f;

		if (*(volatile uint64_t *)(at - PG) != (OLD_TAG | (uint64_t)(uintptr_t)(at - PG)))
			wrong++;
		f = mmap(at, PIECE * PG, PROT_READ, MAP_PRIVATE | MAP_FIXED_NOREPLACE, file, 0);
		if (f != at) {
			if (f != MAP_FAILED)
				munmap(f, PIECE * PG);
			taken++;
			continue;
		}
		for (long k = PIECE - 1; k >= 0; k--) {
			uint64_t is = *(volatile uint64_t *)(f + k * PG);

			if (pread(file, buf, PG, k * PG) != PG)
				return 2;
			if (is == buf[0])
				continue;
			bad++;
			old += is == (OLD_TAG | (uint64_t)(uintptr_t)(f + k * PG));
			zero += is == 0;
		}
	}
	printf("podos-boot: stale5[%s]: limit %ld, %ld pages, %ld pieces, refused %ld, taken %ld, lost %ld, bad %ld/%ld (old %ld zero %ld), %lld ms\n",
	       tag, limit, pages, pieces, refused, taken, wrong, bad, (pieces - taken) * PIECE, old, zero, s5_now_ms() - t0);
	munmap(m, pages * PG);
	close(many);
	close(file);
	return bad || wrong || refused || taken;
}

long s5_verify_slot(const char *at, int st, uint64_t g, int pages)
{
	long bad = 0;

	for (int k = pages - 1; k >= 0; k--) {
		uint64_t got = *(volatile uint64_t *)(at + k * PG);
		uint64_t want = st == 1 ? (NEW_TAG | (uint64_t)k) : (OLD_TAG | (g << 16) | (uint64_t)k);

		bad += got != want;
	}
	return bad;
}

// Randomized split-unmap, MAP_FIXED file/anon replace, mprotect, and mremap fuzzer at vm.max_map_count.
static int run_fuzz(const char *dir)
{
	enum { SLOTS = 256, SLOT_PG = 16, OPS = 1500 };
	long limit = read_num("/proc/sys/vm/max_map_count");
	long pages = limit < 65530 ? limit + 4000 : 65530, bad = 0, ops_ok = 0;	// alone as many as the host allows
	uint64_t seed = 0x9e3779b97f4a7c15ULL, gen[SLOTS];
	uint8_t state[SLOTS];	// 0: anon RW, 1: file RO, 2: anon RO, 3: unmapped
	char *base, *scratch, *m = NULL;
	int many = -1, file;
	long long t0 = s5_now_ms();

	if (pages < 4096)
		pages = 4096;
	file = s5_make_pattern_file(dir, SLOT_PG);
	base = mmap(NULL, SLOTS * SLOT_PG * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	scratch = mmap(NULL, SLOT_PG * PG, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	if (file < 0 || base == MAP_FAILED || scratch == MAP_FAILED)
		return 2;
	for (int s = 0; s < SLOTS; s++) {
		state[s] = 0;
		gen[s] = (uint64_t)(s + 1);
		for (int k = 0; k < SLOT_PG; k++)
			*(volatile uint64_t *)(base + (s * SLOT_PG + k) * PG) = OLD_TAG | (gen[s] << 16) | (uint64_t)k;
	}
	if (s5_make_scattered(dir, pages, &many, &m))
		return 2;
	for (int op = 0; op < OPS; op++) {
		int s = (int)(xorshift(&seed) % SLOTS), kind = (int)(xorshift(&seed) % 5);
		char *at = base + s * SLOT_PG * PG;

		// back to the limit: what made room last time has dropped the mappings of all these pages
		if (op % 50 == 0)
			for (long j = 0; j < pages; j++)
				bad += *(volatile uint64_t *)(m + j * PG) != (uint64_t)j;
		if (kind == 0) {
			if (munmap(at, SLOT_PG * PG) ||
			    mmap(at, SLOT_PG * PG, PROT_READ, MAP_PRIVATE | MAP_FIXED_NOREPLACE, file, 0) != at) {
				bad++;
				state[s] = 3;
				continue;
			}
			state[s] = 1;
			bad += s5_verify_slot(at, 1, 0, SLOT_PG);
			ops_ok++;
		} else if (kind == 1) {
			if (mmap(at, SLOT_PG * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0) != at) {
				bad++;
				continue;
			}
			for (int k = SLOT_PG - 1; k >= 0; k--)
				bad += *(volatile uint64_t *)(at + k * PG) != 0;
			gen[s] += SLOTS;
			for (int k = 0; k < SLOT_PG; k++)
				*(volatile uint64_t *)(at + k * PG) = OLD_TAG | (gen[s] << 16) | (uint64_t)k;
			state[s] = 0;
			ops_ok++;
		} else if (kind == 2 && (state[s] == 0 || state[s] == 2)) {
			int to_ro = state[s] == 0;

			if (mprotect(at, SLOT_PG * PG, to_ro ? PROT_READ : PROT_READ | PROT_WRITE)) {
				bad++;
				continue;
			}
			state[s] = to_ro ? 2 : 0;
			bad += s5_verify_slot(at, state[s], gen[s], SLOT_PG);
			ops_ok++;
		} else if (kind == 3 && state[s] == 0) {
			if (mremap(at, SLOT_PG * PG, SLOT_PG * PG, MREMAP_MAYMOVE | MREMAP_FIXED, scratch) != scratch) {
				bad++;
				continue;
			}
			bad += s5_verify_slot(scratch, 0, gen[s], SLOT_PG);
			if (mremap(scratch, SLOT_PG * PG, SLOT_PG * PG, MREMAP_MAYMOVE | MREMAP_FIXED, at) != at) {
				bad++;
				state[s] = 3;
				continue;
			}
			scratch = mmap(scratch, SLOT_PG * PG, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0);
			ops_ok++;
		} else if (kind == 4) {
			if (munmap(at, SLOT_PG * PG)) {
				bad++;
				continue;
			}
			state[s] = 3;
			ops_ok++;
		}
	}
	for (int s = 0; s < SLOTS; s++)
		if (state[s] != 3)
			bad += s5_verify_slot(base + s * SLOT_PG * PG, state[s], gen[s], SLOT_PG);
	printf("podos-boot: stale5[fuzz]: %ld ops, %ld bad pages, %lld ms\n", ops_ok, bad, s5_now_ms() - t0);
	munmap(m, pages * PG);
	close(many);
	close(file);
	return bad != 0;
}

int stale5_cg_exec(const char *dir)
{
	int r = run_plain(dir, "cgroup-1T");

	fflush(stdout);
	return r;
}

static int run_child(int (*fn)(const char *), const char *arg, int allow_kill, const char *label)
{
	int st = 0;
	pid_t pid;

	fflush(stdout);
	pid = fork();
	if (pid == 0) {
		int r = fn(arg);
		fflush(stdout);
		_exit(r);
	}
	if (pid < 0 || waitpid(pid, &st, 0) != pid)
		return 1;
	if (WIFEXITED(st) && WEXITSTATUS(st) == 0) {
		if (allow_kill)
			printf("podos-boot: stale5[%s]: pass (exit 0)\n", label);
		return 0;
	}
	if (allow_kill && WIFSIGNALED(st) && WTERMSIG(st) == SIGKILL) {
		printf("podos-boot: stale5[%s]: pass (signal %d)\n", label, WTERMSIG(st));
		return 0;
	}
	printf("podos-boot: stale5[%s]: fail (status %#x)\n", label, st);
	return 1;
}

static int run_plain_child(const char *dir)
{
	return run_plain(dir, "plain");
}

int stale5_check(const char *dev)
{
	long saved_limit = read_num("/proc/sys/vm/max_map_count");
	int st3 = 0, bad = 0;
	pid_t pid;

	mkdir("/dev", 0755);
	mount("devtmpfs", "/dev", "devtmpfs", 0, NULL);
	mkdir(MNT_DIR, 0755);
	if (mount(dev, MNT_DIR, "ext4", 0, NULL)) {
		printf("podos-boot: stale5: mount %s: %s\n", dev, strerror(errno));
		return 1;
	}
	bad |= run_child(run_plain_child, MNT_DIR, 0, "plain");
	bad |= run_child(run_fuzz, MNT_DIR, 0, "fuzz");

	mkdir(CG_DIR, 0755);
	mount("cgroup2", CG_DIR, "cgroup2", 0, NULL);
	s5_write_str(CG_DIR "/cgroup.subtree_control", "+memory");
	mkdir(CG_DIR "/stale5", 0755);
	if (s5_write_str(CG_DIR "/stale5/memory.high", "1099511627776")) {
		printf("podos-boot: stale5[cgroup-1T]: fail: no memory.high\n");
		bad = 1;
	}
	fflush(stdout);
	pid = fork();
	if (pid == 0) {
		char pbuf[32];

		snprintf(pbuf, sizeof(pbuf), "%d", getpid());
		if (s5_write_str(CG_DIR "/stale5/cgroup.procs", pbuf))
			_exit(2);
		execl("/init", "/init", "-stale5-cg", MNT_DIR, NULL);
		_exit(2);
	}
	if (pid < 0 || waitpid(pid, &st3, 0) != pid)
		bad = 1;
	rmdir(CG_DIR "/stale5");
	if (!WIFEXITED(st3) || WEXITSTATUS(st3) != 0)
		bad = 1;

	bad |= run_child(s5_areas_child, MNT_DIR, 0, "areas");
	bad |= run_child(s5_race_child, MNT_DIR, 0, "race");
	bad |= run_child(s5_protect_child, MNT_DIR, 0, "protect");
	bad |= run_child(s5_hardlimit_child, MNT_DIR, 1, "hardlimit");
	bad |= s5_written_check();
	if (saved_limit > 0) {
		char s[32];

		snprintf(s, sizeof(s), "%ld", saved_limit);
		s5_write_str("/proc/sys/vm/max_map_count", s);
	}
	umount(MNT_DIR);
	return bad;
}
