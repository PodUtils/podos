// SPDX-License-Identifier: 0BSD
// The measuring checks of the UML boot check (init.c reads them from /checks):
//
//   "bench MS": print the cost of each operation of a short list, one line
//   "podos-bench: NAME VALUE UNIT" each. Each operation runs for about MS ms
//   (at least one batch). It never fails: a slow runner gives large numbers.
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

// One batch of the operation; 0 when it worked.
static int run_batch(enum op op, int n)
{
	struct timespec t;
	int i, st;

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
		for (i = 0; i < n; i++) {
			pid_t p = fork();

			if (p == 0) {
				if (op == OP_EXEC) {
					char *argv[] = {"/init", "-exit", NULL};

					execv("/init", argv);
				}
				_exit(0);
			}
			if (p < 0 || waitpid(p, &st, 0) != p || !WIFEXITED(st) || WEXITSTATUS(st) != 0)
				return -1;
		}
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

void bench_run(int ms)
{
	long long t0 = sys_ns(CLOCK_MONOTONIC);

	for (enum op op = OP_SYSCALL; op <= OP_EXEC; op++) {
		long long ns = measure(op, ms);

		if (ns < 0)
			printf("podos-bench: %s error %s\n", ops[op].name, strerror(errno));
		else
			printf("podos-bench: %s %lld ns\n", ops[op].name, ns);
	}
	printf("podos-bench: total %lld ms\n", (sys_ns(CLOCK_MONOTONIC) - t0) / 1000000);
	fflush(stdout);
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
	long long a, b, c, prev, now, t0, d_lib, d_sys, n;
	struct timespec half = {0, 500000000};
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
	a = lib_ns(CLOCK_MONOTONIC);
	b = sys_ns(CLOCK_MONOTONIC);
	nanosleep(&half, NULL);
	d_lib = lib_ns(CLOCK_MONOTONIC) - a;
	d_sys = sys_ns(CLOCK_MONOTONIC) - b;
	if (d_lib < 500000000LL || d_sys < 500000000LL || d_lib - d_sys > 1000000 || d_sys - d_lib > 1000000) {
		printf("podos-boot: vdso: a sleep of 0.5 s: %lld ns through the vDSO, %lld ns through the system call\n",
		       d_lib, d_sys);
		bad = 1;
	}
	if (!bad)
		printf("podos-boot: vdso: 6 clocks in order with the system call, MONOTONIC %lld reads with no step back, "
		       "a sleep of 0.5 s agrees\n", n);
	return bad;
}
