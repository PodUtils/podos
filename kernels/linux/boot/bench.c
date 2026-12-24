// SPDX-License-Identifier: 0BSD
// The measuring checks of the UML boot check (init.c reads them from /checks):
//
//   "bench MS": print the cost of each operation of a short list, one line
//   "podos-bench: NAME VALUE UNIT" each. Each operation runs for about MS ms
//   (at least one batch). An operation must succeed. Slow runners give large numbers.
//   The memory part (first touch, fork of a 64 MiB process, pointer chase)
//   also prints the THP mode of the guest.
//   check.sh keeps the lines in bench.txt, a release asset (TARGET-bench.txt).
//
//   "vdso": the clocks of the vDSO agree with the system call. For each
//   clock, a vDSO reading, a system call and a vDSO reading must come in
//   order; CLOCK_MONOTONIC from the vDSO must never step back (up to
//   1,000,000 reads in 2 s); a sleep of 0.5 s must measure the same through
//   both. It fails on a wrong value.
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include "vdso-elapsed.h"

// The time of the system call, so that the vDSO does not measure itself.
static long long sys_ns(clockid_t c)
{
	struct timespec t;

	if (syscall(SYS_clock_gettime, c, &t) != 0)
		return -1;
	return t.tv_sec * 1000000000LL + t.tv_nsec;
}

// The time of the C library: the vDSO when the kernel gives one.
static long long lib_ns(clockid_t c)
{
	struct timespec t;

	if (clock_gettime(c, &t) != 0)
		return -1;
	return t.tv_sec * 1000000000LL + t.tv_nsec;
}

enum op { OP_SYSCALL, OP_CLOCK, OP_CLOCK_SYS, OP_FAULT, OP_FORK, OP_EXEC };

static const struct {
	const char *name;
	int batch;
} ops[] = {
	[OP_SYSCALL] = {"syscall_getppid", 1000},
	[OP_CLOCK] = {"clock_gettime", 1000},
	[OP_CLOCK_SYS] = {"clock_gettime_syscall", 1000},
	[OP_FAULT] = {"page_fault", 256},
	[OP_FORK] = {"fork_wait", 10},
	[OP_EXEC] = {"fork_exec", 5},
};

// Count a fork or fork+exec only after the requested child exits with 0.
static int bench_child(const char *exe)
{
	pid_t child = fork(), done;
	int st;

	if (child < 0)
		return -1;
	if (child == 0) {
		if (exe) {
			char *argv[] = {(char *)exe, "-exit", NULL};
			execv(exe, argv);
			_exit(127);
		}
		_exit(0);
	}
	do {
		done = waitpid(child, &st, 0);
	} while (done < 0 && errno == EINTR);
	if (done < 0)
		return -1;
	if (!WIFEXITED(st) || WEXITSTATUS(st) != 0) {
		fprintf(stderr, "podos-bench: child did not exit with 0 (wait status %#x)\n", st);
		errno = EIO;
		return -1;
	}
	return 0;
}

// One batch of the operation; 0 when it worked.
static int run_batch(enum op op, int n)
{
	struct timespec t;
	int i;

	switch (op) {
	case OP_SYSCALL:
		for (i = 0; i < n; i++)
			syscall(SYS_getppid);
		return 0;
	case OP_CLOCK:
		for (i = 0; i < n; i++)
			clock_gettime(CLOCK_MONOTONIC, &t);
		return 0;
	case OP_CLOCK_SYS:
		for (i = 0; i < n; i++)
			syscall(SYS_clock_gettime, CLOCK_MONOTONIC, &t);
		return 0;
	case OP_FAULT: {
		long pg = sysconf(_SC_PAGESIZE);
		char *p = mmap(NULL, n * pg, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

		if (p == MAP_FAILED)
			return -1;
		for (i = 0; i < n; i++)
			p[i * pg] = 1;
		munmap(p, n * pg);
		return 0;
	}
	case OP_FORK:
	case OP_EXEC:
		for (i = 0; i < n; i++)
			if (bench_child(op == OP_EXEC ? "/init" : NULL) != 0)
				return -1;
		return 0;
	}
	return -1;
}

// The mean cost of one operation in ns, measured for about ms ms; -1 on an error.
static long long measure(enum op op, int ms)
{
	long long t0 = sys_ns(CLOCK_MONOTONIC), t, count = 0;

	do {
		if (run_batch(op, ops[op].batch) != 0)
			return -1;
		count += ops[op].batch;
		t = sys_ns(CLOCK_MONOTONIC);
	} while (t - t0 < ms * 1000000LL);
	return (t - t0) / count;
}

static volatile size_t chase_end;

// The THP mode of the guest: the word in brackets, or "none".
static void thp_mode(char *out, size_t len)
{
	char buf[128], *a, *b;
	FILE *f = fopen("/sys/kernel/mm/transparent_hugepage/enabled", "r");

	snprintf(out, len, "none");
	if (!f)
		return;
	if (fgets(buf, sizeof(buf), f) && (a = strchr(buf, '[')) && (b = strchr(a, ']'))) {
		*b = 0;
		snprintf(out, len, "%s", a + 1);
	}
	fclose(f);
}

// The memory bench on 64 MiB (GitHub #36, p10 to p14): the first write to
// each page, a pointer chase over a random cycle of its 64-byte lines,
// and fork+wait of a process with that heap. With THP the first write
// to each 2 MiB maps all of it.
static int bench_mem(int ms)
{
	size_t len = 64UL << 20, pg = sysconf(_SC_PAGESIZE), n = len / 64, i, j, k, steps = 0;
	unsigned long long x = 88172645463325252ULL;
	long long t0, t, count = 0;
	size_t *line;
	char *p, thp[32];
	int bad = 0;

	thp_mode(thp, sizeof(thp));
	printf("podos-bench: thp %s\n", thp);
	p = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	if (p == MAP_FAILED) {
		printf("podos-bench: first_touch_64m error %s\n", strerror(errno));
		return 1;
	}
	t0 = sys_ns(CLOCK_MONOTONIC);
	for (i = 0; i < len; i += pg)
		p[i] = 1;
	printf("podos-bench: first_touch_64m %lld ns\n", (sys_ns(CLOCK_MONOTONIC) - t0) / (long long)(len / pg));
	// Sattolo: line[8 * i] is the next line of a single cycle.
	line = (size_t *)p;
	for (i = 0; i < n; i++)
		line[8 * i] = i;
	for (i = n - 1; i > 0; i--) {
		x ^= x << 13, x ^= x >> 7, x ^= x << 17;
		j = x % i;
		k = line[8 * i], line[8 * i] = line[8 * j], line[8 * j] = k;
	}
	t0 = sys_ns(CLOCK_MONOTONIC);
	do {
		if (bench_child(NULL) != 0) {
			// Do not publish a partial mean if a later child failed.
			count = 0;
			bad = 1;
			break;
		}
		count++;
		t = sys_ns(CLOCK_MONOTONIC);
	} while (t - t0 < ms * 1000000LL);
	if (count)
		printf("podos-bench: fork_wait_64m %lld ns\n", (t - t0) / count);
	else
		printf("podos-bench: fork_wait_64m error %s\n", strerror(errno));
	t0 = sys_ns(CLOCK_MONOTONIC);
	k = 0;
	do {
		for (i = 0; i < 100000; i++)
			k = line[8 * k];
		steps += 100000;
		t = sys_ns(CLOCK_MONOTONIC);
	} while (t - t0 < ms * 1000000LL);
	chase_end = k;	// the compiler must not remove the chase
	printf("podos-bench: pointer_chase_64m %lld ns\n", (t - t0) / (long long)steps);
	munmap(p, len);
	return bad;
}

int bench_run(int ms)
{
	long long t0 = sys_ns(CLOCK_MONOTONIC);
	int bad = 0;

	for (enum op op = OP_SYSCALL; op <= OP_EXEC; op++) {
		long long ns = measure(op, ms);

		if (ns < 0) {
			printf("podos-bench: %s error %s\n", ops[op].name, strerror(errno));
			bad = 1;
		} else
			printf("podos-bench: %s %lld ns\n", ops[op].name, ns);
	}
	fflush(stdout);
	bad |= bench_mem(ms);
	printf("podos-bench: total %lld ms\n", (sys_ns(CLOCK_MONOTONIC) - t0) / 1000000);
	fflush(stdout);
	return bad;
}

/* Choose by system-call width, never by agreement with the vDSO. */
static int vdso_window_read(struct vdso_window *best)
{
	struct vdso_window last = {0}, w;
	for (int i = 0; i < 3; i++) {
		w.before = sys_ns(CLOCK_MONOTONIC);
		w.vdso = lib_ns(CLOCK_MONOTONIC);
		w.after = sys_ns(CLOCK_MONOTONIC);
		if (w.before < 0 || w.vdso < 0 || w.after < w.before ||
		    (i && (w.before < last.after || w.vdso < last.vdso))) {
			printf("podos-boot: vdso: bad MONOTONIC sample: %lld, vDSO %lld, %lld ns\n",
			       w.before, w.vdso, w.after);
			return -1;
		}
		if (!i || w.after - w.before < best->after - best->before)
			*best = w;
		last = w;
	}
	return 0;
}

static int vdso_sleep_check(void)
{
	const struct timespec half = {0, VDSO_SLEEP_NS};
	struct vdso_window start, end;
	enum vdso_elapsed rc;
	static const char *const why[] = {
		[VDSO_INVALID] = "clock moved back",
		[VDSO_SHORT] = "short sleep",
		[VDSO_DRIFT] = "clocks disagree",
		[VDSO_UNCERTAIN] = "measurement inconclusive",
	};
	/* A busy host can stop us inside each window: that measures nothing. Again then. */
	for (int i = 0; i < 5; i++) {
		if (vdso_window_read(&start))
			return 1;
		if (nanosleep(&half, NULL)) {
			printf("podos-boot: vdso: nanosleep failed: %s\n", strerror(errno));
			return 1;
		}
		if (vdso_window_read(&end))
			return 1;
		rc = vdso_elapsed_check(start, end);
		if (rc != VDSO_UNCERTAIN)
			break;
	}
	if (rc != VDSO_AGREES) {
		printf("podos-boot: vdso: %s: start %lld/%lld/%lld, end %lld/%lld/%lld ns (sys/vDSO/sys)\n",
		       why[rc], start.before, start.vdso, start.after, end.before, end.vdso, end.after);
		return 1;
	}
	return 0;
}

// 0 when each vDSO clock agrees with the system call.
int vdso_check(void)
{
	static const struct {
		clockid_t id;
		const char *name;
	} clk[] = {
		{CLOCK_REALTIME, "REALTIME"},
		{CLOCK_MONOTONIC, "MONOTONIC"},
		{CLOCK_BOOTTIME, "BOOTTIME"},
		{CLOCK_MONOTONIC_RAW, "MONOTONIC_RAW"},
		{CLOCK_REALTIME_COARSE, "REALTIME_COARSE"},
		{CLOCK_MONOTONIC_COARSE, "MONOTONIC_COARSE"},
	};
	long long a, b, c, prev, now, t0, n;
	int bad = 0;

	for (unsigned i = 0; i < sizeof(clk) / sizeof(clk[0]); i++) {
		for (int k = 0; k < 100; k++) {
			a = lib_ns(clk[i].id);
			b = sys_ns(clk[i].id);
			c = lib_ns(clk[i].id);
			if (a < 0 || b < 0 || c < 0 || a > b || b > c) {
				printf("podos-boot: vdso: %s: %lld, system call %lld, %lld: not in order\n",
				       clk[i].name, a, b, c);
				bad = 1;
				break;
			}
		}
	}
	t0 = sys_ns(CLOCK_MONOTONIC);
	prev = lib_ns(CLOCK_MONOTONIC);
	for (n = 1; n < 1000000; n++) {
		now = lib_ns(CLOCK_MONOTONIC);
		if (now < prev) {
			printf("podos-boot: vdso: MONOTONIC stepped back by %lld ns after %lld reads\n",
			       prev - now, n);
			bad = 1;
			break;
		}
		prev = now;
		if (!(n & 1023) && sys_ns(CLOCK_MONOTONIC) - t0 > 2000000000LL)
			break;
	}
	if (vdso_sleep_check())
		bad = 1;
	if (!bad)
		printf("podos-boot: vdso: 6 clocks in order with the system call, MONOTONIC %lld reads with no step back, "
		       "a sleep of 0.5 s agrees\n", n);
	return bad;
}
