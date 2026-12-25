// SPDX-License-Identifier: 0BSD
// The check "fpregs" (init.c), x86_64: the FP registers of a thread are its own. A UML
// kernel saves and loads them itself, and in ptrace mode it leaves them in the host
// process when nobody else used it (patch linux-7.4/0174). Each step loads the 16 XMM
// registers and MXCSR, makes one system call with no C code in between, and reads
// them back:
//  - 4 threads of one program with values of their own, over system calls that
//    let another thread run, that change a mapping, and over page faults;
//  - a signal handler that destroys them, and one that changes the saved ones;
//  - the parent and the child of a fork();
//  - a program whose debugger reads and sets them, and one whose debugger skips an
//    instruction with a bad address, so that no signal and no mapping comes of it;
//  - an exec(): the new program starts with the default of MXCSR.
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/ptrace.h>
#include <sys/syscall.h>
#include <sys/user.h>
#include <sys/wait.h>
#include <time.h>
#include <ucontext.h>
#include <unistd.h>
#include "kcheck.h"

#ifdef __x86_64__
#define THREADS 4
#define AREA (1UL << 20)
#define MXCSR 0x1f80U	// the default; bits 13 and 14: how to round

struct fp {
	uint8_t xmm[16][16];
	uint32_t mxcsr;
};

#define EACH(X) X(0) X(1) X(2) X(3) X(4) X(5) X(6) X(7) X(8) X(9) X(10) X(11) X(12) X(13) X(14) X(15)
#define LOAD(n) "movdqu 16*" #n "(%%r12), %%xmm" #n "\n"
#define SAVE(n) "movdqu %%xmm" #n ", 16*" #n "(%%r13)\n"
#define NAME(n) "xmm" #n,

static const uint32_t normal = MXCSR;

// Load IN, write a byte to TOUCH, make the system call NR, save to OUT. RBX has the
// address after the write, for a debugger.
static long call(const struct fp *in, struct fp *out, char *touch, long nr, long a, long b, long c)
{
	register char *rsi __asm__("rsi") = (char *)b;
	register const struct fp *r12 __asm__("r12") = in;
	register struct fp *r13 __asm__("r13") = out;
	long ret;

	__asm__ volatile("lea 1f(%%rip), %%rbx\n" EACH(LOAD) "ldmxcsr 256(%%r12)\n movb $1, (%[t])\n 1: syscall\n"
			 EACH(SAVE) "stmxcsr 256(%%r13)\n ldmxcsr %[n]\n"
			 : "=a"(ret) : "a"(nr), "D"(a), "r"(rsi), "d"(c), "r"(r12), "r"(r13), [t] "r"(touch), [n] "m"(normal)
			 : EACH(NAME) "rbx", "rcx", "r11", "memory", "cc");
	return ret;
}

static void fill(struct fp *f, unsigned seed)
{
	for (int i = 0; i < 16; i++)
		for (int k = 0; k < 16; k++)
			f->xmm[i][k] = seed * 37 + i * 16 + k;
	f->mxcsr = MXCSR | (seed & 3) << 13;
}

static int same(const struct fp *a, const struct fp *b)
{
	return !memcmp(a->xmm, b->xmm, sizeof(a->xmm)) && a->mxcsr == b->mxcsr;
}

static volatile long rounds, wrong;

static void *thread(void *arg)
{
	static const long calls[] = {SYS_getppid, SYS_sched_yield, SYS_gettid, SYS_mprotect, SYS_mprotect};
	unsigned seed = (uintptr_t)arg, n = 0;
	char *area = mmap(NULL, AREA, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	char *own = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	time_t end = time(NULL) + 2;
	struct fp in, out;

	if (area == MAP_FAILED || own == MAP_FAILED)
		return (void *)1;
	*own = 1;
	for (; n % 64 || time(NULL) < end; n++) {
		if (n % (AREA / 4096) == 0)
			madvise(area, AREA, MADV_DONTNEED);
		fill(&in, seed + n * THREADS);
		// Three of four rounds touch no new page.
		call(&in, &out, area + n / 4 * 4096 % AREA, calls[n % 5], (long)own, 4096, n % 5 == 3 ? PROT_READ : PROT_READ | PROT_WRITE);
		if (!same(&in, &out))
			__atomic_add_fetch(&wrong, 1, __ATOMIC_RELAXED);
	}
	__atomic_add_fetch(&rounds, n, __ATOMIC_RELAXED);
	munmap(area, AREA);
	munmap(own, 4096);
	return NULL;
}

static struct fp junk, set;
static volatile int change;

static void handler(int sig, siginfo_t *si, void *p)
{
	ucontext_t *uc = p;
	struct fp out;
	char c;

	(void)sig;
	(void)si;
	call(&junk, &out, &c, SYS_getppid, 0, 0, 0);
	if (change) {
		memcpy(uc->uc_mcontext.fpregs->_xmm, set.xmm, sizeof(set.xmm));
		uc->uc_mcontext.fpregs->mxcsr = set.mxcsr;
	}
}

static int traced(const struct fp *in)
{
	struct user_fpregs_struct r;
	struct fp out;
	pid_t p;
	int st, end;
	char c;

	p = fork();
	if (p < 0)
		return 1;
	if (!p) {
		ptrace(PTRACE_TRACEME, 0, 0, 0);
		call(in, &out, &c, SYS_kill, getpid(), SIGSTOP, 0);
		_exit(!same(&out, &set));
	}
	if (waitpid(p, &st, 0) != p || !WIFSTOPPED(st) || ptrace(PTRACE_GETFPREGS, p, 0, &r))
		return 1;
	st = memcmp(r.xmm_space, in->xmm, sizeof(in->xmm)) || r.mxcsr != in->mxcsr;
	if (st)
		printf("podos-boot: fpregs: a debugger reads other registers than the program has\n");
	memcpy(r.xmm_space, set.xmm, sizeof(set.xmm));
	r.mxcsr = set.mxcsr;
	if (ptrace(PTRACE_SETFPREGS, p, 0, &r) || ptrace(PTRACE_CONT, p, 0, 0))
		return 1;
	return waitpid(p, &end, 0) != p || end || st;
}

// The program writes to address 0; the debugger goes on after the instruction.
static int skipped(const struct fp *in)
{
	struct user_regs_struct r;
	struct fp out;
	pid_t p = fork();
	int st;

	if (p < 0)
		return 1;
	if (!p) {
		ptrace(PTRACE_TRACEME, 0, 0, 0);
		call(in, &out, NULL, SYS_getppid, 0, 0, 0);
		_exit(!same(&out, in));
	}
	if (waitpid(p, &st, 0) != p || !WIFSTOPPED(st) || WSTOPSIG(st) != SIGSEGV || ptrace(PTRACE_GETREGS, p, 0, &r))
		return 1;
	r.rip = r.rbx;
	if (ptrace(PTRACE_SETREGS, p, 0, &r) || ptrace(PTRACE_CONT, p, 0, 0))
		return 1;
	return waitpid(p, &st, 0) != p || st;
}

int fpregs_exec(void)
{
	uint32_t v;

	__asm__ volatile("stmxcsr %0" : "=m"(v));
	return v != MXCSR;
}

int fpregs_check(void)
{
	struct sigaction sa = {.sa_sigaction = handler, .sa_flags = SA_SIGINFO};
	static char *const args[] = {"/init", "-fpregs", NULL};
	int bad[6] = {0}, st;
	pthread_t t[THREADS];
	struct fp in, out;
	void *r;
	long p;
	char c;

	rounds = wrong = 0;
	for (uintptr_t i = 0; i < THREADS; i++)
		if (pthread_create(&t[i], NULL, thread, (void *)i))
			return 1;
	for (int i = 0; i < THREADS; i++) {
		pthread_join(t[i], &r);
		bad[0] |= r != NULL;
	}
	bad[0] |= wrong != 0;
	fill(&junk, 201);
	fill(&set, 98);
	sigaction(SIGUSR1, &sa, NULL);
	for (int i = 0; i < 200; i++) {
		fill(&in, i);
		change = i & 1;
		call(&in, &out, &c, SYS_tkill, syscall(SYS_gettid), SIGUSR1, 0);
		bad[1] += !same(&out, change ? &set : &in);
		// The same registers again, with nothing in between.
		call(&out, &in, &c, SYS_getppid, 0, 0, 0);
		bad[1] += !same(&out, &in);
	}
	fflush(stdout);
	for (int i = 0; i < 50; i++) {
		fill(&in, i);
		p = call(&in, &out, &c, SYS_fork, 0, 0, 0);
		if (!p)
			_exit(!same(&in, &out));
		bad[2] += p < 0 || !same(&in, &out) || waitpid(p, &st, 0) != p || st;
	}
	for (int i = 0; i < 20; i++) {
		fill(&in, i);
		bad[3] += traced(&in);
		bad[5] += skipped(&in);
	}
	fill(&in, 3);
	p = fork();
	if (!p) {
		call(&in, &out, &c, SYS_execve, (long)args[0], (long)args, 0);
		_exit(2);
	}
	bad[4] = p < 0 || waitpid(p, &st, 0) != p || st;
	printf("podos-boot: fpregs: %ld rounds of %d threads, %ld with registers of another; faults: threads %d, "
	       "signals %d, fork %d, debugger %d, skipped fault %d, exec %d\n",
	       rounds, THREADS, wrong, bad[0], bad[1], bad[2], bad[3], bad[5], bad[4]);
	return bad[0] || bad[1] || bad[2] || bad[3] || bad[4] || bad[5];
}
#else
int fpregs_exec(void) { return 0; }
int fpregs_check(void) { return 0; }
#endif
