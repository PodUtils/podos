// SPDX-License-Identifier: 0BSD
// "sigbus" of the UML boot check (init.c, T-080): a SIGBUS of guest code
// gets the fault address that the host gives. It runs in a child, so that
// a dead stub fails the check and not init.
//  - A read past the end of a truncated file mapping: the guest kernel
//    gives SIGBUS (BUS_ADRERR) with si_addr at the address read.
//  - An unaligned read with the alignment check flag (EFLAGS.AC): the
//    host gives the stub SIGBUS (BUS_ADRALN) with si_addr NULL, and UML
//    relays it (relay_signal()). Before patch 0043 the guest got the
//    address of an earlier fault.
//  - The same read in 8 processes for a second (patch 0076): the handler of the
//    stub starts with the flag of the guest code. An unaligned access of its own
//    then ends the stub. It has some paths that it seldom takes, such as the end
//    of a long wait for the kernel, so many processes share the CPUs here.
// hostvdso.c checks a SIGBUS that the host gives for a host [vvar] page.
#include <fcntl.h>
#include <setjmp.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define AC_FLAG 0x40000UL

static sigjmp_buf bus_env;
static volatile int bus_sig, bus_code;
static void *volatile bus_addr;

static void bus_handler(int sig, siginfo_t *si, void *uc)
{
	(void)uc;
#if defined(__x86_64__)
	// The handler can run with the flag set: clear it first.
	__asm__ volatile("pushfq; andq %0, (%%rsp); popfq" : : "i"(~AC_FLAG) : "memory", "cc");
#endif
	bus_sig = sig;
	bus_code = si->si_code;
	bus_addr = si->si_addr;
	siglongjmp(bus_env, 1);
}

// 0 when the read of the page past the end gives SIGBUS at that address.
static int truncated_map(void)
{
	char path[] = "/sigbus-XXXXXX";
	volatile char *p, *want;
	long pg = sysconf(_SC_PAGESIZE);
	int fd = mkstemp(path);

	if (fd < 0 || ftruncate(fd, 2 * pg) != 0) {
		printf("podos-boot: sigbus: no file for the mapping\n");
		return 1;
	}
	unlink(path);
	p = mmap(NULL, 2 * pg, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	if (p == MAP_FAILED || ftruncate(fd, pg) != 0) {
		printf("podos-boot: sigbus: no file mapping\n");
		return 1;
	}
	p[0] = 1;
	want = p + pg + 24;
	bus_sig = 0;
	if (!sigsetjmp(bus_env, 1))
		(void)*want;
	munmap((void *)p, 2 * pg);
	close(fd);
	if (bus_sig != SIGBUS || bus_code != BUS_ADRERR || bus_addr != (void *)want) {
		printf("podos-boot: sigbus: a read past the end of a file mapping gave signal %d code %d at %p, "
		       "not SIGBUS code %d at %p\n", bus_sig, bus_code, bus_addr, BUS_ADRERR, (void *)want);
		return 1;
	}
	return 0;
}

// 0 when an unaligned read with EFLAGS.AC gives SIGBUS with si_addr NULL;
// 2 when the flag gives no SIGBUS (no alignment check on this CPU).
static int alignment_check(void)
{
#if !defined(__x86_64__)
	// init.c is built for each target; only x86 has EFLAGS.AC.
	return 2;
#else
	static char buf[16] __attribute__((aligned(16)));
	uint32_t v;

	bus_sig = 0;
	if (!sigsetjmp(bus_env, 1)) {
		__asm__ volatile("pushfq; orq %2, (%%rsp); popfq\n\t"
				 "movl 1(%1), %0\n\t"
				 "pushfq; andq %3, (%%rsp); popfq"
				 : "=r"(v)
				 : "r"(buf), "i"(AC_FLAG), "i"(~AC_FLAG)
				 : "memory", "cc");
		(void)v;
		return 2;
	}
	if (bus_sig != SIGBUS || bus_code != BUS_ADRALN || bus_addr != NULL) {
		printf("podos-boot: sigbus: an unaligned read with the alignment check gave signal %d code %d at %p, "
		       "not SIGBUS code %d at (nil)\n", bus_sig, bus_code, bus_addr, BUS_ADRALN);
		return 1;
	}
	return 0;
#endif
}

static void handlers(void)
{
	struct sigaction sa = {.sa_sigaction = bus_handler, .sa_flags = SA_SIGINFO};

	sigaction(SIGBUS, &sa, NULL);
	sigaction(SIGSEGV, &sa, NULL);
}

static int child(void)
{
	int ac;

	handlers();
	if (truncated_map())
		return 1;
	ac = alignment_check();
	if (ac == 1)
		return 1;
	printf("podos-boot: sigbus: a read past the end of a file mapping gives SIGBUS at the address read; "
	       "%s\n", ac ? "no alignment check on this CPU" :
			    "an unaligned read with the alignment check gives SIGBUS at (nil)");
	return 0;
}

// 0 when 8 processes live through a second of unaligned reads.
static int alignment_load(void)
{
	int st, dead = 0, wrong = 0;

	for (int i = 0; i < 8; i++) {
		pid_t c = fork();

		if (c < 0)
			return 1;
		if (c == 0) {
			handlers();
			for (time_t end = time(NULL) + 2; time(NULL) < end;)
				for (int k = 0; k < 100; k++)
					if (alignment_check() == 1)
						_exit(1);
			_exit(0);
		}
	}
	while (wait(&st) > 0) {
		dead += WIFSIGNALED(st);
		wrong += WIFEXITED(st) && WEXITSTATUS(st);
	}
	if (dead || wrong)
		printf("podos-boot: sigbus: of 8 processes with unaligned reads %d died by a signal, %d got a wrong one\n",
		       dead, wrong);
	return dead || wrong;
}

// 0 when each SIGBUS of the guest has the fault address of the host.
int sigbus_check(void)
{
	int st;
	pid_t c;

	fflush(stdout);
	c = fork();
	if (c < 0)
		return 1;
	if (c == 0) {
		st = child();
		fflush(stdout);
		_exit(st);
	}
	if (waitpid(c, &st, 0) != c)
		return 1;
	if (!WIFEXITED(st)) {
		printf("podos-boot: sigbus: the child died by signal %d (a dead stub?)\n",
		       WIFSIGNALED(st) ? WTERMSIG(st) : -1);
		return 1;
	}
	return WEXITSTATUS(st) || alignment_load();
}
