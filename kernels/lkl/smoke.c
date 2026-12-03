// SPDX-License-Identifier: 0BSD
// Smoke test of liblkl.a: boot LKL in this static program, call getpid
// through LKL, time it, and halt. Prints "lkl-getpid PID NS-PER-CALL".
#include <stdio.h>
#include <time.h>
#include <lkl.h>
#include <lkl_host.h>

int main(void)
{
	struct timespec a, b;
	long pid = 0;
	int i, n = 100000;

	if (lkl_init(&lkl_host_ops) < 0) {
		fprintf(stderr, "lkl-smoke: lkl_init failed\n");
		return 1;
	}
	if (lkl_start_kernel("mem=32M loglevel=4") < 0) {
		fprintf(stderr, "lkl-smoke: lkl_start_kernel failed\n");
		return 1;
	}
	clock_gettime(CLOCK_MONOTONIC, &a);
	for (i = 0; i < n; i++)
		pid = lkl_sys_getpid();
	clock_gettime(CLOCK_MONOTONIC, &b);
	printf("lkl-getpid %ld %.1f\n", pid,
	       ((b.tv_sec - a.tv_sec) * 1e9 + (b.tv_nsec - a.tv_nsec)) / n);
	lkl_sys_halt();
	lkl_cleanup();
	return pid > 0 ? 0 : 1;
}
