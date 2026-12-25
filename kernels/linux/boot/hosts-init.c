// SPDX-License-Identifier: 0BSD
// The /init of the check of the hosts that refuse things (hostrows.sh, T-210).
// It uses what each guest uses at once: processes, threads, exec, memory, the
// clock and signals. Then it runs the words of the kernel command line:
//
//   hi.procs=N    start processes that sleep, until there are N or the kernel
//                 refuses one, and end them
//   hi.rounds=N   do hi.procs= N times: each round meets the limit again
//   hi.threads=N  processes of 8 threads, up to N threads, that all work at the
//                 same time for two seconds
//   hi.sleepers=N one program of the user 1000 with N threads that sleep
//   hi.small=1    a crowd of 4 processes, not of 32: for a host that allows few
//   hi.exitcode=N write N to /proc/exitcode
//   hi.again=N    N reboots in place before the checks (the share hostfs.hi=)
//   hi.spread=S   one busy process for each CPU, two times S seconds. It prints
//                 the CPUs that they used and the work that they did.
//                 "hosts-init -spread S N" does the same with N processes on
//                 the host, and hostrows.sh compares the two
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
	int i, st, bad = 0, many = word("hi.small=") ? 4 : 32;
	pid_t p;

	for (i = 0; i < many; i++) {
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
	printf("hosts: crowd: %d of %d processes failed\n", bad, many + 50);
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
	return !n || ended != n;
}

struct crew {
	int threads, stop;
};

static void *worker(void *p)
{
	struct crew *c = p;

	__atomic_add_fetch(&c->threads, 1, __ATOMIC_SEQ_CST);
	while (!__atomic_load_n(&c->stop, __ATOMIC_SEQ_CST)) {
		char *m = mmap(NULL, 65536, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

		if (m != MAP_FAILED) {
			memset(m, 1, 65536);
			munmap(m, 65536);
		}
		sched_yield();
	}
	return NULL;
}

static int threads(long want)
{
	struct crew *c = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	long made = 0, ended = 0;
	int e = 0, st;

	for (; made < want / 8; made++) {
		pid_t p = fork();

		if (!p) {
			pthread_t w[7];
			int k, have = 0;

			for (k = 0; k < 7; k++)
				have += !pthread_create(&w[have], NULL, worker, c);
			worker(c);
			for (k = 0; k < have; k++)
				pthread_join(w[k], NULL);
			_exit(0);
		}
		if (p < 0) {
			e = errno;
			break;
		}
	}
	sleep(2);
	printf("hosts: threads: %d of %ld at once in %ld processes: %s\n", c->threads, want, made, e ? strerror(e) : "each fork() worked");
	__atomic_store_n(&c->stop, 1, __ATOMIC_SEQ_CST);
	while (wait(&st) > 0)
		ended += !st;
	return ended != made;
}

static void *sleeper(void *p)
{
	pause();
	return p;
}

// A program with many threads that do nothing needs few processes of the host.
static int sleepers(long want)
{
	int st;
	pid_t p;

	fflush(stdout);
	p = fork();
	if (!p) {
		pthread_attr_t a;
		pthread_t t;
		long n = 1;

		if (setgid(1000) || setuid(1000))
			_exit(1);
		pthread_attr_init(&a);
		pthread_attr_setstacksize(&a, 65536);
		while (n < want && !pthread_create(&t, &a, sleeper, NULL))
			n++;
		printf("hosts: sleepers: %ld of %ld\n", n, want);
		fflush(stdout);
		_exit(0);
	}
	return p < 0 || waitpid(p, &st, 0) != p || st;
}

// The number of the boots so far is in the share: 1 when one more is to come.
static int again(long want)
{
	char c = '0';
	int fd;

	mkdir("/hi", 0755);
	if (mount("none", "/hi", "hostfs", 0, "/hi")) {
		printf("hosts: no hostfs share /hi: %s\n", strerror(errno));
		return 0;
	}
	fd = open("/hi/boots", O_RDWR | O_CREAT | O_CLOEXEC, 0600);
	if (read(fd, &c, 1) != 1)
		c = '0';
	if (c - '0' >= want) {
		printf("hosts: boot %d\n", c - '0' + 1);
		return 0;
	}
	c++;
	return pwrite(fd, &c, 1, 0) == 1;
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

static void spread(long s, int n)
{
	unsigned long *r = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	int i, k;

	for (k = 0; k < 2; k++) {
		unsigned long sum = 0, set = 0, least = ~0UL;
		double start = now() + 0.5;

		for (i = 0; i < n; i++)
			if (!fork()) {
				burn(start, s, &r[2 * i], &r[2 * i + 1]);
				_exit(0);
			}
		while (wait(NULL) > 0)
			;
		for (i = 0; i < n; i++) {
			sum += r[2 * i];
			set |= r[2 * i + 1];
			least = r[2 * i] < least ? r[2 * i] : least;
		}
		printf("hosts: spread: %d processes on %d CPUs did %lu rounds, the slowest %lu\n", n, __builtin_popcountl(set), sum, least);
	}
}

int main(int argc, char **argv)
{
	int fd, bad;

	if (argc > 1 && !strcmp(argv[1], "-exit"))
		return 0;
	if (argc > 3 && !strcmp(argv[1], "-spread")) {
		spread(atol(argv[2]), atoi(argv[3]));
		return 0;
	}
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
	if (word("hi.again=") && again(word("hi.again="))) {
		procs(100);
		sync();
		reboot(RB_AUTOBOOT);
	}
	bad = crowd();
	for (long i = 0; word("hi.procs=") && (!i || i < word("hi.rounds=")); i++)
		bad += procs(word("hi.procs="));
	if (word("hi.threads="))
		bad += threads(word("hi.threads="));
	if (word("hi.sleepers="))
		bad += sleepers(word("hi.sleepers="));
	if (word("hi.exitcode=")) {
		fd = open("/proc/exitcode", O_WRONLY | O_CLOEXEC);
		bad += dprintf(fd, "%ld\n", word("hi.exitcode=")) < 0;
	}
	if (word("hi.spread="))
		spread(word("hi.spread="), sysconf(_SC_NPROCESSORS_ONLN));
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
