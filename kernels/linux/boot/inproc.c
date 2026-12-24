// SPDX-License-Identifier: 0BSD
// The checks of uml-inproc (T-095; init.c reads them from /checks). Each
// one found a fault of that kernel that lost memory or ended the machine.
//
//   guestpages S  pages of private memory that the kernel took over (a
//                 shared futex) keep their contents while memory is
//                 compacted all the time, also in a forked child
//   cowprot S     a write of the parent during mprotect() does not reach
//                 the copy of a forked child, in S seconds and ten rounds at
//                 least
//   forkcow MB N  a program with MB MiB and N children that only read it:
//                 nobody is killed, the memory is there one time
//   badframe      a signal frame with a bad vector state or a return
//                 address that is not canonical, and a write through %gs:
//                 the program ends, the machine goes on
//   stacks        the kernel stack of a thread of another process can be
//                 read (/proc/PID/stack, SysRq-T): the kernel must not take
//                 the stack pointer of the program for its own
//   aged DEV MB P the free memory of the guest is in pieces of 64 KiB (two
//                 files of MB MiB are written in turns, and one is deleted);
//                 then a program takes P MiB. The host looks whether the
//                 machine stays within its mem= (host-memory.py)
//   takes MB N K  N programs, one after the other, take MB MiB each. K is
//                 "live" when none may be ended, or "any"
//   fill S        nearly all free memory of the guest (a tmpfs file) keeps
//                 its contents for S seconds, while the host stops and
//                 continues the machine: no page is also used by the host
#define _GNU_SOURCE
int inproc_check(const char *line);
#ifndef __x86_64__
int inproc_check(const char *line)	// the target is x86_64 only
{
	(void)line;
	return 1;
}
#else
#include <asm/prctl.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/futex.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/sysinfo.h>
#include <time.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <ucontext.h>
#include <unistd.h>

#define N 256
#define WORDS 1024	// of 4 bytes in a page
static volatile int *pg;
static volatile int stop, turn, done;
static long checks, wrong;	// wrong: pages with other contents

static void take(volatile int *p)	// the kernel takes the page over
{
	syscall(SYS_futex, p, FUTEX_WAKE, 1, 0, 0, 0);
}

static volatile int *pages(int n)
{
	volatile int *p = mmap(0, n * 4096L, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

	return p == MAP_FAILED ? NULL : p;
}

static void *compact(void *arg)
{
	int fd = open("/proc/sys/vm/compact_memory", O_WRONLY);

	(void)arg;
	while (!stop)
		if (pwrite(fd, "1", 1, 0) < 0)
			usleep(1000);
	close(fd);
	return NULL;
}

static void *reader(void *arg)
{
	long c = 0;

	(void)arg;
	while (!stop)
		for (int i = 0; i < N; i++, c++)
			if (pg[i * WORDS] != 1000 + i) {
				__atomic_add_fetch(&wrong, 1, 0);
				pg[i * WORDS] = 1000 + i;
			}
	__atomic_add_fetch(&checks, c, 0);
	return NULL;
}

static int guestpages(int secs)
{
	time_t end = time(0) + secs;
	pthread_t t[3];
	long forks = 0, ended = 0, longest = 0;	// ended: children that did not exit by themselves
	struct timespec a, b;
	int st;

	pg = pages(N);
	if (!pg)
		return 1;
	for (int i = 0; i < N; i++) {
		pg[i * WORDS] = 1000 + i;
		take(&pg[i * WORDS]);
	}
	pthread_create(&t[0], 0, compact, 0);
	pthread_create(&t[1], 0, reader, 0);
	pthread_create(&t[2], 0, reader, 0);
	while (time(0) < end) {
		volatile int *p = pages(128);
		pid_t k;

		for (int i = 0; i < 64; i++) {
			p[i * 2 * WORDS] = i + 1;
			take(&p[i * 2 * WORDS]);
		}
		clock_gettime(CLOCK_MONOTONIC, &a);
		k = fork();
		for (int i = 0; i < 64; i++)
			if (p[i * 2 * WORDS] != i + 1) {
				if (!k)
					_exit(1);
				__atomic_add_fetch(&wrong, 1, 0);
			}
		if (!k)
			_exit(0);
		waitpid(k, &st, 0);
		clock_gettime(CLOCK_MONOTONIC, &b);
		if ((b.tv_sec - a.tv_sec) * 1000 + (b.tv_nsec - a.tv_nsec) / 1000000 > longest)
			longest = (b.tv_sec - a.tv_sec) * 1000 + (b.tv_nsec - a.tv_nsec) / 1000000;
		if (WIFSIGNALED(st))
			ended++;
		else if (st)
			__atomic_add_fetch(&wrong, 1, 0);
		munmap((void *)p, 128 * 4096L);
		forks++;
	}
	stop = 1;
	for (int i = 0; i < 3; i++)
		pthread_join(t[i], 0);
	printf("podos-boot: guestpages: %ld checks, %ld forks, %ld pages wrong, %ld children ended, the longest fork %ld ms\n",
	       checks, forks, wrong, ended, longest);
	return wrong || ended || !checks;
}

static void again(int s) { (void)s; }

static void *writer(void *arg)
{
	int seen = 0;

	(void)arg;
	for (;;) {
		while (turn == seen)
			if (stop)
				return NULL;
		seen = turn;
		for (int i = 63; i >= 0; i--)	// SIGSEGV until the mprotect() of the other thread
			pg[i * WORDS] = -seen;
		__atomic_store_n(&done, seen, __ATOMIC_SEQ_CST);
	}
}

static int cowprot(int secs)
{
	struct sigaction sa = { .sa_handler = again, .sa_flags = SA_NODEFER };
	time_t end = time(0) + secs;
	long rounds = 0, bad = 0;
	pthread_t w;
	int st;

	sigaction(SIGSEGV, &sa, 0);
	pthread_create(&w, 0, writer, 0);
	// a slow host, or one that stops the machine all the time (stopgo), gets
	// the time for ten rounds
	while (time(0) < end || (rounds < 10 && time(0) < end + 60)) {
		int p[2];
		pid_t k;
		char c;

		pg = pages(64);
		for (int i = 0; i < 64; i++) {
			pg[i * WORDS] = 7;
			take(&pg[i * WORDS]);
		}
		mprotect((void *)pg, 64 * 4096L, PROT_READ);
		if (pipe(p))
			return 1;
		k = fork();
		if (!k) {
			int b = 0;

			close(p[1]);
			if (read(p[0], &c, 1))
				_exit(99);
			for (int i = 0; i < 64; i++)
				b += pg[i * WORDS] != 7;
			_exit(b);
		}
		turn = ++rounds;
		usleep(30);
		mprotect((void *)pg, 64 * 4096L, PROT_READ | PROT_WRITE);
		while (done != rounds)
			;
		close(p[0]);
		close(p[1]);
		waitpid(k, &st, 0);
		bad += WIFSIGNALED(st) ? 64 : WEXITSTATUS(st);
		munmap((void *)pg, 64 * 4096L);
	}
	stop = 1;
	pthread_join(w, 0);
	printf("podos-boot: cowprot: %ld forks, %ld pages of the child changed by the parent\n", rounds, bad);
	return bad || rounds < 10;
}

static int forkcow(long mb, int n)
{
	char *a = mmap(0, mb << 20, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	int st, killed = 0;
	pid_t k[32];

	if (a == MAP_FAILED || n > 32)
		return 1;
	memset(a, 7, mb << 20);
	for (int i = 0; i < n; i++) {
		k[i] = fork();
		if (!k[i]) {
			for (int r = 0; r < 4; r++) {
				for (long j = 0; j < mb << 20; j += 4096)
					if (a[j] != 7)
						_exit(1);
				sleep(1);
			}
			_exit(0);
		}
	}
	for (int i = 0; i < n; i++)
		if (k[i] < 0 || waitpid(k[i], &st, 0) != k[i] || st)
			killed++;
	printf("podos-boot: forkcow: %ld MiB shared by %d processes: %d did not end well\n", mb, n + 1, killed);
	return killed;
}

static int mode;
static void spoil(int s, siginfo_t *i, void *p)
{
	ucontext_t *u = p;

	(void)s;
	(void)i;
	if (mode == 0)	// reserved bits of MXCSR
		((unsigned *)u->uc_mcontext.fpregs)[6] = 0xffffffff;
	if (mode == 1)	// a state component that no CPU has
		((unsigned long *)((char *)u->uc_mcontext.fpregs + 512))[0] |= 1ul << 62;
	if (mode == 2)
		u->uc_mcontext.gregs[REG_RIP] = (long long)(1ull << 63);
}

static int badframe(void)
{
	static const char *const what[] = { "MXCSR", "XSTATE_BV", "return address", "%gs" };
	static unsigned long area[64];
	int bad = 0, st;

	for (mode = 0; mode < 4; mode++) {
		pid_t k = fork();

		if (!k) {
			struct sigaction sa = { .sa_sigaction = spoil, .sa_flags = SA_SIGINFO };

			if (mode == 3) {
				if (syscall(SYS_arch_prctl, ARCH_SET_GS, area))
					_exit(0);	// refused: the program knows
				__asm__ volatile("movq $0x1234, %%gs:64" ::: "memory");
				_exit(area[8] == 0x1234 ? 0 : 9);
			}
			sigaction(SIGUSR1, &sa, 0);
			raise(SIGUSR1);
			_exit(9);
		}
		waitpid(k, &st, 0);
		// A repaired vector state is fine too. The other two must end the
		// program or, for %gs, give what was written.
		if (mode == 2 ? !WIFSIGNALED(st) : mode == 3 && st && !WIFSIGNALED(st))
			bad++;
		printf("podos-boot: badframe: %s: status %#x\n", what[mode], st);
	}
	return bad;
}

static void *sleeper(void *arg)
{
	write(*(int *)arg, "x", 1);
	for (;;)
		pause();
	return NULL;
}

static int stacks(void)
{
	char path[80], buf[2000] = "";
	int p[2], fd, n = 0, good = 0, st;
	pid_t k;

	if (pipe(p))
		return 1;
	k = fork();
	if (!k) {	// the stack of the thread is at an address that the parent has not mapped
		pthread_t t;

		mmap(0, 64 << 20, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
		pthread_create(&t, 0, sleeper, &p[1]);
		pthread_join(t, 0);
		_exit(0);
	}
	if (k < 0 || read(p[0], buf, 1) != 1)
		return 1;
	usleep(50000);
	for (pid_t t = k; t < k + 4; t++) {	// the process and its thread
		ssize_t r;

		snprintf(path, sizeof(path), "/proc/%d/task/%d/stack", k, t);
		if ((fd = open(path, O_RDONLY | O_CLOEXEC)) < 0)
			continue;
		n++;
		r = read(fd, buf, sizeof(buf) - 1);
		buf[r > 0 ? r : 0] = 0;
		close(fd);
		good += strstr(buf, "schedule") != NULL;
	}
	if ((fd = open("/proc/sysrq-trigger", O_WRONLY | O_CLOEXEC)) >= 0) {
		write(fd, "t", 1);
		close(fd);
	}
	printf("podos-boot: stacks: %d of %d tasks of another process show where they sleep, SysRq-T is done\n", good, n);
	kill(k, SIGKILL);
	waitpid(k, &st, 0);
	return n < 2 || good != n || fd < 0;
}

static int aged(const char *dev, int mb, int take_mb)
{
	static char b[65536];
	int f[2], st;
	pid_t k;

	mkdir("/aged", 0755);
	mkdir("/dev", 0755);
	mount("dev", "/dev", "devtmpfs", 0, NULL);
	if (mount(dev, "/aged", "ext4", 0, NULL) || (f[0] = open("/aged/a", O_RDWR | O_CREAT | O_CLOEXEC, 0600)) < 0 ||
	    (f[1] = open("/aged/b", O_RDWR | O_CREAT | O_CLOEXEC, 0600)) < 0) {
		printf("podos-boot: aged: no file on %s: %s\n", dev, strerror(errno));
		return 1;
	}
	memset(b, 7, sizeof(b));
	for (int i = 0; i < mb * 16 * 2; i++)
		if (write(f[i & 1], b, sizeof(b)) != sizeof(b))
			return 1;
	fsync(f[0]);
	fsync(f[1]);
	close(f[1]);
	unlink("/aged/b");
	sleep(3);	// free page reporting gives back what is in large pieces
	k = fork();
	if (!k) {
		char *p = mmap(0, (size_t)take_mb << 20, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

		if (p == MAP_FAILED)
			_exit(1);
		for (long i = 0; i < (long)take_mb << 20; i += 4096)
			p[i] = 1;
		sleep(3);
		_exit(0);
	}
	waitpid(k, &st, 0);
	close(f[0]);
	umount("/aged");
	printf("podos-boot: aged: a program of %d MiB ended with %#x\n", take_mb, st);
	return st != 0;
}

static int takes(int mb, int n, const char *must)
{
	int ended = 0, st;

	for (int i = 0; i < n; i++) {
		pid_t k = fork();

		if (!k) {
			char *p = mmap(0, (size_t)mb << 20, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

			for (long j = 0; p != MAP_FAILED && j < (long)mb << 20; j += 4096)
				p[j] = 1;
			usleep(300000);
			_exit(0);
		}
		waitpid(k, &st, 0);
		ended += st != 0;
		usleep(300000);
	}
	printf("podos-boot: takes: %d of %d programs of %d MiB were ended\n", ended, n, mb);
	return ended && !strcmp(must, "live");
}

static int fill(int secs)
{
	static unsigned long w[512];
	struct sysinfo si;
	unsigned long n, bad = 0, first = 0;
	ssize_t r;
	int fd;

	mkdir("/fill", 0755);
	if (mount("fill", "/fill", "tmpfs", 0, "size=100%") || sysinfo(&si) ||
	    (fd = open("/fill/f", O_RDWR | O_CREAT | O_CLOEXEC, 0600)) < 0)
		return 1;
	n = si.freeram / 4096 * 9 / 10;
	for (unsigned long p = 0; p < n; p++) {
		for (int i = 0; i < 512; i++)
			w[i] = ~(p << 12 | (unsigned long)i);
		if ((r = write(fd, w, 4096)) != 4096) {
			int e = r < 0 ? errno : 0;

			sysinfo(&si);
			printf("podos-boot: fill: page %lu of %lu: write gave %zd (%s), %lu MiB free\n", p, n, r, strerror(e),
			       si.freeram >> 20);
			return 1;
		}
	}
	for (time_t end = time(0) + secs; time(0) < end;)
		usleep(1000);
	lseek(fd, 0, SEEK_SET);
	for (unsigned long p = 0; p < n; p++) {
		if (read(fd, w, 4096) != 4096)
			return 1;
		for (int i = 0; i < 512; i++)
			if (w[i] != ~(p << 12 | (unsigned long)i) && !bad++)
				first = w[i];
	}
	printf("podos-boot: fill: %lu MiB, %lu wrong words (the first: %#lx)\n", n / 256, bad, first);
	close(fd);
	umount("/fill");
	return !!bad;
}

int inproc_check(const char *line)
{
	int a = 0, b = 0, st = 0;
	char dev[32];
	pid_t k;

	fflush(stdout);
	k = fork();
	if (!k) {
		st = 1;
		if (sscanf(line, "guestpages %d", &a) == 1)
			st = guestpages(a);
		else if (sscanf(line, "cowprot %d", &a) == 1)
			st = cowprot(a);
		else if (sscanf(line, "forkcow %d %d", &a, &b) == 2)
			st = forkcow(a, b);
		else if (sscanf(line, "aged %31s %d %d", dev, &a, &b) == 3)
			st = aged(dev, a, b);
		else if (sscanf(line, "takes %d %d %31s", &a, &b, dev) == 3)
			st = takes(a, b, dev);
		else if (!strncmp(line, "stacks", 6))
			st = stacks();
		else if (sscanf(line, "fill %d", &a) == 1)
			st = fill(a);
		else if (!strncmp(line, "badframe", 8))
			st = badframe();
		fflush(stdout);
		_exit(!!st);
	}
	if (k < 0 || waitpid(k, &st, 0) != k || st) {
		printf("podos-boot: fail: %.40s (status %#x)\n", line, st);
		return 1;
	}
	return 0;
}
#endif
