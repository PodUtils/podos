// SPDX-License-Identifier: 0BSD
// Checks of a guest CPU of uml-inproc that does not come back.
//
// "standstill" (T-208): a CPU spins for ever with interrupts off. The kernel
// says so and ends; the host looks at the exit code.
//
// "helddisk DEV S" (T-207): programs write 4 KiB to DEV with O_DIRECT for S
// seconds, while the host holds the lock of the file of that disk
// (hold-file.py). A clock runs on each guest CPU. A write can take as
// long as the host wants, but no clock may stand still with it: the CPU that
// wrote waited in the host itself, and took no interrupt. Then all others
// waited for it.
#define _GNU_SOURCE
#include <fcntl.h>
#include <pthread.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

int stands_check(const char *line);

#define WRITERS 4
static struct shared {
	long writes[WRITERS], longest[WRITERS], failed;
	long gap[64];
	int stop;
} *sh;

static long now_us(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000000L + t.tv_nsec / 1000;
}

static void writer(const char *dev, int nr)
{
	char *b = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	int fd = open(dev, O_WRONLY | O_DIRECT);

	if (fd < 0 || b == MAP_FAILED) {
		sh->failed = 1;
		_exit(1);
	}
	memset(b, 'h', 4096);
	while (!__atomic_load_n(&sh->stop, __ATOMIC_RELAXED)) {
		long t = now_us();

		if (pwrite(fd, b, 4096, (nr * 1000L + sh->writes[nr] % 1000) * 4096) != 4096)
			sh->failed = 1;
		t = now_us() - t;
		if (t > sh->longest[nr])
			sh->longest[nr] = t;
		sh->writes[nr]++;
		usleep(200);
	}
	_exit(0);
}

static void *clock_on(void *arg)
{
	int cpu = (int)(long)arg;
	long last = now_us();
	cpu_set_t set;

	CPU_ZERO(&set);
	CPU_SET(cpu, &set);
	sched_setaffinity(0, sizeof(set), &set);
	while (!__atomic_load_n(&sh->stop, __ATOMIC_RELAXED)) {
		long t;

		usleep(10000);
		t = now_us();
		if (t - last > sh->gap[cpu])
			sh->gap[cpu] = t - last;
		last = t;
	}
	return NULL;
}

static int helddisk(const char *dev, int seconds)
{
	int cpus = (int)sysconf(_SC_NPROCESSORS_ONLN), i, worst = 0;
	long longest = 0, writes = 0, end;
	pthread_t t[64];
	pid_t p[WRITERS];

	mkdir("/dev", 0755);
	mount("dev", "/dev", "devtmpfs", 0, NULL);	// no harm when it is there
	if (access(dev, W_OK)) {
		printf("podos-boot: helddisk: no disk %s\n", dev);
		return 1;
	}
	sh = mmap(NULL, sizeof(*sh), PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	if (sh == MAP_FAILED || cpus < 1 || cpus > 64)
		return 1;
	for (i = 0; i < WRITERS; i++) {
		p[i] = fork();
		if (p[i] == 0)
			writer(dev, i);
		if (p[i] < 0)
			return 1;
	}
	for (i = 0; i < cpus; i++)
		if (pthread_create(&t[i], NULL, clock_on, (void *)(long)i))
			return 1;
	// The host looks for this line and begins.
	printf("podos-boot: helddisk: begins\n");
	fflush(stdout);
	end = now_us() + seconds * 1000000L;
	while (now_us() < end)
		usleep(100000);
	__atomic_store_n(&sh->stop, 1, __ATOMIC_RELAXED);
	for (i = 0; i < cpus; i++) {
		pthread_join(t[i], NULL);
		if (sh->gap[i] > sh->gap[worst])
			worst = i;
	}
	for (i = 0; i < WRITERS; i++) {
		waitpid(p[i], NULL, 0);
		writes += sh->writes[i];
		if (sh->longest[i] > longest)
			longest = sh->longest[i];
	}
	printf("podos-boot: helddisk: %ld writes, the longest %ld ms; the clock of CPU %d stood still for %ld ms at most\n", writes,
	       longest / 1000, worst, sh->gap[worst] / 1000);
	return sh->failed || sh->gap[worst] > 700000;
}

// -1: not a line of this file
int stands_check(const char *line)
{
	char dev[32];
	int s;

	if (!strncmp(line, "standstill", 10))	// never comes back
		return write(open("/sys/module/um/parameters/stand_still", O_WRONLY), "1", 1) != 1;
	return sscanf(line, "helddisk %31s %d", dev, &s) == 2 ? helddisk(dev, s) : -1;
}
