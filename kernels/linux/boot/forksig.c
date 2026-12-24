// SPDX-License-Identifier: 0BSD
// "forksig S" of the UML boot check (init.c, T-112): for S seconds a process
// reads the clock all the time, and a timer signal interrupts it. When the
// signal comes inside the host vDSO of the stub, the handler forks. The child
// has a stub of its own, and returns from the handler to the same address:
// the host vDSO must be there too (patch linux-7.4/0057). With random
// addresses each such child died.
#define _GNU_SOURCE
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <time.h>
#include <ucontext.h>
#include <unistd.h>

#if defined(__x86_64__)
static volatile sig_atomic_t in_child;
static volatile int well, died;

static void again(void)
{
	struct itimerval t = {.it_value = {0, 1100}};

	setitimer(ITIMER_REAL, &t, NULL);
}

static void handler(int sig, siginfo_t *si, void *uc)
{
	// 16 is the instruction pointer (REG_RIP) in the registers of x86_64.
	unsigned long ip = ((ucontext_t *)uc)->uc_mcontext.gregs[16];
	pid_t c;
	int st;

	(void)sig;
	(void)si;
	// Above the end of the guest addresses is only the host vDSO.
	if (ip >= 0x7f8000000000UL) {
		c = fork();
		if (c == 0) {
			in_child = 1;
			return;
		}
		while (waitpid(c, &st, 0) < 0 && errno == EINTR)
			;
		if (c > 0 && st == 0)
			well++;
		else
			died++;
	}
	again();
}
#endif

int forksig_check(int secs)
{
#if defined(__x86_64__)
	struct sigaction sa = {.sa_sigaction = handler, .sa_flags = SA_SIGINFO}, old;
	struct itimerval off = {0};
	struct timespec t;
	time_t end;

	fflush(stdout);
	clock_gettime(CLOCK_MONOTONIC, &t);
	end = t.tv_sec + secs;
	sigaction(SIGALRM, &sa, &old);
	again();
	do {
		for (int k = 0; k < 500; k++)
			clock_gettime(CLOCK_MONOTONIC, &t);
		if (in_child)
			_exit(0);
	} while (t.tv_sec < end);
	setitimer(ITIMER_REAL, &off, NULL);
	sigaction(SIGALRM, &old, NULL);
	printf("podos-boot: forksig: %d forks inside the host clock function, %d children died\n", well + died, died);
	return died != 0;
#else
	(void)secs;
	return 0;
#endif
}
