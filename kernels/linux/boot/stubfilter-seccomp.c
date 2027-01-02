// SPDX-License-Identifier: 0BSD
// A host test of the seccomp filter of the UML stub in seccomp mode
// (patch linux-7.4/0039, T-068; clone(): 0067, hostdev=: 0068). check.sh cuts seccomp_filter_install()
// out of the patched stub_exe.c into ssf.inc; this program includes it.
//
//   stubfilter-seccomp
//
// Each case runs in a child that installs the filter and then makes one
// system call, from the stub code page (a copied syscall trampoline at
// STUB_ADDR) or from libc (a guest system call). The child records in a
// shared word that the call returned (allowed) or that its SIGSYS handler
// ran (trapped), and then stops with SIGILL. The parent checks that
// outcome, or that the child died of SIGSYS (killed). FD 3 is a memfd, as
// the memory file of the stub. Two more tables are for a stub
// with uml_threads=N (0078) and with hostdev=.
// Exit codes: 0 pass, 1 a case failed, 2 the test cannot run.
#define _GNU_SOURCE
#include <asm/prctl.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/audit.h>
#include <linux/filter.h>
#include <linux/futex.h>
#include <linux/seccomp.h>
#include <sched.h>
#include <signal.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

#if !defined(__x86_64__)
#error "stubfilter-seccomp.c: x86_64 only (the uml-smp targets)"
#endif

// What the filter code of stub_exe.c needs from the UML headers.
#undef __always_inline
#define __always_inline inline __attribute__((always_inline))
#define __BITS_PER_LONG 64
#define UM_SECCOMP_ARCH_NATIVE AUDIT_ARCH_X86_64
#define STUB_MMAP_NR __NR_mmap
#define STUB_MAX_FDS 4
#define STUB_PHYSMEM_FD 3
#define STUB_SOCK_FD 0
#define STUB_HOSTDEV_PHYSMEM_FD 1023
#define STUB_HOSTDEV_SOCK_FD 1022
#define STUB_THREAD_FLAGS 0x50f00
#define stub_syscall3(n, a, b, c) syscall((n), (a), (b), (c))
#include "ssf.inc"

// The stub page lies high, as in UML; the hi and lo words of an address
// both matter to the filter.
#define STUB_ADDR 0x7f0080000000UL
#define PG 4096L
#define BELOW_HI 0x100000000L      // hi word below that of the stub
#define BELOW_LO 0x7f0040000000L   // same hi word, lo word below
#define ABOVE_LO 0x7f0090000000L   // same hi word, lo word above
#define ABOVE_HI 0x7f0100000000L   // hi word above
#define CARRY 0x7efffffff000L      // + 0x80001000: a carry into the hi word

// long tramp(nr, a1, a2, a3, a4, a5): a raw syscall, copied to STUB_ADDR.
static const unsigned char tramp[] = {
	0x48, 0x89, 0xf8,             // mov %rdi,%rax
	0x48, 0x89, 0xf7,             // mov %rsi,%rdi
	0x48, 0x89, 0xd6,             // mov %rdx,%rsi
	0x48, 0x89, 0xca,             // mov %rcx,%rdx
	0x4d, 0x89, 0xc2,             // mov %r8,%r10
	0x4d, 0x89, 0xc8,             // mov %r9,%r8
	0x0f, 0x05,                   // syscall
	0xc3,                         // ret
};
typedef long (*tramp_fn)(long, long, long, long, long, long);
static tramp_fn stub;

// ANY: the filter does not kill the call (the call itself may crash).
enum { ALLOW, TRAP, KILL, ANY };
enum { FROM_LIBC, FROM_STUB };
enum { RAN = 1, TRAPPED = 2 };
struct tcase {
	const char *name;
	int from, expect;
	long nr, a[5];
};

// Arguments with run-time values.
#define WORD (-2L)    // the shared futex word
#define FSBASE (-3L)  // the FS base of the child
#define OTHERFD (-4L) // an FD of the memfd other than 3
static volatile int *shared;
static long fsbase;
static int otherfd;

#define MAPF (MAP_SHARED | MAP_FIXED)
static const struct tcase cases[] = {
	{ "mmap fd 3, hi word below", FROM_STUB, ALLOW, __NR_mmap, { BELOW_HI, PG, 3, MAPF, 3 } },
	{ "mmap fd 3, lo word below", FROM_STUB, ALLOW, __NR_mmap, { BELOW_LO, PG, 3, MAPF, 3 } },
	{ "mmap fd 3, end at the stub", FROM_STUB, ALLOW, __NR_mmap, { STUB_ADDR - PG, PG, 3, MAPF, 3 } },
	{ "mmap fd 3, carry, end at the stub", FROM_STUB, ALLOW, __NR_mmap, { CARRY, 0x80001000L, 3, MAPF, 3 } },
	{ "mmap fd 3, carry, over the stub", FROM_STUB, KILL, __NR_mmap, { CARRY, 0x80002000L, 3, MAPF, 3 } },
	{ "mmap fd 3, end in the stub", FROM_STUB, KILL, __NR_mmap, { STUB_ADDR - PG, 2 * PG, 3, MAPF, 3 } },
	{ "mmap fd 3, at the stub", FROM_STUB, KILL, __NR_mmap, { STUB_ADDR, PG, 3, MAPF, 3 } },
	{ "mmap fd 3, lo word above", FROM_STUB, KILL, __NR_mmap, { ABOVE_LO, PG, 3, MAPF, 3 } },
	{ "mmap fd 3, hi word above", FROM_STUB, KILL, __NR_mmap, { ABOVE_HI, PG, 3, MAPF, 3 } },
	{ "mmap fd 3, length wraps", FROM_STUB, KILL, __NR_mmap, { BELOW_HI, -BELOW_HI, 3, MAPF, 3 } },
	{ "mmap fd 3, private", FROM_STUB, KILL, __NR_mmap, { BELOW_HI, PG, 3, MAP_PRIVATE | MAP_FIXED, 3 } },
	{ "mmap fd 3, not fixed", FROM_STUB, KILL, __NR_mmap, { BELOW_HI, PG, 3, MAP_SHARED, 3 } },
	{ "mmap fd 3, flags hi word", FROM_STUB, KILL, __NR_mmap, { BELOW_HI, PG, 3, MAPF | (1L << 32), 3 } },
	{ "mmap another fd", FROM_STUB, KILL, __NR_mmap, { BELOW_HI, PG, 3, MAPF, OTHERFD } },
	{ "mmap from libc", FROM_LIBC, TRAP, __NR_mmap, { BELOW_HI, PG, 3, MAPF, 3 } },
	{ "munmap below the stub", FROM_STUB, ALLOW, __NR_munmap, { BELOW_HI, PG } },
	{ "munmap of all below the stub", FROM_STUB, ANY, __NR_munmap, { 0, STUB_ADDR } },
	{ "munmap of the stub page", FROM_STUB, KILL, __NR_munmap, { STUB_ADDR, PG } },
	{ "munmap into the stub", FROM_STUB, KILL, __NR_munmap, { STUB_ADDR - PG, 2 * PG } },
	{ "mprotect of the stub page", FROM_STUB, KILL, __NR_mprotect, { STUB_ADDR, PG, 7 } },
	{ "mprotect below the stub", FROM_STUB, KILL, __NR_mprotect, { BELOW_HI, PG, 3 } },
	{ "mremap", FROM_STUB, KILL, __NR_mremap, { BELOW_HI, PG, 2 * PG, MREMAP_MAYMOVE, 0 } },
	{ "remap_file_pages", FROM_STUB, KILL, __NR_remap_file_pages, { BELOW_HI, PG, 0, 7, 0 } },
	{ "futex wait", FROM_STUB, ALLOW, __NR_futex, { WORD, FUTEX_WAIT, 1, 0 } },
	{ "futex wake", FROM_STUB, ALLOW, __NR_futex, { WORD, FUTEX_WAKE, 1 } },
	{ "futex wake private", FROM_STUB, KILL, __NR_futex, { WORD, FUTEX_WAKE_PRIVATE, 1 } },
	{ "futex cmp_requeue", FROM_STUB, KILL, __NR_futex, { WORD, FUTEX_CMP_REQUEUE, 1, 0, WORD } },
	{ "futex lock_pi", FROM_STUB, KILL, __NR_futex, { WORD, FUTEX_LOCK_PI, 0, 0 } },
	{ "arch_prctl set fs", FROM_STUB, ALLOW, __NR_arch_prctl, { ARCH_SET_FS, FSBASE } },
	{ "arch_prctl set gs", FROM_STUB, ALLOW, __NR_arch_prctl, { ARCH_SET_GS, 0 } },
	{ "arch_prctl get fs", FROM_STUB, KILL, __NR_arch_prctl, { ARCH_GET_FS, WORD } },
	{ "arch_prctl set cpuid", FROM_STUB, KILL, __NR_arch_prctl, { ARCH_SET_CPUID, 0 } },
	{ "recvmsg on FD 0", FROM_STUB, ALLOW, __NR_recvmsg, { 0, 0, MSG_DONTWAIT } },
	{ "recvmsg on FD 1", FROM_STUB, KILL, __NR_recvmsg, { 1, 0, MSG_DONTWAIT } },
	{ "recvmsg on FD 1022", FROM_STUB, KILL, __NR_recvmsg, { 1022, 0, MSG_DONTWAIT } },
	{ "close", FROM_STUB, ALLOW, __NR_close, { 99 } },
	{ "mmap fd 3, populate", FROM_STUB, ALLOW, __NR_mmap, { BELOW_HI, PG, 3, MAPF | MAP_POPULATE, 3 } },
	{ "mmap fd 3, populate, at the stub", FROM_STUB, KILL, __NR_mmap, { STUB_ADDR, PG, 3, MAPF | MAP_POPULATE, 3 } },
	{ "mmap fd 3, locked", FROM_STUB, KILL, __NR_mmap, { BELOW_HI, PG, 3, MAPF | MAP_LOCKED, 3 } },
	{ "clone of a process", FROM_STUB, KILL, __NR_clone, { SIGCHLD, 0, 0, 0, 0 } },
	{ "clone of a thread with settid", FROM_STUB, KILL, __NR_clone, { STUB_THREAD_FLAGS | 0x100000, 0, WORD, 0, 0 } },
	{ "clone3", FROM_STUB, KILL, __NR_clone3, { 0, 0 } },
	{ "fork", FROM_STUB, KILL, __NR_fork, { 0 } },
	{ "clone of a thread, no uml_threads=", FROM_STUB, KILL, __NR_clone, { STUB_THREAD_FLAGS, 0, 0, 0, 0 } },
	{ "sigprocmask set, no uml_threads=", FROM_STUB, KILL, __NR_rt_sigprocmask, { SIG_SETMASK, WORD, 0, 8 } },
	{ "sigprocmask block", FROM_STUB, KILL, __NR_rt_sigprocmask, { SIG_BLOCK, WORD, 0, 8 } },
	{ "sigaltstack, no uml_threads=", FROM_STUB, KILL, __NR_sigaltstack, { 0, 0 } },
	{ "sigaltstack with the old one", FROM_STUB, KILL, __NR_sigaltstack, { 0, WORD } },
	{ "ioctl", FROM_STUB, KILL, __NR_ioctl, { 3, 0, 0 } },
	{ "dup2", FROM_STUB, KILL, __NR_dup2, { 3, 99 } },
	{ "close_range", FROM_STUB, KILL, __NR_close_range, { 99, 99, 0 } },
	{ "pread64", FROM_STUB, KILL, __NR_pread64, { 3, WORD, 4, 0 } },
	{ "pwrite64", FROM_STUB, KILL, __NR_pwrite64, { 3, WORD, 4, 0 } },
	{ "rt_sigreturn", FROM_STUB, ANY, __NR_rt_sigreturn, { 0 } },
	{ "exit_group", FROM_STUB, KILL, __NR_exit_group, { 0 } },
	{ "getpid", FROM_STUB, KILL, __NR_getpid, { 0 } },
	{ "openat", FROM_STUB, KILL, __NR_openat, { AT_FDCWD, 0, 0 } },
	{ "seccomp", FROM_STUB, KILL, __NR_seccomp, { 0 } },
	{ "getpid from libc", FROM_LIBC, TRAP, __NR_getpid, { 0 } },
	{ "futex wake private from libc", FROM_LIBC, TRAP, __NR_futex, { WORD, FUTEX_WAKE_PRIVATE, 1 } },
};

// A stub with uml_threads=N: the forms of stub_clone_thread(), and no others.
static const struct tcase thread_cases[] = {
	{ "threads: clone of a thread of the stub", FROM_STUB, ANY, __NR_clone, { STUB_THREAD_FLAGS, 0, 0, 0, 0 } },
	{ "threads: clone of a process", FROM_STUB, KILL, __NR_clone, { SIGCHLD, 0, 0, 0, 0 } },
	{ "threads: clone of a thread with settid", FROM_STUB, KILL, __NR_clone, { STUB_THREAD_FLAGS | 0x100000, 0, WORD, 0, 0 } },
	{ "threads: sigprocmask set", FROM_STUB, ALLOW, __NR_rt_sigprocmask, { SIG_SETMASK, WORD, 0, 8 } },
	{ "threads: sigprocmask block", FROM_STUB, KILL, __NR_rt_sigprocmask, { SIG_BLOCK, WORD, 0, 8 } },
	{ "threads: sigaltstack", FROM_STUB, ALLOW, __NR_sigaltstack, { 0, 0 } },
	{ "threads: sigaltstack with the old one", FROM_STUB, KILL, __NR_sigaltstack, { 0, WORD } },
	{ "threads: ioctl", FROM_STUB, KILL, __NR_ioctl, { 3, 0, 0 } },
};

// A stub with hostdev=: its own FDs are 1022 and 1023, and the calls of
// hostdev_kern.c are open. The stub pages stay closed.
static const struct tcase hostdev_cases[] = {
	{ "hostdev: ioctl", FROM_STUB, ALLOW, __NR_ioctl, { 3, 0, 0 } },
	{ "hostdev: dup2", FROM_STUB, ALLOW, __NR_dup2, { 3, 99 } },
	{ "hostdev: close_range", FROM_STUB, ALLOW, __NR_close_range, { 99, 99, 0 } },
	{ "hostdev: pread64", FROM_STUB, ALLOW, __NR_pread64, { 3, WORD, 4, 0 } },
	{ "hostdev: pwrite64", FROM_STUB, ALLOW, __NR_pwrite64, { 3, WORD, 4, 0 } },
	{ "hostdev: mmap of a device", FROM_STUB, ALLOW, __NR_mmap, { BELOW_HI, PG, 3, MAPF, OTHERFD } },
	{ "hostdev: mmap of a device over the stub", FROM_STUB, KILL, __NR_mmap, { STUB_ADDR, PG, 3, MAPF, OTHERFD } },
	{ "hostdev: mmap of a device, private", FROM_STUB, KILL, __NR_mmap, { BELOW_HI, PG, 3, MAP_PRIVATE | MAP_FIXED, OTHERFD } },
	{ "hostdev: mprotect below the stub", FROM_STUB, ALLOW, __NR_mprotect, { BELOW_HI, PG, 3 } },
	{ "hostdev: mprotect of the stub page", FROM_STUB, KILL, __NR_mprotect, { STUB_ADDR, PG, 7 } },
	{ "hostdev: recvmsg on FD 1022", FROM_STUB, ALLOW, __NR_recvmsg, { 1022, 0, MSG_DONTWAIT } },
	{ "hostdev: recvmsg on FD 0", FROM_STUB, KILL, __NR_recvmsg, { 0, 0, MSG_DONTWAIT } },
	{ "hostdev: clone of a process", FROM_STUB, KILL, __NR_clone, { SIGCHLD, 0, 0, 0, 0 } },
	{ "hostdev: openat", FROM_STUB, KILL, __NR_openat, { AT_FDCWD, 0, 0 } },
	{ "hostdev: execve", FROM_STUB, KILL, __NR_execve, { 0, 0, 0 } },
	{ "hostdev: ioctl from libc", FROM_LIBC, TRAP, __NR_ioctl, { 3, 0, 0 } },
};

// A stub with uml_stubfd=0: mmap() permits FDs 1..STUB_MAX_FDS only (not FD 0 or > STUB_MAX_FDS).
static const struct tcase stubfd0_cases[] = {
	{ "stubfd=0: mmap fd 1", FROM_STUB, ALLOW, __NR_mmap, { BELOW_HI, PG, 3, MAPF, 1 } },
	{ "stubfd=0: mmap fd 3", FROM_STUB, ALLOW, __NR_mmap, { BELOW_HI, PG, 3, MAPF, 3 } },
	{ "stubfd=0: mmap fd 4", FROM_STUB, ALLOW, __NR_mmap, { BELOW_HI, PG, 3, MAPF, 4 } },
	{ "stubfd=0: mmap fd 0", FROM_STUB, KILL, __NR_mmap, { BELOW_HI, PG, 3, MAPF, 0 } },
	{ "stubfd=0: mmap fd 5", FROM_STUB, KILL, __NR_mmap, { BELOW_HI, PG, 3, MAPF, 5 } },
	{ "stubfd=0: mmap fd 1 over stub", FROM_STUB, KILL, __NR_mmap, { STUB_ADDR, PG, 3, MAPF, 1 } },
};

static long arg(long v)
{
	if (v == WORD)
		return (long)(shared + 1);
	if (v == FSBASE)
		return fsbase;
	if (v == OTHERFD)
		return otherfd;
	return v;
}

static void on_sigsys(int sig)
{
	(void)sig;
	shared[0] = TRAPPED;
	__builtin_trap();
}

// A child: the filter, then the call, then SIGILL.
static int run(const struct tcase *c, int hostdev, int threads, int physmem)
{
	long a[5];
	int st, i;
	pid_t p;

	shared[0] = 0;
	shared[1] = 0;
	p = fork();
	if (p < 0)
		return -1;
	if (p == 0) {
		prctl(PR_SET_DUMPABLE, 0, 0, 0, 0);
		signal(SIGSYS, on_sigsys);
		for (i = 0; i < 5; i++)
			a[i] = arg(c->a[i]);
		if (seccomp_filter_install(STUB_ADDR, hostdev, threads, physmem) != 0)
			_exit(3);
		if (c->from == FROM_STUB)
			stub(c->nr, a[0], a[1], a[2], a[3], a[4]);
		else
			syscall(c->nr, a[0], a[1], a[2], a[3], a[4]);
		shared[0] = RAN;
		__builtin_trap();
	}
	if (waitpid(p, &st, 0) != p)
		return -1;
	return st;
}

static int outcome(int st)
{
	if (st == -1)
		return -1;
	if (WIFSIGNALED(st) && WTERMSIG(st) == SIGSYS)
		return KILL;
	if (WIFSIGNALED(st) && WTERMSIG(st) == SIGILL && shared[0] == RAN)
		return ALLOW;
	if (WIFSIGNALED(st) && WTERMSIG(st) == SIGILL && shared[0] == TRAPPED)
		return TRAP;
	return ANY;
}

int main(void)
{
	static const char *const word[] = { "allowed", "trapped", "killed (SIGSYS)", "not killed" };
	int st, got, ok, fail = 0, sv[2], memfd;
	const size_t n = sizeof(cases) / sizeof(cases[0]);
	const size_t t = n + sizeof(thread_cases) / sizeof(thread_cases[0]);
	const size_t h = t + sizeof(hostdev_cases) / sizeof(hostdev_cases[0]);
	const size_t all = h + sizeof(stubfd0_cases) / sizeof(stubfd0_cases[0]);
	size_t i;
	void *s;

	s = mmap((void *)STUB_ADDR, PG, PROT_READ | PROT_WRITE,
		 MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED_NOREPLACE, -1, 0);
	shared = mmap(NULL, PG, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	memfd = memfd_create("stubfilter", 0);
	if (s != (void *)STUB_ADDR || shared == MAP_FAILED || memfd < 0 ||
	    ftruncate(memfd, 1 << 16) || dup2(memfd, 3) != 3 ||
	    (otherfd = dup(memfd)) < 0 || otherfd == 3 ||
	    socketpair(AF_UNIX, SOCK_STREAM, 0, sv) || dup2(sv[0], 0) != 0 ||
	    syscall(__NR_arch_prctl, ARCH_GET_FS, &fsbase)) {
		fprintf(stderr, "stubfilter-seccomp: cannot set up: %s\n", strerror(errno));
		return 2;
	}
	memcpy(s, tramp, sizeof(tramp));
	if (mprotect(s, PG, PROT_READ | PROT_EXEC) ||
	    prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0)) {
		fprintf(stderr, "stubfilter-seccomp: cannot set up: %s\n", strerror(errno));
		return 2;
	}
	stub = (tramp_fn)s;
	for (i = 0; i < all; i++) {
		const struct tcase *c = i < n ? &cases[i] :
					i < t ? &thread_cases[i - n] :
					i < h ? &hostdev_cases[i - t] :
					&stubfd0_cases[i - h];

		st = run(c, i >= t && i < h, i >= n && i < t, i < h);
		got = outcome(st);
		ok = c->expect == ANY ? got != -1 && got != KILL : got == c->expect;
		if (ok) {
			printf("stubfilter-seccomp: pass: %s: %s\n", c->name, word[got]);
		} else {
			printf("stubfilter-seccomp: fail: %s: want %s, status 0x%x\n",
			       c->name, word[c->expect], st);
			fail = 1;
		}
	}
	return fail;
}
