// SPDX-License-Identifier: 0BSD
// The /init of the check of the hosts that refuse things (hostrows.sh, T-210).
// It uses what each guest uses at once: processes, threads, exec, memory, the
// clock and signals. Then it runs the words of the kernel command line:
//
//   hi.procs=N    start processes that sleep, until there are N or the kernel
//                 refuses one. At least 50 must run, and all of them must end
//   hi.threads=N  the same with threads: processes of 8 threads that all work
//                 for two seconds, up to N threads
//   hi.spread=S   one busy process, then one for each CPU, S seconds each. It
//                 prints the CPUs that the busy ones used and the work that
//                 they did together, as a multiple of the work of the one
//   hi.work=T     the busy processes must do T/10 times the work of the one
//   hi.reboot=1   end with a reboot, not with a power-off
//   hi.panic=1    end with a panic of the kernel
//
// It prints HOST-BOOT-OK after the last check, and powers the guest off.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static char cmdline[4096];

// word NAME: the number after "NAME=" in the kernel command line, or 0.
static long word(const char *name)
{
	const char *p = strstr(cmdline, name);

	return p ? atol(p + strlen(name)) : 0;
}

static double now(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec + t.tv_nsec / 1e9;
}

static void show(const char *path, const char *what)
{
	char buf[256] = "";
	int fd = open(path, O_RDONLY | O_CLOEXEC);

	if (fd >= 0) {
		buf[read(fd, buf, sizeof(buf) - 1) > 0 ? strcspn(buf, "\n") : 0] = 0;
		close(fd);
	}
	printf("hosts: %s %s\n", what, buf);
}

static void *thread(void *p)
{
	__atomic_add_fetch((int *)p, 1, __ATOMIC_SEQ_CST);
	usleep(10000);
	return p;
}

// One process of the crowd: memory of its own, threads, the clock.
static int member(int i)
{
	size_t len = 1 << 20;
	char *m = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	pthread_t t[4];
	int n = 0, k;

	if (m == MAP_FAILED)
		return 1;
	memset(m, i, len);
	for (k = 0; k < 4; k++)
		if (pthread_create(&t[k], NULL, thread, &n))
			return 2;
	for (k = 0; k < 4; k++)
		pthread_join(t[k], NULL);
	for (size_t j = 0; j < len; j += 4096)
		if (m[j] != (char)i)
			return 3;
	return n != 4 || now() <= 0;
}

// 32 processes at once, then 50 runs of a program one after the other.
static int crowd(void)
{
	int i, st, bad = 0;
	pid_t p;

	for (i = 0; i < 32; i++) {
		p = fork();
		if (!p)
			_exit(member(i));
		bad += p < 0;
	}
	while (wait(&st) > 0)
		bad += st != 0;
	for (i = 0; i < 50; i++) {
		p = fork();
		if (!p) {
			execl("/init", "/init", "-exit", NULL);
			_exit(9);
		}
		bad += p < 0 || waitpid(p, &st, 0) != p || st;
	}
	printf("hosts: crowd: %d of 82 processes failed\n", bad);
	return bad;
}

static int procs(long want)
{
	pid_t *p = calloc(want, sizeof(*p));
	long n = 0, ended = 0;
	double t = now();
	int e = 0, st;

	while (n < want) {
		p[n] = fork();
		if (!p[n])
			for (;;)
				pause();
		if (p[n] < 0) {
			e = errno;
			break;
		}
		n++;
	}
	printf("hosts: procs: %ld of %ld processes in %.1f s: %s\n", n, want, now() - t, e ? strerror(e) : "all");
	for (long i = 0; i < n; i++)
		kill(p[i], SIGKILL);
	while (wait(&st) > 0)
		ended++;
	free(p);
	return n < 50 || ended != n;
}

static double work_end;

static void *worker(void *p)
{
	while (now() < work_end) {
		char *m = mmap(NULL, 65536, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

		if (m != MAP_FAILED) {
			memset(m, 1, 65536);
			munmap(m, 65536);
		}
		sched_yield();
	}
	return p;
}

static int threads(long want)
{
	int *n = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	long made = 0, ended = 0;
	double t = now();
	int e = 0, st;

	work_end = t + 2;
	for (; made < want / 8; made++) {
		pid_t p = fork();

		if (!p) {
			pthread_t w[7];
			int k, have = 0;

			for (k = 0; k < 7; k++)
				have += !pthread_create(&w[have], NULL, worker, NULL);
			__atomic_add_fetch(n, have + 1, __ATOMIC_SEQ_CST);
			worker(NULL);
			for (k = 0; k < have; k++)
				pthread_join(w[k], NULL);
			_exit(0);
		}
		if (p < 0) {
			e = errno;
			break;
		}
	}
	while (wait(&st) > 0)
		ended += !st;
	printf("hosts: threads: %d of %ld in %ld processes, %.1f s: %s\n", *n, want, made, now() - t, e ? strerror(e) : "each process started");
	return ended != made;
}

// Busy for s seconds from start on: the rounds go to *work, the CPUs to *cpus.
static void burn(double start, long s, unsigned long *work, unsigned long *cpus)
{
	volatile unsigned long x = 0;
	unsigned long n = 0, set = 0;

	while (now() < start)
		;
	while (now() < start + s) {
		for (int i = 0; i < 200000; i++)
			x += i;
		n++;
		set |= 1UL << (sched_getcpu() & 63);
	}
	*work = n;
	*cpus = set;
}

static int spread(long s, long tenths)
{
	int cpus = sysconf(_SC_NPROCESSORS_ONLN), i, k;
	unsigned long *r = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	unsigned long one, sum = 0, set = 0, least = ~0UL, best = 0;

	burn(now(), s, &r[0], &r[1]);
	one = r[0];
	for (k = 0; k < 2; k++) {
		double start = now() + 0.5;

		sum = set = 0;
		least = ~0UL;
		for (i = 0; i < cpus; i++)
			if (!fork()) {
				burn(start, s, &r[2 * i], &r[2 * i + 1]);
				_exit(0);
			}
		while (wait(NULL) > 0)
			;
		for (i = 0; i < cpus; i++) {
			sum += r[2 * i];
			set |= r[2 * i + 1];
			least = r[2 * i] < least ? r[2 * i] : least;
		}
		printf("hosts: spread: %d CPUs, %d in use, the work of %.2f CPUs, the slowest process did %.2f\n", cpus,
		       __builtin_popcountl(set), (double)sum / one, (double)least / one);
		best = sum > best ? sum : best;
	}
	if (best * 10 >= one * tenths)
		return 0;
	printf("hosts: spread: less than %ld.%ld\n", tenths / 10, tenths % 10);
	return 1;
}

int main(int argc, char **argv)
{
	int fd, bad;

	if (argc > 1 && !strcmp(argv[1], "-exit"))
		return 0;
	setvbuf(stdout, NULL, _IOLBF, 0);
	mkdir("/proc", 0755);
	mkdir("/sys", 0755);
	mount("proc", "/proc", "proc", 0, NULL);
	mount("sysfs", "/sys", "sysfs", 0, NULL);
	fd = open("/proc/cmdline", O_RDONLY | O_CLOEXEC);
	if (fd < 0 || read(fd, cmdline, sizeof(cmdline) - 1) <= 0)
		printf("hosts: no /proc/cmdline\n");
	show("/sys/devices/system/cpu/online", "cpus");
	show("/proc/sys/kernel/threads-max", "threads-max");
	bad = crowd();
	if (word("hi.procs="))
		bad += procs(word("hi.procs="));
	if (word("hi.threads="))
		bad += threads(word("hi.threads="));
	if (word("hi.spread="))
		bad += spread(word("hi.spread="), word("hi.work="));
	// The guest must still make processes.
	bad += crowd();
	printf(bad ? "HOST-BOOT-FAIL\n" : "HOST-BOOT-OK\n");
	fflush(stdout);
	if (word("hi.panic=")) {
		fd = open("/proc/sysrq-trigger", O_WRONLY | O_CLOEXEC);
		if (write(fd, "c", 1) != 1)
			printf("hosts: no sysrq-trigger\n");
	}
	reboot(word("hi.reboot=") ? RB_AUTOBOOT : RB_POWER_OFF);
	return 1;
}
