// SPDX-License-Identifier: 0BSD
// Run a program on a host that refuses one facility (record.sh, T-085):
//
//   hostneeds FACILITY PROGRAM [ARG...]
//   hostneeds list
//
// A seccomp filter, which each child inherits, gives the error of a host
// that lacks FACILITY ("none" refuses nothing). "list" prints each
// FACILITY. The system calls of a guest program do not reach this filter:
// UML takes them with ptrace, a trap (which wins over an error) or syscall
// user dispatch before the filter runs, or it reads them from a jump.
// Exit codes: that of PROGRAM, 1 the filter or the start failed, 64 usage.
#include <errno.h>
#include <linux/audit.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/syscall.h>
#include <unistd.h>

#ifndef PR_SET_SYSCALL_USER_DISPATCH
#define PR_SET_SYSCALL_USER_DISPATCH 59
#endif
#define WX 6	// PROT_WRITE | PROT_EXEC

// A call is refused when (argument & mask) == value; mask 0: always.
static const struct rule {
	const char *facility;
	unsigned nr, arg, mask, value, err;
} rules[] = {
	{ "ptrace", SYS_ptrace, 0, 0, 0, EPERM },
	{ "seccomp-filter", SYS_seccomp, 0, 0, 0, EINVAL },
	{ "seccomp-filter", SYS_prctl, 0, ~0U, PR_SET_SECCOMP, EINVAL },
	{ "syscall-user-dispatch", SYS_prctl, 0, ~0U, PR_SET_SYSCALL_USER_DISPATCH, EINVAL },
	{ "wx-memory", SYS_mmap, 2, WX, WX, EACCES },
	{ "wx-memory", SYS_mprotect, 2, WX, WX, EACCES },
	{ "memfd", SYS_memfd_create, 0, 0, 0, ENOSYS },
	{ "execveat", SYS_execveat, 0, 0, 0, ENOSYS },
	{ "close-range", SYS_close_range, 0, 0, 0, ENOSYS },
	{ "sched-setaffinity", SYS_sched_setaffinity, 0, 0, 0, EPERM },
	{ "personality", SYS_personality, 0, 0, 0, EPERM },
};
#define N (sizeof(rules) / sizeof(rules[0]))

#define LOAD(off) (struct sock_filter)BPF_STMT(BPF_LD | BPF_W | BPF_ABS, off)
#define UNLESS(k, skip) (struct sock_filter)BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, k, 0, skip)
#define RET(k) (struct sock_filter)BPF_STMT(BPF_RET | BPF_K, k)

int main(int argc, char **argv)
{
	struct sock_filter f[4 + 6 * N];
	struct sock_fprog prog = { .filter = f };
	unsigned n = 0, i, found = 0;

	if (argc == 2 && !strcmp(argv[1], "list")) {
		for (i = 0; i < N; i++)
			if (!i || strcmp(rules[i].facility, rules[i - 1].facility))
				puts(rules[i].facility);
		return 0;
	}
	if (argc < 3) {
		fprintf(stderr, "usage: %s FACILITY PROGRAM [ARG...] | list\n", argv[0]);
		return 64;
	}
	f[n++] = LOAD(offsetof(struct seccomp_data, arch));
	f[n++] = UNLESS(AUDIT_ARCH_X86_64, 1);
	f[n++] = (struct sock_filter)BPF_STMT(BPF_JMP | BPF_JA, 1);
	f[n++] = RET(SECCOMP_RET_ALLOW);
	for (i = 0; i < N; i++) {
		if (strcmp(rules[i].facility, argv[1]))
			continue;
		found = 1;
		f[n++] = LOAD(offsetof(struct seccomp_data, nr));
		f[n++] = UNLESS(rules[i].nr, 4);
		// The low half of the argument: x86_64 is little-endian.
		f[n++] = LOAD(offsetof(struct seccomp_data, args) + 8 * rules[i].arg);
		f[n++] = (struct sock_filter)BPF_STMT(BPF_ALU | BPF_AND | BPF_K, rules[i].mask);
		f[n++] = UNLESS(rules[i].value, 1);
		f[n++] = RET(SECCOMP_RET_ERRNO | rules[i].err);
	}
	f[n++] = RET(SECCOMP_RET_ALLOW);
	prog.len = n;
	if (!found && strcmp(argv[1], "none")) {
		fprintf(stderr, "hostneeds: no facility %s\n", argv[1]);
		return 64;
	}
	if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) || (found && syscall(SYS_seccomp, SECCOMP_SET_MODE_FILTER, 0, &prog))) {
		perror("hostneeds: the filter");
		return 1;
	}
	execv(argv[2], argv + 2);
	perror(argv[2]);
	return 1;
}
