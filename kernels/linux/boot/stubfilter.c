// SPDX-License-Identifier: 0BSD
// A host test of the seccomp filter of the UML ptrace stub (patch
// linux-7.4/0161, T-062). check.sh cuts ptrace_filter_install() out of
// the patched stub_exe.c into spf.inc; this program includes it.
//
//   stubfilter
//
// Each case runs in a child that installs the filter and then makes one
// system call, from the stub code page (a copied syscall trampoline at
// STUB_ADDR) or from libc. The parent checks that the child exits with
// code 0 (allowed) or dies of SIGSYS (killed). The last case traces the
// child with PTRACE_SYSEMU: the filter must not see a trapped call.
// Exit codes: 0 pass, 1 a case failed, 2 the test cannot run.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/audit.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <signal.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/ptrace.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <sys/user.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#if !defined(__x86_64__)
#error "stubfilter.c: x86_64 only"
#endif

// What the filter code of stub_exe.c needs from the UML headers.
#undef __always_inline
#define __always_inline inline __attribute__((always_inline))
#define __BITS_PER_LONG 64
#define UM_SECCOMP_ARCH_NATIVE AUDIT_ARCH_X86_64
#define STUB_MMAP_NR __NR_mmap
#define stub_syscall3(n, a, b, c) syscall((n), (a), (b), (c))
#include "spf.inc"

// The stub page lies high, as in UML; the hi and lo words of an address
// both matter to the filter.
#define STUB_ADDR 0x7f0080000000UL
#define BELOW_HI 0x100000000UL  // hi word below that of the stub
#define BELOW_LO 0x7f0040000000UL  // same hi word, lo word below
#define ABOVE_LO 0x7f0090000000UL  // same hi word, lo word above
#define ABOVE_HI 0x7f0100000000UL  // hi word above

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
static int memfd;

enum { ALLOW, KILL };
enum { FROM_LIBC, FROM_STUB, FROM_INT80 };
struct tcase {
	const char *name;
	int from, expect;
	long nr, a[5];
};

// Arguments that need run-time values: fd -1 means memfd, -2 a mapping.
#define MAPPING (-2L)
static void *map;

static const struct tcase cases[] = {
	{ "remap_file_pages from the stub page", FROM_STUB, KILL, __NR_remap_file_pages, { MAPPING, 4096, 0, 7, 0 } },
	{ "remap_file_pages from libc", FROM_LIBC, KILL, __NR_remap_file_pages, { MAPPING, 4096, 0, 7, 0 } },
	{ "mremap growth from the stub page", FROM_STUB, KILL, __NR_mremap, { MAPPING, 4096, 1 << 20, MREMAP_MAYMOVE, 0 } },
	{ "mremap growth from libc", FROM_LIBC, KILL, __NR_mremap, { MAPPING, 4096, 1 << 20, MREMAP_MAYMOVE, 0 } },
	{ "mmap shared fixed, hi word below", FROM_STUB, ALLOW, __NR_mmap, { BELOW_HI, 4096, 3, MAP_SHARED | MAP_FIXED, -1 } },
	{ "mmap shared fixed, lo word below", FROM_STUB, ALLOW, __NR_mmap, { BELOW_LO, 4096, 3, MAP_SHARED | MAP_FIXED, -1 } },
	{ "mmap shared fixed, lo word above", FROM_STUB, KILL, __NR_mmap, { ABOVE_LO, 4096, 3, MAP_SHARED | MAP_FIXED, -1 } },
	{ "mmap shared fixed, hi word above", FROM_STUB, KILL, __NR_mmap, { ABOVE_HI, 4096, 3, MAP_SHARED | MAP_FIXED, -1 } },
	{ "mmap shared fixed populate", FROM_STUB, ALLOW, __NR_mmap, { BELOW_HI, 4096, 3, MAP_SHARED | MAP_FIXED | MAP_POPULATE, -1 } },
	{ "mmap shared fixed populate, above", FROM_STUB, KILL, __NR_mmap, { ABOVE_LO, 4096, 3, MAP_SHARED | MAP_FIXED | MAP_POPULATE, -1 } },
	{ "mmap shared fixed locked", FROM_STUB, KILL, __NR_mmap, { BELOW_HI, 4096, 3, MAP_SHARED | MAP_FIXED | MAP_LOCKED, -1 } },
	{ "mmap private fixed", FROM_STUB, KILL, __NR_mmap, { BELOW_HI, 4096, 3, MAP_PRIVATE | MAP_FIXED, -1 } },
	{ "mmap from libc", FROM_LIBC, KILL, __NR_mmap, { BELOW_HI, 4096, 3, MAP_SHARED | MAP_FIXED, -1 } },
	{ "munmap below the stub", FROM_STUB, ALLOW, __NR_munmap, { BELOW_HI, 4096 } },
	{ "munmap of the stub page", FROM_STUB, KILL, __NR_munmap, { STUB_ADDR, 4096 } },
	{ "munmap up to the stub", FROM_STUB, ALLOW, __NR_munmap, { STUB_ADDR - 4096, 4096 } },
	{ "munmap over the stub, same hi word", FROM_STUB, KILL, __NR_munmap, { STUB_ADDR - 4096, 8192 } },
	{ "munmap over the stub from a hi word below", FROM_STUB, KILL, __NR_munmap, { BELOW_HI, STUB_ADDR } },
	{ "munmap up to the stub from a hi word below", FROM_STUB, ALLOW, __NR_munmap, { STUB_ADDR - 0xc0000000UL, 0xc0000000UL } },
	{ "munmap one page over it from a hi word below", FROM_STUB, KILL, __NR_munmap, { STUB_ADDR - 0xc0000000UL, 0xc0001000UL } },
	{ "munmap around the end of the addresses", FROM_STUB, KILL, __NR_munmap, { BELOW_LO, -4096L } },
	{ "mmap over the stub", FROM_STUB, KILL, __NR_mmap, { BELOW_LO, 0x40001000UL, 3, MAP_SHARED | MAP_FIXED, -1 } },
	{ "recvmsg on FD 0", FROM_STUB, ALLOW, __NR_recvmsg, { 0, 0, MSG_DONTWAIT } },
	{ "recvmsg on FD 1", FROM_STUB, KILL, __NR_recvmsg, { 1, 0, MSG_DONTWAIT } },
	{ "close from the stub page", FROM_STUB, ALLOW, __NR_close, { 99 } },
	{ "close from libc", FROM_LIBC, KILL, __NR_close, { 99 } },
	{ "openat from the stub page", FROM_STUB, KILL, __NR_openat, { AT_FDCWD, 0, 0 } },
	{ "process_vm_writev", FROM_STUB, KILL, __NR_process_vm_writev, { 0 } },
	{ "getpid", FROM_STUB, KILL, __NR_getpid, { 0 } },
	{ "kill own PID SIGUSR1", FROM_LIBC, KILL, __NR_kill, { 0, SIGUSR1 } },
	{ "gettimeofday", FROM_LIBC, ALLOW, __NR_gettimeofday, { 0 } },
	{ "time", FROM_LIBC, ALLOW, __NR_time, { 0 } },
	{ "getcpu", FROM_LIBC, ALLOW, __NR_getcpu, { 0 } },
	{ "the i386 ABI (int 0x80, getpid)", FROM_INT80, KILL, 20, { 0 } },
};

static long arg(long v)
{
	if (v == MAPPING)
		return (long)map;
	return v;
}

static long call(const struct tcase *c)
{
	long a[5], r;
	int i;

	for (i = 0; i < 5; i++)
		a[i] = arg(c->a[i]);
	// The mmap FD: the memfd of a shared file.
	if (c->nr == __NR_mmap)
		a[4] = memfd;
	if (c->nr == __NR_kill)
		a[0] = getpid();
	switch (c->from) {
	case FROM_STUB:
		return stub(c->nr, a[0], a[1], a[2], a[3], a[4]);
	case FROM_INT80:
		__asm__ volatile("int $0x80" : "=a"(r) : "a"(c->nr) : "memory");
		return r;
	default:
		return syscall(c->nr, a[0], a[1], a[2], a[3], a[4]);
	}
}

// A child: the filter, then the call. It exits 0 when the call returns.
static int run(const struct tcase *c)
{
	int st;
	pid_t p = fork();

	if (p < 0)
		return -1;
	if (p == 0) {
		if (ptrace_filter_install(STUB_ADDR, getpid()) != 0)
			_exit(3);
		call(c);
		syscall(__NR_exit_group, 0);
		_exit(4);
	}
	if (waitpid(p, &st, 0) != p)
		return -1;
	return st;
}

// The SYSEMU case: the child stops itself (kill(own PID, SIGSTOP), as
// the stub does), the parent resumes it with PTRACE_SYSEMU, and the
// child calls remap_file_pages() from libc. The parent must see the
// entry stop of that call, and the child must stay alive.
static int sysemu(void)
{
	struct user_regs_struct r;
	int st, ok = 0;
	pid_t p = fork();

	if (p < 0)
		return 0;
	if (p == 0) {
		long pid = getpid();

		ptrace(PTRACE_TRACEME, 0, 0, 0);
		if (ptrace_filter_install(STUB_ADDR, pid) != 0)
			_exit(3);
		syscall(__NR_kill, pid, SIGSTOP);
		syscall(__NR_remap_file_pages, (long)map, 4096, 0, 7, 0);
		syscall(__NR_exit_group, 7);
		_exit(4);
	}
	if (waitpid(p, &st, 0) != p || !WIFSTOPPED(st) || WSTOPSIG(st) != SIGSTOP)
		goto out;
	if (ptrace(PTRACE_SYSEMU, p, 0, 0) || waitpid(p, &st, 0) != p ||
	    !WIFSTOPPED(st) || WSTOPSIG(st) != SIGTRAP)
		goto out;
	if (ptrace(PTRACE_GETREGS, p, 0, &r) || r.orig_rax != __NR_remap_file_pages)
		goto out;
	// The call did not run; the next one, exit_group, runs under the filter.
	if (ptrace(PTRACE_CONT, p, 0, 0) || waitpid(p, &st, 0) != p)
		goto out;
	ok = WIFEXITED(st) && WEXITSTATUS(st) == 7;
out:
	kill(p, SIGKILL);
	waitpid(p, &st, 0);
	return ok;
}

// A host kernel with no i386 system calls gives SIGSEGV for int 0x80, also with
// no filter: then no program can make such a call.
static int no_int80(void)
{
	int st;
	pid_t p = fork();

	if (p == 0) {
		long r = 20;	// getpid

		__asm__ volatile("int $0x80" : "+a"(r) : : "memory");
		_exit(0);
	}
	return p > 0 && waitpid(p, &st, 0) == p && WIFSIGNALED(st) && WTERMSIG(st) == SIGSEGV;
}

int main(void)
{
	void *s;
	size_t i;
	int st, fail = 0, sv[2];

	s = mmap((void *)STUB_ADDR, 4096, PROT_READ | PROT_WRITE,
		 MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED_NOREPLACE, -1, 0);
	memfd = memfd_create("stubfilter", 0);
	if (s != (void *)STUB_ADDR || memfd < 0 || ftruncate(memfd, 1 << 16) ||
	    socketpair(AF_UNIX, SOCK_STREAM, 0, sv) || dup2(sv[0], 0) != 0) {
		fprintf(stderr, "stubfilter: cannot set up: %s\n", strerror(errno));
		return 2;
	}
	memcpy(s, tramp, sizeof(tramp));
	map = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, memfd, 0);
	if (map == MAP_FAILED || mprotect(s, 4096, PROT_READ | PROT_EXEC) ||
	    prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0)) {
		fprintf(stderr, "stubfilter: cannot set up: %s\n", strerror(errno));
		return 2;
	}
	stub = (tramp_fn)s;
	for (i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
		const struct tcase *c = &cases[i];
		int killed, allowed;

		if (c->from == FROM_INT80 && no_int80()) {
			printf("stubfilter: skip: %s: the host has no i386 calls\n", c->name);
			continue;
		}
		st = run(c);
		killed = st != -1 && WIFSIGNALED(st) && WTERMSIG(st) == SIGSYS;
		allowed = st != -1 && WIFEXITED(st) && WEXITSTATUS(st) == 0;
		if (c->expect == KILL ? killed : allowed) {
			printf("stubfilter: pass: %s: %s\n", c->name, killed ? "killed (SIGSYS)" : "allowed");
		} else {
			printf("stubfilter: fail: %s: want %s, status 0x%x\n", c->name,
			       c->expect == KILL ? "SIGSYS" : "exit 0", st);
			fail = 1;
		}
	}
	if (sysemu()) {
		printf("stubfilter: pass: remap_file_pages under PTRACE_SYSEMU: trapped, not filtered\n");
	} else {
		printf("stubfilter: fail: remap_file_pages under PTRACE_SYSEMU\n");
		fail = 1;
	}
	return fail;
}
