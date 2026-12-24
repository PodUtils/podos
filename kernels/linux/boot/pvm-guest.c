// SPDX-License-Identifier: 0BSD
// The /init of the small PVM guests in pvm-nested.sh. The word pvmtest=NAME
// of the command line selects the test; the host side is pvm-tests.c.
//   stale   a user page that is gone or read-only must fault at once
//   recycle more processes than PCIDs of Linux use one address: each must read
//           its own memory (virt-pvm/linux#44)
//   cpuid   turn CPUID faulting on, let the vCPU be preempted, turn it off
//   idle    print one line and sleep (the host drives this guest)
//   bench   the cost of a system call, a hypercall, a page fault and a process switch
// Result line: "pvm-guest: NAME ok" or "pvm-guest: NAME FAIL ...".
#define _GNU_SOURCE
#include <asm/prctl.h>
#include <fcntl.h>
#include <sched.h>
#include <setjmp.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define PG 4096UL
#define FAR 0x20000000000UL // alone in its entry of the top page table

static sigjmp_buf env;

static void on_segv(int sig)
{
	siglongjmp(env, sig);
}

static double now(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec + t.tv_nsec / 1e9;
}

// 1 when the access went through. The kernel sees no address of the page.
static int touch(volatile char *p, int wr)
{
	if (sigsetjmp(env, 1))
		return 0;
	if (wr)
		*p = 2;
	else
		(void)*p;
	return 1;
}

// Change N pages of a mapping whose page table stays, then use each page from
// user mode. A small N takes the flush of single addresses, a large N the
// flush of the PCID.
static int stale(void)
{
	static const char *const name[] = {"munmap", "protnone", "readonly", "dontneed"};
	static const int count[] = {1, 8, 64};
	int bad = 0;

	signal(SIGSEGV, on_segv);
	for (int m = 0; m < 4; m++)
		for (int c = 0; c < 3; c++) {
			unsigned long n = count[c], hits = 0;

			for (int round = 0; round < 40; round++) {
				char *p = mmap((void *)FAR, (n + 1) * PG, PROT_READ | PROT_WRITE,
					       MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0);

				if (p != (char *)FAR)
					return printf("pvm-guest: stale: no mapping\n"), 1;
				for (unsigned long i = 0; i <= n; i++)
					p[i * PG] = 1;
				if (m == 0)
					munmap(p, n * PG);
				else if (m == 3)
					madvise(p, n * PG, MADV_DONTNEED);
				else
					mprotect(p, n * PG, m == 1 ? PROT_NONE : PROT_READ);
				for (unsigned long i = 0; i < n; i++)
					hits += m == 3 ? p[i * PG] != 0 : touch(p + i * PG, m == 2);
				munmap(p, (n + 1) * PG);
			}
			if (hits)
				printf("pvm-guest: stale: %s of %lu pages: %lu of %lu accesses used the old mapping\n",
				       name[m], n, hits, n * 40);
			bad |= hits != 0;
		}
	return bad;
}

static void on_alarm(int sig)
{
}

static int recycle(void)
{
	enum { PROCS = 10, PAGES = 16, SECONDS = 15 };
	struct itimerval tick = {{0, 1000}, {0, 1000}};
	volatile unsigned long *bad = mmap(NULL, PG, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	volatile unsigned long *p = mmap((void *)FAR, PAGES * PG, PROT_READ | PROT_WRITE,
					 MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0);
	pid_t pid[PROCS];
	unsigned long wrong = 0, dead = 0;

	for (int n = 0; n < PROCS; n++) {
		pid[n] = fork();
		if (pid[n])
			continue;
		// "me" stays in a register or on the stack of this process: a
		// wrong translation of the stack ends the process instead.
		unsigned long me = 0xa500 + n;
		double end = now() + SECONDS;

		for (int i = 0; i < PAGES; i++)
			p[i * PG / sizeof(*p)] = me;
		signal(SIGALRM, on_alarm);
		setitimer(ITIMER_REAL, &tick, NULL);
		while (now() < end) {
			for (int i = 0; i < PAGES; i++)
				if (p[i * PG / sizeof(*p)] != me)
					__atomic_fetch_add(&bad[0], 1, __ATOMIC_RELAXED);
			__atomic_fetch_add(&bad[1], PAGES, __ATOMIC_RELAXED);
			sched_yield();
		}
		_exit(0);
	}
	for (int n = 0; n < PROCS; n++) {
		int st = 0;

		waitpid(pid[n], &st, 0);
		dead += st != 0;
	}
	wrong = bad[0];
	printf("pvm-guest: recycle: %lu of %lu reads gave the memory of another process, %lu processes died\n",
	       wrong, bad[1], dead);
	return wrong != 0 || dead != 0 || bad[1] == 0;
}

static int cpuid(void)
{
	// On an AMD CPU Linux uses HWCR for this, on an Intel CPU MSR 0x140.
	long r = syscall(SYS_arch_prctl, ARCH_SET_CPUID, 0);
	double t = now();

	printf("pvm-guest: cpuid: CPUID faulting %s\n", r ? "is not there" : "is on");
	if (r)
		return 0;
	while (now() - t < 2)
		;
	return syscall(SYS_arch_prctl, ARCH_SET_CPUID, 1) != 0;
}

static int bench(void)
{
	enum { CALLS = 1000000, PAGES = 4096, TURNS = 50000 };
	char *p, b = 0;
	int a[2], c[2];
	double t = now(), call, hyper = 0, fault, turn;
	uint64_t apicbase;
	int msr;
	pid_t pid;

	for (int i = 0; i < CALLS; i++)
		syscall(SYS_getppid);
	call = (now() - t) / CALLS;
	// A read of this MSR is one system call and one hypercall.
	mkdir("/dev", 0755);
	mount("devtmpfs", "/dev", "devtmpfs", 0, NULL);
	msr = open("/dev/cpu/0/msr", O_RDONLY);
	t = now();
	for (int i = 0; i < TURNS; i++)
		if (pread(msr, &apicbase, 8, 0x1b) != 8)
			return printf("pvm-guest: bench: no MSR device\n"), 1;
	hyper = (now() - t) / TURNS;
	p = mmap(NULL, PAGES * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	madvise(p, PAGES * PG, MADV_NOHUGEPAGE);
	t = now();
	for (unsigned long i = 0; i < PAGES; i++)
		p[i * PG] = 1;
	fault = (now() - t) / PAGES;
	if (pipe(a) || pipe(c))
		return 1;
	pid = fork();
	if (pid == 0) {
		while (read(a[0], &b, 1) == 1 && write(c[1], &b, 1) == 1 && b == 0)
			;
		_exit(0);
	}
	t = now();
	for (int i = 0; i < TURNS; i++)
		if (write(a[1], &b, 1) != 1 || read(c[0], &b, 1) != 1)
			return 1;
	turn = (now() - t) / TURNS / 2;
	b = 1;
	if (write(a[1], &b, 1) == 1)
		waitpid(pid, NULL, 0);
	printf("pvm-guest: bench: system call %.0f ns, with a hypercall %.0f ns, page fault %.0f ns, process switch %.0f ns\n",
	       call * 1e9, hyper * 1e9, fault * 1e9, turn * 1e9);
	return 0;
}

int main(void)
{
	static char line[2048];
	char name[16] = "";
	const char *p;
	int bad = 1;
	FILE *f;

	mkdir("/proc", 0755);
	mount("proc", "/proc", "proc", 0, NULL);
	f = fopen("/proc/cmdline", "r");
	if (f && fgets(line, sizeof(line), f) && (p = strstr(line, "pvmtest=")))
		sscanf(p, "pvmtest=%15[a-z]", name);
	setvbuf(stdout, NULL, _IOLBF, 0);
	if (!strcmp(name, "stale"))
		bad = stale();
	else if (!strcmp(name, "recycle"))
		bad = recycle();
	else if (!strcmp(name, "cpuid"))
		bad = cpuid();
	else if (!strcmp(name, "bench"))
		bad = bench();
	else if (!strcmp(name, "idle")) {
		printf("pvm-guest: idle\n");
		sleep(60);
		printf("pvm-guest: idle: nobody stopped the guest\n");
	}
	printf(bad ? "pvm-guest: %s FAIL\n" : "pvm-guest: %s ok\n", name);
	fflush(stdout);
	reboot(RB_POWER_OFF);
	return 1;
}
