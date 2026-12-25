// SPDX-License-Identifier: 0BSD
// Checks of a UML guest for programs with threads, and of what a program
// sees of a trap and of the CPU (init.c reads each line from /checks):
//
//   sidebyside N TENTHS  N threads that compute do at least TENTHS/10 times
//                        the work of one thread in the same time
//   threads S N          N threads (up to 48) map, write, check, protect,
//                        unmap, lock, fork and take signals for S seconds
//                        (umlstress.c)
//   scatter PAGES N      N threads that start one after the other, each with
//                        PAGES scattered pages of its own: past the mapping
//                        limit of the host, each page keeps its value
//   scatterm N PAGES T   scatter PAGES T in N processes, one after the other: a
//                        program gets its threads at the mapping limit
//   newthread N          N programs, each gives pages back at the moment when a
//                        second thread starts to compute: with
//                        uml_threads_test= the host then refuses the change of
//                        the mappings, and a page that went back must read 0
//   preempt S            two busy programs on CPU 0, one of them with two
//                        threads: each goes on, and init wakes up
//   forklimit N          forks until the host refuses, N rounds, then a fork
//                        must work again
//   trapnr               the SIGSYS handler of SECCOMP_RET_TRAP finds the
//                        number and the address of the call, at a busy place too
//   reap S LINE          LINE in a child, whose host processes the host ends:
//                        within S seconds init must get its exit status
//   cpuinfo              /proc/cpuinfo has the clock and the flags of the CPU
#define _GNU_SOURCE
#include <errno.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <ucontext.h>
#include <unistd.h>

#define PG 4096UL
#define MAXT 64

int stress_check(int secs, int n);	// umlstress.c
int umlhost_check(const char *line);	// umlhost.c

static long long now_us(void)
{
	struct timespec t;

	syscall(SYS_clock_gettime, CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000000LL + t.tv_nsec / 1000;
}

// ---- sidebyside -----------------------------------------------------------

static atomic_int go;

static void *compute(void *arg)
{
	volatile unsigned long x = 1;
	long n = *(long *)arg;

	while (!atomic_load(&go))
		sched_yield();
	for (long i = 0; i < n; i++)
		x = x * 6364136223846793005UL + 1;
	return NULL;
}

// The time in us that n threads need for work steps each.
static long long timed(int n, long work)
{
	pthread_t t[MAXT];
	long long t0;

	atomic_store(&go, 0);
	for (int i = 0; i < n; i++)
		if (pthread_create(&t[i], NULL, compute, &work) != 0)
			return -1;
	t0 = now_us();
	atomic_store(&go, 1);
	for (int i = 0; i < n; i++)
		pthread_join(t[i], NULL);
	return now_us() - t0;
}

static int sidebyside(int n, int tenths)
{
	long work = 1000000;
	long long one, all;
	int best = 0;

	if (n < 2 || n > MAXT)
		return 1;
	while ((one = timed(1, work)) >= 0 && one < 300000)
		work *= 2;
	// The best of three: another program of the host can take a CPU.
	for (int i = 0; i < 3 && one > 0; i++) {
		int r;

		one = timed(1, work);
		all = timed(n, work);
		if (one <= 0 || all <= 0)
			break;
		r = (int)(n * one * 10 / all);
		printf("podos-boot: sidebyside: one thread %lld ms, %d threads %lld ms: %d.%d times the work\n",
		       one / 1000, n, all / 1000, r / 10, r % 10);
		if (r > best)
			best = r;
	}
	return best < tenths;
}

// ---- scatter --------------------------------------------------------------

struct scatter {
	long id, pages;
	unsigned long wrong;
};

// Pages at every second place: the host needs one mapping for each.
static void *t_scatter(void *arg)
{
	struct scatter *s = arg;
	size_t len = s->pages * 2 * PG;
	char *p = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

	if (p == MAP_FAILED) {
		s->wrong = ~0UL;
		return NULL;
	}
	madvise(p, len, MADV_NOHUGEPAGE);
	for (int round = 0; round < 3; round++) {
		for (long i = 0; i < s->pages; i++)
			*(long *)(p + i * 2 * PG) = s->id << 32 | (i + round);
		// A part goes back to the kernel and is used again.
		madvise(p, len / 4 & ~(PG - 1), MADV_DONTNEED);
		for (long i = 0; i < s->pages; i++) {
			long v = *(long *)(p + i * 2 * PG);
			int gone = (size_t)(i * 2 * PG) < (len / 4 & ~(PG - 1));

			if (v != (gone ? 0 : s->id << 32 | (i + round)))
				s->wrong++;
		}
	}
	munmap(p, len);
	return NULL;
}

static int scatter(long pages, int n)
{
	struct scatter s[MAXT];
	pthread_t t[MAXT];
	unsigned long wrong = 0;
	long long t0 = now_us();

	if (n < 1 || n > MAXT)
		return 1;
	for (int i = 0; i < n; i++) {
		s[i] = (struct scatter){ .id = i + 1, .pages = pages };
		if (pthread_create(&t[i], NULL, t_scatter, &s[i]) != 0)
			return 1;
		usleep(20000);
	}
	for (int i = 0; i < n; i++) {
		pthread_join(t[i], NULL);
		wrong += s[i].wrong;
	}
	printf("podos-boot: scatter: %d threads, %ld pages each: %lld ms, %lu wrong pages\n", n, pages,
	       (now_us() - t0) / 1000, wrong);
	return wrong != 0;
}

static int scatterm(int procs, long pages, int n)
{
	int bad = 0, st;

	for (int i = 0; i < procs; i++) {
		pid_t p;

		fflush(stdout);
		p = fork();
		if (p == 0) {
			if (freopen("/dev/null", "w", stdout) == NULL)
				_exit(3);
			_exit(scatter(pages + i * 7, n));
		}
		st = -1;
		if (p > 0)
			waitpid(p, &st, 0);
		bad += st != 0;
	}
	printf("podos-boot: scatterm: %d processes with %d threads, %ld pages each: %d with a wrong page or a fault\n",
	       procs, n, pages, bad);
	return bad != 0;
}

// ---- newthread ------------------------------------------------------------

static void *t_late(void *arg)
{
	volatile unsigned long x = 1;

	usleep(*(int *)arg);
	while (!atomic_load(&go))
		x = x * 3 + 1;
	return NULL;
}

// Pages that are written, given back and read, for 60 ms. In this time a
// second thread takes the one host thread of the program.
static int newthread_one(int i)
{
	int wait = 5000 + i % 16 * 500, wrong = 0;
	long long end = now_us() + 60000;
	pthread_t t;
	long *p = mmap(NULL, 64 * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

	if (p == MAP_FAILED || madvise(p, 64 * PG, MADV_NOHUGEPAGE))
		return 2;
	atomic_store(&go, 0);
	if (pthread_create(&t, NULL, t_late, &wait))
		return 2;
	while (now_us() < end) {
		for (int k = 0; k < 64; k += 3)
			p[k * PG / 8] = 0x5a5a;
		madvise(p, 64 * PG, MADV_DONTNEED);
		for (int k = 0; k < 64; k += 3)
			wrong += p[k * PG / 8] != 0;
	}
	atomic_store(&go, 1);
	pthread_join(t, NULL);
	return wrong != 0;
}

static int newthread(int n)
{
	int wrong = 0, ended = 0, st;

	for (int i = 0; i < n; i++) {
		pid_t p;

		fflush(stdout);
		p = fork();
		if (p == 0)
			_exit(newthread_one(i));
		if (p < 0 || waitpid(p, &st, 0) != p)
			return 1;
		wrong += WIFEXITED(st) && WEXITSTATUS(st);
		ended += WIFSIGNALED(st);
	}
	printf("podos-boot: newthread: %d programs: %d read a page that had gone back, %d ended by a signal\n", n, wrong,
	       ended);
	return wrong != 0;
}

// ---- preempt --------------------------------------------------------------

static void *t_count(void *arg)
{
	atomic_long *c = arg;

	for (;;)
		atomic_fetch_add_explicit(c, 1, memory_order_relaxed);
	return NULL;
}

static int preempt(int secs)
{
	atomic_long *c = mmap(NULL, PG, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	pid_t p[2];
	int fail = 0;

	if (c == MAP_FAILED)
		return 1;
	for (int i = 0; i < 2; i++) {
		p[i] = fork();
		if (p[i] == 0) {
			cpu_set_t s;
			pthread_t t;

			CPU_ZERO(&s);
			CPU_SET(0, &s);
			sched_setaffinity(0, sizeof(s), &s);
			if (i == 1)
				pthread_create(&t, NULL, t_count, &c[16]);
			t_count(&c[i * 8]);
		}
	}
	sleep(secs);
	for (int i = 0; i < 2; i++) {
		kill(p[i], SIGKILL);
		waitpid(p[i], NULL, 0);
	}
	for (int i = 0; i < 3; i++)
		fail |= atomic_load(&c[i * 8]) == 0;
	printf("podos-boot: preempt: %d s on CPU 0: program 1 %ld, program 2 %ld and %ld steps\n", secs,
	       (long)c[0], (long)c[8], (long)c[16]);
	return fail;
}

// ---- forklimit ------------------------------------------------------------

static int forklimit(int n)
{
	int most = 0, refused = 0, st;
	pid_t p;

	for (int r = 0; r < n; r++) {
		int fds[2], k = 0;

		if (pipe(fds) != 0)
			return 1;
		while (k < 400) {
			char c;

			p = fork();
			if (p == 0) {
				close(fds[1]);
				_exit(read(fds[0], &c, 1) != 0);
			}
			if (p < 0) {
				refused++;
				break;
			}
			k++;
		}
		close(fds[0]);
		close(fds[1]);
		while (wait(NULL) > 0)
			;
		if (k > most)
			most = k;
	}
	p = fork();
	if (p == 0)
		_exit(7);
	st = 0;
	if (p > 0)
		waitpid(p, &st, 0);
	printf("podos-boot: forklimit: %d rounds, at most %d children, %d refused; a fork after it: %s\n", n, most,
	       refused, p > 0 && WIFEXITED(st) && WEXITSTATUS(st) == 7 ? "ok" : "bad");
	return !(p > 0 && WIFEXITED(st) && WEXITSTATUS(st) == 7);
}

// ---- trapnr ---------------------------------------------------------------

#if defined(__x86_64__)
#define ANSWER 4242
extern char trap_after[];
static volatile long trap_rax, trap_nr;
static void *volatile trap_addr;

static void on_sys(int sig, siginfo_t *si, void *ctx)
{
	ucontext_t *uc = ctx;

	(void)sig;
	trap_rax = uc->uc_mcontext.gregs[REG_RAX];
	trap_nr = si->si_syscall;
	trap_addr = si->si_call_addr;
	uc->uc_mcontext.gregs[REG_RAX] = ANSWER;
}

__attribute__((noinline)) static long trapped_call(void)
{
	long ret;

	asm volatile("syscall\n.globl trap_after\ntrap_after:" : "=a"(ret) : "0"((long)SYS_getppid) : "rcx", "r11", "memory");
	return ret;
}

static int trap_once(long warm)	// so many calls first: uml-inproc rewrites a busy place
{
	struct sock_filter f[] = {
		BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, nr)),
		BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, SYS_getppid, 0, 1),
		BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_TRAP),
		BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW),
	};
	struct sock_fprog prog = { sizeof(f) / sizeof(f[0]), f };
	int st = 0;

	fflush(stdout);
	pid_t p = fork();
	if (p == 0) {
		struct sigaction sa = { .sa_sigaction = on_sys, .sa_flags = SA_SIGINFO };
		long ret, ok;

		sigaction(SIGSYS, &sa, NULL);
		while (warm-- > 0)
			trapped_call();
		if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) || prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &prog))
			_exit(2);
		ret = trapped_call();
		ok = trap_rax == SYS_getppid && trap_nr == SYS_getppid && trap_addr == trap_after && ret == ANSWER;
		printf("podos-boot: trapnr: rax %ld, si_syscall %ld (want %d), address %p (want %p), result %ld\n", trap_rax,
		       trap_nr, SYS_getppid, trap_addr, (void *)trap_after, ret);
		fflush(stdout);
		_exit(!ok);
	}
	return p < 0 || waitpid(p, &st, 0) != p || st != 0;
}

static int trapnr(void)
{
	return trap_once(0) + trap_once(100000);
}
#else
static int trapnr(void)
{
	return 1;
}
#endif

// ---- cpuinfo --------------------------------------------------------------

static int cpuinfo(void)
{
	char line[8192];
	FILE *f = fopen("/proc/cpuinfo", "r");
	int cpus = 0, mhz = 0, flags = 0, uml = 0;
	double v;

	while (f && fgets(line, sizeof(line), f)) {
		cpus += strncmp(line, "processor\t", 10) == 0;
		if (sscanf(line, "cpu MHz : %lf", &v) == 1 && v > 100)
			mhz++;
		flags += strncmp(line, "flags\t", 6) == 0 && strstr(line, " fpu ") && strstr(line, " sse2 ");
		// systemd-detect-virt finds UML by this line.
		uml += strncmp(line, "vendor_id\t: User Mode Linux", 27) == 0;
	}
	if (f)
		fclose(f);
	printf("podos-boot: cpuinfo: %d CPUs, %d with a clock, %d with flags, %d with the vendor of UML\n", cpus, mhz,
	       flags, uml);
	return cpus != sysconf(_SC_NPROCESSORS_ONLN) || mhz != cpus || flags != cpus || uml != cpus;
}

int umlthreads_check(const char *line);

static int reap(int secs, const char *line)
{
	pid_t p;
	int st;

	fflush(stdout);
	p = fork();
	if (p == 0)
		_exit(umlthreads_check(line) != 0);
	printf("podos-boot: reap: started\n");
	fflush(stdout);
	for (int i = 0; p > 0 && i < secs * 10; i++) {
		if (waitpid(p, &st, WNOHANG) == p) {
			printf("podos-boot: reap: the child ended after %d ms, status %#x\n", i * 100, st);
			return 0;
		}
		usleep(100000);
	}
	printf("podos-boot: reap: no exit status after %d s\n", secs);
	return 1;
}

// 0 pass, 1 fail, -1 not a check of this file.
int umlthreads_check(const char *line)
{
	long a;
	int b, c, n = 0;

	if (sscanf(line, "reap %d %n", &b, &n) == 1 && n > 0)
		return reap(b, line + n);

	if (sscanf(line, "sidebyside %ld %d", &a, &b) == 2)
		return sidebyside(a, b);
	if (sscanf(line, "threads %ld %d", &a, &b) == 2)
		return stress_check(a, b);
	if (sscanf(line, "scatterm %d %ld %d", &c, &a, &b) == 3)
		return scatterm(c, a, b);
	if (sscanf(line, "scatter %ld %d", &a, &b) == 2)
		return scatter(a, b);
	if (sscanf(line, "newthread %d", &b) == 1)
		return newthread(b);
	if (sscanf(line, "preempt %d", &b) == 1)
		return preempt(b);
	if (sscanf(line, "forklimit %d", &b) == 1)
		return forklimit(b);
	if (strncmp(line, "trapnr", 6) == 0)
		return trapnr();
	if (strncmp(line, "cpuinfo", 7) == 0)
		return cpuinfo();
	return umlhost_check(line);
}
