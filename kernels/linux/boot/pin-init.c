// SPDX-License-Identifier: 0BSD
// Use one static executable for the native control and the UML guest.
#define _GNU_SOURCE
#include <inttypes.h>
#include <stdio.h>
#include <string.h>
#include <sys/reboot.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

static int64_t mono_ns(void)
{
	struct timespec t;

	if (syscall(SYS_clock_gettime, CLOCK_MONOTONIC, &t) != 0)
		return -1;
	return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}

int main(int argc, char **argv)
{
	int native = argc == 2 && strcmp(argv[1], "--native") == 0;
	int64_t start, stop, count = 0;

	if (!native && getpid() != 1)
		return 2;
	// Warm the code and data before the measured batches.
	for (int i = 0; i < 1024; i++)
		if (syscall(SYS_getppid) < 0)
			return 1;
	start = mono_ns();
	if (start < 0)
		return 1;
	do {
		for (int i = 0; i < 1024; i++)
			if (syscall(SYS_getppid) < 0)
				return 1;
		count += 1024;
		stop = mono_ns();
		if (stop < start)
			return 1;
	} while (stop - start < 300000000);
	printf("podos-pin: getppid %" PRId64 " ns\n", (stop - start) / count);
	if (fflush(stdout) != 0)
		return 1;
	if (native)
		return 0;
	reboot(RB_POWER_OFF);
	return 1;
}
