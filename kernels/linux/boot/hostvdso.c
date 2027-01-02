// SPDX-License-Identifier: 0BSD
// "hostvdso STRICT" of the UML boot check (init.c, T-060): what guest code
// reaches of the host vDSO that the vDSO of a UML guest calls (patch
// linux-7.4/0023 for uml-smp, 0041 for uml). It runs in a child, so that
// a dead stub fails the check and not init.
//
// The guest finds the host function through its own vvar pages: the
// arch data holds the address of a field of the stub data (below the stub
// code page plus one page), and that field holds the host function (0:
// none). Then:
//  - clock_gettime(CLOCK_PROCESS_CPUTIME_ID) through the host function:
//    the host vDSO has no such clock and makes the system call. UML must
//    trap it (the result is the guest CPU time of the process); on the
//    host the seccomp filter of the stub would kill the stub.
//  - a bad pointer to the host function gives the guest SIGSEGV.
//  - STRICT 1: the pages from 1 MiB below the host function to the stub
//    code page, 64 MiB at most. Each readable page must lie within 64 KiB of the host
//    function (the host [vvar] and [vdso]); a readable page elsewhere
//    (the start stack of the stub) fails the check. A host [vvar] page
//    with no backing gives SIGBUS: the guest must get it with si_addr in
//    the page read, and the stub must live (patch 0042 for seccomp mode,
//    T-079; patch 0043 for the address in ptrace mode, T-080).
#include <fcntl.h>
#include <setjmp.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/auxv.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

typedef long (*host_fn)(long, struct timespec *);

static sigjmp_buf probe_env;
static volatile long n_bus;
static volatile uintptr_t bus_addr;

static void probe_sig(int sig, siginfo_t *si, void *uc)
{
	(void)uc;
	if (sig == SIGBUS) {
		n_bus++;
		bus_addr = (uintptr_t)si->si_addr;
	}
	siglongjmp(probe_env, sig);
}

// 1 when the 8 bytes at P can be read; *V gets them.
static int peek(uintptr_t p, uint64_t *v)
{
	if (sigsetjmp(probe_env, 1))
		return 0;
	*v = *(volatile uint64_t *)p;
	return 1;
}

// The field of the stub data that the arch data of the guest vvar names.
// Read [vvar] and [vdso] bounds from /proc/self/maps so a nearby stack page
// under ASLR is never scanned, and require the pointer to lie above [vdso]
// (in the stub data page, above TASK_SIZE).
static uintptr_t host_field(void)
{
	uintptr_t vdso = getauxval(AT_SYSINFO_EHDR), vdso_end = vdso + 4 * 4096;
	uintptr_t lo = 0, hi = 0, p;
	char line[256];
	FILE *f;
	uint64_t v, fval;

	if (!vdso)
		return 0;
	f = fopen("/proc/self/maps", "r");
	if (f) {
		while (fgets(line, sizeof(line), f)) {
			unsigned long a, b;
			size_t len = strlen(line);

			while (len && (line[len - 1] == '\n' || line[len - 1] == '\r'))
				line[--len] = '\0';
			if (len >= 7 && !strcmp(line + len - 7, " [vvar]") &&
			    sscanf(line, "%lx-%lx", &a, &b) == 2 && b <= vdso) {
				lo = a;
				hi = b;
			} else if (len >= 7 && !strcmp(line + len - 7, " [vdso]") &&
				   sscanf(line, "%lx-%lx", &a, &b) == 2 && a == vdso) {
				vdso_end = b;
			}
		}
		fclose(f);
	} else {
		// Fallback only when /proc is not mounted: the 4 vvar pages below vDSO.
		lo = vdso - 4 * 4096;
		hi = vdso;
	}
	if (!lo || lo >= hi)
		return 0;
	for (p = lo; p < hi; p += 8) {
		if (!peek(p, &v)) {
			p |= 4095;	// the page is not readable: the next page
			p -= 7;
			continue;
		}
		if (v >= vdso_end && v < 0x800000000000ULL && !(v & 7) && peek(v, &fval))
			return v;
	}
	return 0;
}

// The entry of the page in /proc/self/pagemap.
static unsigned long long page_entry(const void *p)
{
	unsigned long long e = 0;
	int fd = open("/proc/self/pagemap", O_RDONLY);

	if (fd < 0 || pread(fd, &e, sizeof(e), (uintptr_t)p / 4096 * 8) != sizeof(e))
		e = ~0ULL;
	close(fd);
	return e;
}

static int child(int strict)
{
	struct sigaction sa = {.sa_sigaction = probe_sig, .sa_flags = SA_SIGINFO};
	struct timespec h, s;
	uintptr_t field, fn, lo, hi, p, top;
	uint64_t v;
	long rc, n_near = 0, n_far = 0, n_bad_addr = 0, bus;
	int sig;

	sigaction(SIGSEGV, &sa, NULL);
	sigaction(SIGBUS, &sa, NULL);
	field = host_field();
	if (!field || !peek(field, &v)) {
		printf("podos-boot: hostvdso: no host clock field in the vvar of the guest\n");
		return 1;
	}
	fn = v;
	if (!fn) {
		printf("podos-boot: hostvdso: the stub gives no host function (the system call clock)\n");
		return 0;
	}
	// Once a call gave 0 and no time (T-092): look at many calls, and say if the
	// words of the caller are the old ones, and where they are.
	for (int i = 0; i < 1000; i++) {
		memset(&h, 0x5a, sizeof(h));
		rc = ((host_fn)fn)(CLOCK_PROCESS_CPUTIME_ID, &h);
		syscall(SYS_clock_gettime, CLOCK_PROCESS_CPUTIME_ID, &s);
		if (rc != 0 || s.tv_sec - h.tv_sec > 1 || h.tv_sec > s.tv_sec) {
			printf("podos-boot: hostvdso: CPUTIME through the host vDSO: call %d, rc %ld, %lld.%09ld s%s; "
			       "system call %lld.%09ld s; field %#lx fn %#lx; at %p, page %#llx\n", i, rc,
			       (long long)h.tv_sec, h.tv_nsec,
			       h.tv_sec == 0x5a5a5a5a5a5a5a5aLL ? " (nothing was written)" : "",
			       (long long)s.tv_sec, s.tv_nsec, (unsigned long)field, (unsigned long)fn,
			       (void *)&h, page_entry(&h));
			return 1;
		}
	}
	sig = sigsetjmp(probe_env, 1);
	if (!sig)
		((host_fn)fn)(CLOCK_MONOTONIC, (struct timespec *)8);
	if (sig != SIGSEGV) {
		printf("podos-boot: hostvdso: a bad pointer to the host vDSO gave signal %d, not SIGSEGV\n", sig);
		return 1;
	}
	if (!strict) {
		printf("podos-boot: hostvdso: the host vDSO system call is trapped (CPUTIME %lld.%09ld s), "
		       "a bad pointer gives SIGSEGV\n", (long long)h.tv_sec, h.tv_nsec);
		return 0;
	}
	// The stub code page is one page below the stub data page.
	top = (field & ~4095UL) - 4096;
	n_bus = 0;
	lo = (fn & ~4095UL) - (1UL << 20);
	// A host that refuses personality() gives the vDSO a random address up
	// to 16 GiB below the stub: 4 million faults take many minutes in
	// ptrace mode. Read 64 MiB here. host_maps_check of umlstubs.sh reads
	// the whole map of each stub on the host, and fails on each mapping
	// that is not on its list.
	if (top - lo > (64UL << 20))
		top = lo + (64UL << 20);
	for (p = lo; p < top; p += 4096) {
		bus = n_bus;
		bus_addr = 0;
		if (!peek(p, &v)) {
			// The guest must get the address that it read (T-080).
			if (n_bus != bus && bus_addr != p) {
				if (!n_bad_addr)
					printf("podos-boot: hostvdso: SIGBUS of a read at %#lx has si_addr %#lx\n",
					       (unsigned long)p, (unsigned long)bus_addr);
				n_bad_addr++;
			}
			continue;
		}
		hi = p > fn ? p - fn : fn - p;
		if (hi < (64UL << 10))
			n_near++;
		else
			n_far++;
	}
	printf("podos-boot: hostvdso: the host vDSO system call is trapped (CPUTIME %lld.%09ld s), "
	       "a bad pointer gives SIGSEGV; %ld pages read: %ld readable at the host vDSO, %ld elsewhere, "
	       "%ld give SIGBUS, %ld of them with a wrong si_addr\n", (long long)h.tv_sec, h.tv_nsec,
	       (long)((top - lo) / 4096), n_near, n_far, n_bus, n_bad_addr);
	return n_far || n_bad_addr ? 1 : 0;
}

// 0 when the host vDSO gives guest code no more than the clock.
int hostvdso_check(int strict)
{
	int st;
	pid_t c;

	fflush(stdout);
	c = fork();
	if (c < 0)
		return 1;
	if (c == 0)
		_exit(child(strict));
	if (waitpid(c, &st, 0) != c)
		return 1;
	if (!WIFEXITED(st)) {
		printf("podos-boot: hostvdso: the child died by signal %d (a dead stub?)\n",
		       WIFSIGNALED(st) ? WTERMSIG(st) : -1);
		return 1;
	}
	return WEXITSTATUS(st);
}
