// SPDX-License-Identifier: 0BSD
// Two checks of the UML boot check (init.c) for faults of Linux 7.4:
//  - "nxjump": a jump to a page without exec permission gives SIGSEGV
//    (SEGV_ACCERR) at that page. Linux 7.4 maps such a page without exec
//    permission on the host, and its fault handler did not look at the
//    exec permission: the process took the same fault for ever (patch
//    linux-7.4/0053).
//  - "pgtables N": after N processes ended, the kernel still counts the
//    page tables of the live ones. pgd_alloc() of UML in Linux 7.4 did not
//    count the page that pgd_free() took off (patch linux-7.4/0052).
#include <setjmp.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

#if defined(__x86_64__)
static sigjmp_buf env;
static volatile int got_code;
static void *volatile got_addr;

static void handler(int sig, siginfo_t *si, void *uc)
{
	(void)sig;
	(void)uc;
	got_code = si->si_code;
	got_addr = si->si_addr;
	siglongjmp(env, 1);
}

// 1 when the call of the code at p returns, 0 when it gives SIGSEGV.
static int call(void *p)
{
	got_code = 0;
	got_addr = NULL;
	if (sigsetjmp(env, 1))
		return 0;
	((void (*)(void))p)();
	return 1;
}

static int child(void)
{
	struct sigaction sa = {.sa_sigaction = handler, .sa_flags = SA_SIGINFO};
	long pg = sysconf(_SC_PAGESIZE);
	unsigned char *p = mmap(NULL, pg, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

	if (p == MAP_FAILED)
		return 1;
	sigaction(SIGSEGV, &sa, NULL);
	alarm(10);	// a fault loop ends here
	p[0] = 0xc3;	// ret
	// The second round: the host mapping had exec permission before.
	for (int i = 0; i < 2; i++) {
		if (call(p) || got_code != SEGV_ACCERR || got_addr != p) {
			printf("podos-boot: nxjump: a jump to a page without exec permission (round %d): "
			       "code %d at %p, not SIGSEGV code %d at %p\n", i, got_code, got_addr, SEGV_ACCERR, (void *)p);
			return 1;
		}
		if (mprotect(p, pg, PROT_READ | PROT_EXEC) != 0 || !call(p)) {
			printf("podos-boot: nxjump: the page does not run after mprotect(PROT_EXEC)\n");
			return 1;
		}
		if (mprotect(p, pg, PROT_READ | PROT_WRITE) != 0)
			return 1;
	}
	printf("podos-boot: nxjump: a jump to a page without exec permission gives SIGSEGV\n");
	return 0;
}
#endif

int nxjump_check(void)
{
#if defined(__x86_64__)
	int st;
	pid_t c;

	fflush(stdout);
	c = fork();
	if (c == 0) {
		st = child();
		fflush(stdout);
		_exit(st);
	}
	if (c < 0 || waitpid(c, &st, 0) != c)
		return 1;
	if (WIFSIGNALED(st))
		printf("podos-boot: nxjump: the child ended by signal %d%s\n", WTERMSIG(st),
		       WTERMSIG(st) == SIGALRM ? " (a fault loop)" : "");
	return !WIFEXITED(st) || WEXITSTATUS(st);
#else
	return 0;
#endif
}

// nr_page_table_pages of /proc/vmstat, after the kernel added up the
// counts of each CPU; -1 when there is none or when a count is below zero.
// A kernel for one CPU has no stat_refresh and needs none.
static long pagetables(void)
{
	char line[128];
	long n = -1;
	int fd = open("/proc/sys/vm/stat_refresh", O_WRONLY | O_CLOEXEC);
	FILE *f;

	if (fd >= 0) {
		// The kernel refuses this when a count is below zero.
		if (write(fd, "1", 1) < 0) {
			printf("podos-boot: pgtables: stat_refresh: a count is below zero\n");
			close(fd);
			return -1;
		}
		close(fd);
	}
	f = fopen("/proc/vmstat", "r");
	while (f && fgets(line, sizeof(line), f))
		if (sscanf(line, "nr_page_table_pages %ld", &n) == 1)
			break;
	if (f)
		fclose(f);
	return n;
}

int pgtables_check(int n)
{
	long before = pagetables(), after;

	fflush(stdout);
	for (int i = 0; i < n; i++) {
		pid_t c = fork();

		if (c == 0)
			_exit(0);
		if (c < 0 || waitpid(c, NULL, 0) != c)
			return 1;
	}
	after = pagetables();
	printf("podos-boot: pgtables: %ld pages, %ld after %d processes ended\n", before, after, n);
	// This process has a table of each level.
	return before < 0 || after < 4;
}
