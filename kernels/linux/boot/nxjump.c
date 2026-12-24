// SPDX-License-Identifier: 0BSD
// Three checks of the UML boot check (init.c), the first two for faults of
// Linux 7.4:
//  - "nxjump": a jump to a page without exec permission gives SIGSEGV
//    (SEGV_ACCERR) at that page. Linux 7.4 maps such a page without exec
//    permission on the host, and its fault handler did not look at the
//    exec permission: the process took the same fault for ever (patch
//    linux-7.4/0053). The page is private, shared or that of a memfd.
//    "nxjump limit": the same in a program under a memory limit, whose private
//    memory uml-inproc has in its page tables, and the heap (inproc/0128).
//  - "pgtables N": after N processes ended, the kernel still counts the
//    page tables of the live ones. pgd_alloc() of UML in Linux 7.4 did not
//    count the page that pgd_free() took off (patch linux-7.4/0052).
//  - "badexec MS": execve() of a file with no known format fails after the
//    kernel made an MM with a stub for it. That stub goes to the pool and
//    ran nothing. Then 10 processes live at once for MS ms, more than the
//    pool holds, and this prints the "idle" line: host_maps_check of
//    umlstubs.sh must find no start stack of the host in their stubs
//    (patch linux-7.4/0055).
#define _GNU_SOURCE
#include <errno.h>
#include <setjmp.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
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

static int jumps(const char *kind, unsigned char *p, long pg)
{
	struct sigaction sa = {.sa_sigaction = handler, .sa_flags = SA_SIGINFO};

	if (p == MAP_FAILED)
		return 1;
	sigaction(SIGSEGV, &sa, NULL);
	alarm(10);	// a fault loop ends here
	p[0] = 0xc3;	// ret
	// The second round: the host mapping had exec permission before.
	for (int i = 0; i < 2; i++) {
		if (call(p) || got_code != SEGV_ACCERR || got_addr != p) {
			printf("podos-boot: nxjump: a jump to a %s page without exec permission (round %d): "
			       "code %d at %p, not SIGSEGV code %d at %p\n", kind, i, got_code, got_addr, SEGV_ACCERR, (void *)p);
			return 1;
		}
		if (mprotect(p, pg, PROT_READ | PROT_EXEC) != 0 || !call(p)) {
			printf("podos-boot: nxjump: the page does not run after mprotect(PROT_EXEC)\n");
			return 1;
		}
		if (mprotect(p, pg, PROT_READ | PROT_WRITE) != 0)
			return 1;
	}
	return 0;
}

static int child(int heap)
{
	long pg = sysconf(_SC_PAGESIZE);
	int rw = PROT_READ | PROT_WRITE, fd = memfd_create("nxjump", 0);
	unsigned long top = heap ? (unsigned long)syscall(SYS_brk, 0) : 0;

	if (heap && (unsigned long)syscall(SYS_brk, top + 2 * pg) != top + 2 * pg)
		return 1;

	if (jumps("private", mmap(NULL, pg, rw, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0), pg) ||
	    jumps("shared", mmap(NULL, pg, rw, MAP_SHARED | MAP_ANONYMOUS, -1, 0), pg) ||
	    ftruncate(fd, pg) || jumps("memfd", mmap(NULL, pg, rw, MAP_SHARED, fd, 0), pg) ||
	    (heap && jumps("heap", (unsigned char *)((top + pg - 1) & -pg), pg)))
		return 1;
	printf("podos-boot: nxjump%s: a jump to a page without exec permission gives SIGSEGV\n", heap ? " limit" : "");
	return 0;
}

static int write_to(const char *path, const char *what)
{
	int f = open(path, O_WRONLY | O_CLOEXEC), r = f < 0 || write(f, what, strlen(what)) < 0;

	if (f >= 0)
		close(f);
	return r;
}

// A program looks for a memory limit when it starts: so a limit, then an exec.
static int limited(void)
{
	mkdir("/nxjump", 0755);
	if (mount("cg", "/nxjump", "cgroup2", 0, NULL) || write_to("/nxjump/cgroup.subtree_control", "+memory") ||
	    (mkdir("/nxjump/one", 0755) && errno != EEXIST) || write_to("/nxjump/one/memory.max", "64M") ||
	    write_to("/nxjump/one/cgroup.procs", "0")) {
		printf("podos-boot: nxjump limit: no memory limit: %s\n", strerror(errno));
		return 1;
	}
	fflush(stdout);
	execl("/proc/self/exe", "init", "-nxjump", NULL);
	return 1;
}
#endif

// "/init -nxjump", after an exec under a memory limit
int nxjump_exec(void)
{
#if defined(__x86_64__)
	int st = child(1);

	fflush(stdout);
	return st;
#else
	return 0;
#endif
}

static int run(int limit)
{
#if defined(__x86_64__)
	int st;
	pid_t c;

	fflush(stdout);
	c = fork();
	if (c == 0) {
		st = limit ? limited() : child(0);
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
	return limit < 0;
#endif
}

int nxjump_check(void) { return run(0); }
int nxlimit_check(void) { return run(1); }

// nr_page_table_pages of /proc/vmstat, after the kernel added up the
// counts of each CPU; -1 when there is none. A count below zero reads as 0
// here. A kernel for SMP then also writes "vmstat_refresh: NAME -N" to its
// log for the write below, and check.sh fails on that line. A kernel for
// one CPU has no stat_refresh and needs none.
static long pagetables(void)
{
	char line[128];
	long n = -1;
	int fd = open("/proc/sys/vm/stat_refresh", O_WRONLY | O_CLOEXEC);
	FILE *f;

	if (fd >= 0) {
		if (write(fd, "1", 1) < 0) {
			printf("podos-boot: pgtables: cannot write stat_refresh\n");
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

int badexec_check(int ms)
{
	static const char path[] = "/badexec";
	char *argv[] = {(char *)path, NULL};
	int st, bad = 0, fds[2], ready[2], fd = open(path, O_CREAT | O_WRONLY | O_CLOEXEC, 0755);

	if (fd < 0 || write(fd, "no format\n", 10) != 10 || fchmod(fd, 0755) != 0 || close(fd) != 0 || pipe(fds) != 0 ||
	    pipe(ready) != 0)
		return 1;
	for (int i = 0; i < 4; i++) {
		execve(path, argv, NULL);
		if (errno != ENOEXEC) {
			printf("podos-boot: badexec: execve: %s, not ENOEXEC\n", strerror(errno));
			return 1;
		}
	}
	for (int i = 0; i < 10; i++) {
		pid_t c = fork();

		if (c == 0) {
			char b;

			close(fds[1]);
			// The clock of this stub: the vDSO between two system calls.
			for (int k = 0; k < 1000; k++) {
				struct timespec t[3];

				syscall(SYS_clock_gettime, CLOCK_MONOTONIC, &t[0]);
				clock_gettime(CLOCK_MONOTONIC, &t[1]);
				syscall(SYS_clock_gettime, CLOCK_MONOTONIC, &t[2]);
				for (int m = 0; m < 2; m++)
					if (t[m].tv_sec > t[m + 1].tv_sec ||
					    (t[m].tv_sec == t[m + 1].tv_sec && t[m].tv_nsec > t[m + 1].tv_nsec))
						_exit(2);
			}
			if (write(ready[1], "r", 1) != 1)
				_exit(2);
			close(ready[1]);
			_exit(read(fds[0], &b, 1) != 0);
		}
		if (c < 0)
			return 1;
	}
	// The host looks at the stubs when each process sleeps.
	close(ready[1]);
	for (char b; read(ready[0], &b, 1) == 1;)
		;
	close(ready[0]);
	usleep(200000);
	printf("podos-boot: idle %d ms, after 4 failed execve() calls, with 10 processes\n", ms);
	fflush(stdout);
	usleep(ms * 1000);
	close(fds[0]);
	close(fds[1]);
	while (wait(&st) > 0)
		if (WIFSIGNALED(st) || WEXITSTATUS(st) == 2)
			bad++;
	unlink(path);
	if (bad)
		printf("podos-boot: badexec: %d of 10 processes died or read a clock that is not between two system calls\n", bad);
	return bad != 0;
}
