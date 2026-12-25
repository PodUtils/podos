// SPDX-License-Identifier: 0BSD
// "sigload DEV" of the UML boot check (init.c, T-113; umlsig.sh): the guest
// of a power-off by a host signal. Two processes make system calls all the
// time. This one writes a number that grows to the file "last" of the ext4
// on DEV, with no fsync(), and prints each number after its write. It never
// returns: the host sends SIGTERM or SIGINT to the UML process. The number
// on the disk must then not be lower than the last one that was printed
// before the signal.
//
// "sigload -" (no disk): init (PID 1) makes system calls on the last CPU and does not
// return (slowerr.py): the CPU that exits must stop that CPU first (T-161).
//
// "sigload both:US" (no disk): after 2 s one CPU powers off, and US microseconds
// later another one panics (slowerr.py --both, T-195).
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

static int on_cpu(int cpu)
{
	cpu_set_t s;

	CPU_ZERO(&s);
	CPU_SET(cpu, &s);
	return sched_setaffinity(0, sizeof(s), &s);
}

static struct timespec at;	// the power-off
static long late_us;		// the panic comes so much later

static void until(long us)
{
	struct timespec t;

	do
		clock_gettime(CLOCK_MONOTONIC, &t);
	while ((t.tv_sec - at.tv_sec) * 1000000L + (t.tv_nsec - at.tv_nsec) / 1000 < us);
}

static void *panics(void *arg)
{
	int fd = open("/proc/sysrq-trigger", O_WRONLY | O_CLOEXEC);

	on_cpu(1);
	until(late_us);
	if (write(fd, "c", 1) != 1)
		printf("podos-boot: sigload: sysrq: %s\n", strerror(errno));
	return arg;
}

static int both(long us)
{
	pthread_t t;

	late_us = us;
	clock_gettime(CLOCK_MONOTONIC, &at);
	at.tv_sec += 2;
	if (on_cpu(0) != 0 || pthread_create(&t, NULL, panics, NULL) != 0)
		return 1;
	printf("podos-boot: sigload: init runs\n");
	fflush(stdout);
	until(0);
	reboot(RB_POWER_OFF);
	return 1;
}

static int init_spins(void)
{
	if (on_cpu(sysconf(_SC_NPROCESSORS_ONLN) - 1) != 0) {
		printf("podos-boot: sigload: init %s\n", strerror(errno));
		return 1;
	}
	printf("podos-boot: sigload: init runs\n");
	fflush(stdout);
	for (;;)
		syscall(SYS_getppid);
}

int sigload_check(const char *dev)
{
	char buf[16];
	int fd;

	if (strcmp(dev, "-") == 0)
		return init_spins();
	if (strncmp(dev, "both:", 5) == 0)
		return both(atol(dev + 5));
	mkdir("/dev", 0755);
	mkdir("/sl", 0755);
	if (mount("devtmpfs", "/dev", "devtmpfs", 0, NULL) != 0 && errno != EBUSY)
		return 1;
	if (mount(dev, "/sl", "ext4", 0, NULL) != 0 ||
	    (fd = open("/sl/last", O_CREAT | O_RDWR | O_CLOEXEC, 0644)) < 0) {
		printf("podos-boot: sigload: %s: %s\n", dev, strerror(errno));
		return 1;
	}
	for (int i = 0; i < 2; i++)
		if (fork() == 0)
			for (volatile unsigned long n = 0;; n++) {
				syscall(SYS_getppid);
				if (n % 7 == 0)
					for (volatile int k = 0; k < 3000; k++)
						;
			}
	for (int n = 1;; n++) {
		snprintf(buf, sizeof(buf), "%08d\n", n);
		if (pwrite(fd, buf, 9, 0) != 9) {
			printf("podos-boot: sigload: write: %s\n", strerror(errno));
			return 1;
		}
		printf("podos-boot: sigload: wrote %08d\n", n);
		fflush(stdout);
		usleep(20000);
	}
}
