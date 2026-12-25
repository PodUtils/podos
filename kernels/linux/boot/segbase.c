// SPDX-License-Identifier: 0BSD
// The check "segbase" (init.c), x86_64: arch_prctl() with ARCH_SET_GS,
// ARCH_GET_GS and a bad ARCH_SET_FS answers as a native kernel does, and the
// base that it sets is the base that a %gs access uses: in the same thread,
// over a fork, in two threads with a base each, and after an exec, which
// clears it. Wine, Firefox and some JIT compilers set %gs. First, 40 programs
// set the first base of their process in 4 threads at the same moment.
//
// The check "gsinsn", for uml-inproc: programs change %gs with an instruction, and
// the kernel does not hear of it. Their next system calls work all the same (patch
// inproc/0148). It once ended the machine.
#include <errno.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <unistd.h>
#include "kcheck.h"

#ifdef __x86_64__
#include <asm/prctl.h>

static int bad;

static long set(int code, unsigned long v) { return syscall(SYS_arch_prctl, code, v) ? errno : 0; }

static unsigned long get(void)
{
	unsigned long v = 0x5a5a;

	if (syscall(SYS_arch_prctl, ARCH_GET_GS, &v) != 0)
		return ~0UL;
	return v;
}

static uint64_t load(void)
{
	uint64_t v;

	__asm__ volatile("movq %%gs:0, %0" : "=r"(v));
	return v;
}

static void want(const char *what, unsigned long got, unsigned long w)
{
	if (got == w)
		return;
	printf("podos-boot: segbase: %s: %#lx, not %#lx\n", what, got, w);
	bad = 1;
}

static void *thread(void *arg)
{
	uint64_t cell[2] = {(uintptr_t)arg, 0};
	long miss = 0;

	if (set(ARCH_SET_GS, (unsigned long)cell) != 0)
		return (void *)1;
	for (int i = 0; i < 2000; i++) {
		if (load() != cell[0] || get() != (unsigned long)cell)
			miss++;
		sched_yield();
	}
	return (void *)miss;
}

static pthread_barrier_t gate;
static void *first(void *arg)
{
	uint64_t cell[2] = {(uintptr_t)arg, 0};
	long miss = 0;

	pthread_barrier_wait(&gate);
	if (set(ARCH_SET_GS, (unsigned long)cell) != 0)
		return (void *)1;
	for (int i = 0; i < 300; i++)
		miss += syscall(SYS_gettid) <= 0 || load() != cell[0];
	return (void *)miss;
}

static int first_bases(void)
{
	int st = 0, failed = 0;

	for (int n = 0; n < 40; n++) {
		pid_t p = fork();

		if (p == 0) {
			pthread_t t[4];
			void *r;
			long miss = 0;

			pthread_barrier_init(&gate, NULL, 4);
			for (long i = 0; i < 4; i++)
				if (pthread_create(&t[i], NULL, first, (void *)(i + 1)) != 0)
					_exit(2);
			for (int i = 0; i < 4; i++) {
				pthread_join(t[i], &r);
				miss += (long)r;
			}
			_exit(miss != 0);
		}
		failed += p < 0 || waitpid(p, &st, 0) != p || st != 0;
	}
	return failed;
}

// "/init -gsbase", after an exec: 0 when the base is 0.
int segbase_exec(void) { return get() != 0; }

int segbase_check(void)
{
	static uint64_t cell[2] = {0x1122334455667788, 0};
	// The last one is a user address when the CPU has 5-level page tables.
	static const unsigned long wrong[] = {1UL << 56, 0xffff800000000000, ~0UL, 1UL << 47};
	void *high = mmap((void *)(1UL << 50), 4096, PROT_READ, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	unsigned int n = high != MAP_FAILED && (unsigned long)high >> 47 ? 3 : 4;
	pthread_t t[2];
	void *r[2];
	int st = 0;
	pid_t p;

	bad = 0;
	if (high != MAP_FAILED)
		munmap(high, 4096);
	want("programs of 4 threads that lost a base", first_bases(), 0);
	want("ARCH_SET_GS of 0", set(ARCH_SET_GS, 0), 0);
	want("ARCH_GET_GS after 0", get(), 0);
	want("ARCH_SET_GS of an address", set(ARCH_SET_GS, (unsigned long)cell), 0);
	want("ARCH_GET_GS after an address", get(), (unsigned long)cell);
	want("a load from %gs:0", load(), cell[0]);
	for (unsigned int i = 0; i < n; i++) {
		want("ARCH_SET_GS of a kernel address", set(ARCH_SET_GS, wrong[i]), EPERM);
		want("ARCH_GET_GS after a kernel address", get(), (unsigned long)cell);
		want("ARCH_SET_FS of a kernel address", set(ARCH_SET_FS, wrong[i]), EPERM);
	}
	want("a load after the refused calls", load(), cell[0]);
	want("ARCH_GET_GS to a bad pointer", set(ARCH_GET_GS, 8), EFAULT);
	want("an unknown code", set(0x1fff, 0), EINVAL);

	p = fork();
	if (p == 0)
		_exit(get() == (unsigned long)cell && load() == cell[0] ? 0 : 1);
	want("a child of fork", p < 0 || waitpid(p, &st, 0) != p ? -1 : st, 0);
	p = fork();
	if (p == 0) {
		execl("/proc/self/exe", "init", "-gsbase", NULL);
		_exit(2);
	}
	want("a program after exec", p < 0 || waitpid(p, &st, 0) != p ? -1 : st, 0);

	for (long i = 0; i < 2; i++)
		if (pthread_create(&t[i], NULL, thread, (void *)(i + 7)) != 0)
			return 1;
	for (int i = 0; i < 2; i++) {
		pthread_join(t[i], &r[i]);
		want("wrong reads in a thread", (unsigned long)r[i], 0);
	}
	want("ARCH_GET_GS after the threads", get(), (unsigned long)cell);
	set(ARCH_SET_GS, 0);
	if (!bad)
		printf("podos-boot: segbase: ARCH_SET_GS and ARCH_GET_GS as on a native kernel\n");
	return bad;
}

// "mov $0, %gs" sets the base to 0 on an Intel CPU and on AMD from Zen 2 on (Zen 2 has no
// CPUID bit for it). An older AMD CPU keeps the base. The kernel must say what the CPU
// did. Between the two instructions a signal can come, and then the program reads the
// base of the kernel: so one right answer of 20 is enough.
static int same_base(void *base)
{
	uint64_t now = 1, after = 0;

	for (int i = 0; i < 20 && now != after; i++) {
		set(ARCH_SET_GS, (unsigned long)base);
		__asm__ volatile("mov %1, %%gs\nrdgsbase %0" : "=r"(now) : "r"(0));
		after = get();
	}
	printf("podos-boot: gsinsn: mov $0, %%gs: this CPU %s the base\n", now == (unsigned long)base ? "keeps" : now ? "changes" : "clears");
	fflush(stdout);
	return now == after;
}

static void no_instruction(int sig) { _exit(sig == SIGILL ? 77 : 1); }
static void nothing(int sig) { (void)sig; }

int gsinsn_check(void)
{
	static const char *const what[] = {"mov $0, %gs", "wrgsbase with an address that is not mapped", "mov $0, %gs after ARCH_SET_GS"};
	int st[3];

	fflush(stdout);
	for (int k = 0; k < 3; k++) {
		pid_t p = fork();

		if (p == 0) {
			uint64_t base = 0x5000;
			long n = 0;

			// timers: a kick of the host comes together with the fault of the first instruction
			struct itimerval often = {{0, 100}, {0, 100}};

			signal(SIGILL, no_instruction);
			signal(SIGALRM, nothing);
			setitimer(ITIMER_REAL, &often, NULL);
			for (int i = 0; i < 100000; i++)	// a busy place gets the fast way into the kernel
				n += syscall(SYS_getppid) > 0;
			for (int i = 0; i < 100000; i++) {
				if (k == 2)
					set(ARCH_SET_GS, (unsigned long)&base);
				if (k != 1)
					__asm__ volatile("mov %0, %%gs" : : "r"(0));
				else
					__asm__ volatile("wrgsbase %0" : : "r"(base));
				n += syscall(SYS_getppid) > 0;
				n += syscall(SYS_getppid) > 0;
			}
			if (k == 1)
				__asm__ volatile("rdgsbase %0" : "=r"(base));
			if (k == 2 && !same_base(&base))
				_exit(3);
			_exit(n != 300000 || base != 0x5000);
		}
		if (p < 0 || waitpid(p, &st[k], 0) != p)
			st[k] = -1;
		if (st[k] != 0 && !(WIFEXITED(st[k]) && WEXITSTATUS(st[k]) == 77)) {
			printf("podos-boot: gsinsn: fail: %s: the program ended with %#x\n", what[k], st[k]);
			return 1;
		}
	}
	printf("podos-boot: gsinsn: system calls work after \"mov $0, %%gs\"%s\n", st[1] ? "; this CPU has no wrgsbase" : " and after wrgsbase");
	return 0;
}
#else
int segbase_exec(void) { return 0; }
int segbase_check(void) { return 0; }
int gsinsn_check(void) { return 0; }
#endif

#ifdef SEGBASE_MAIN
int main(int argc, char **argv)
{
	return argc > 1 ? segbase_exec() : segbase_check();
}
#endif
