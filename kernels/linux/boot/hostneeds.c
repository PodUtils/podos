// SPDX-License-Identifier: 0BSD
// Run a program on a host that refuses things (record.sh, T-085; hostrows.sh,
// T-210):
//
//   hostneeds WORD[,WORD...] PROGRAM [ARG...]
//   hostneeds list
//
// A WORD is a facility, a group of facilities, or one of these:
//   none      refuses nothing
//   nproc=N   at most N processes of this user (RLIMIT_NPROC)
//   mdwe      the memory policy of the host kernel that no page becomes
//             executable after it was writable (PR_SET_MDWE)
//   kill      the facilities beside it do not give an error: the host ends the
//             process that asks for one
//   noreap    PROGRAM is a child of a process that collects no other process
//             (a container whose first process does not know that it must);
//             its last line says how many ended processes stay behind
// A seccomp filter, which each child inherits, gives the error of a host
// that lacks a facility. "list" prints each facility of the record of
// record.sh. The system calls of a guest program do not reach this filter:
// UML takes them with ptrace, a trap (which wins over an error) or syscall
// user dispatch before the filter runs, or it reads them from a jump.
// Exit codes: that of PROGRAM, 1 the filter or the start failed, 64 usage.
#include <dirent.h>
#include <errno.h>
#include <linux/audit.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/resource.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

#ifndef PR_SET_SYSCALL_USER_DISPATCH
#define PR_SET_SYSCALL_USER_DISPATCH 59
#endif
#ifndef PR_SET_MDWE
#define PR_SET_MDWE 65
#endif
#define WX 6	// PROT_WRITE | PROT_EXEC
#define NS 0x7e020080	// CLONE_NEW{TIME,NS,CGROUP,UTS,IPC,USER,PID,NET}

// A call is refused when (argument & mask) == value, or with NOT when it is
// not; mask 0: always. The first rows, up to the empty one, are the facilities
// of "list".
#define NOT 0x100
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
	{ "", ~0U, 0, 0, 0, 0 },
	// No need: the kernel goes on with one CPU.
	{ "sched-getaffinity", SYS_sched_getaffinity, 0, 0, 0, EPERM },
	// The groups below are what hosts refuse at once (kernels/README.md, "The hosts").
	{ "namespaces", SYS_unshare, 0, 0, 0, EPERM },
	{ "namespaces", SYS_setns, 0, 0, 0, EPERM },
	{ "namespaces", SYS_clone, NOT | 0, NS, 0, EPERM },
	{ "namespaces", SYS_sethostname, 0, 0, 0, EPERM },
	{ "mounts", SYS_mount, 0, 0, 0, EACCES },
	{ "mounts", SYS_pivot_root, 0, 0, 0, EPERM },
	{ "mounts", SYS_open_tree, 0, 0, 0, ENOSYS },
	{ "mounts", SYS_fsopen, 0, 0, 0, ENOSYS },
	{ "mounts", SYS_mount_setattr, 0, 0, 0, ENOSYS },
	{ "clone3", SYS_clone3, 0, 0, 0, ENOSYS },
	{ "listener", SYS_seccomp, 1, SECCOMP_FILTER_FLAG_NEW_LISTENER, SECCOMP_FILTER_FLAG_NEW_LISTENER, EBUSY },
	{ "extras", SYS_userfaultfd, 0, 0, 0, EPERM },
	{ "extras", SYS_io_uring_setup, 0, 0, 0, EPERM },
	{ "extras", SYS_bpf, 0, 0, 0, EPERM },
	{ "extras", SYS_perf_event_open, 0, 0, 0, EPERM },
	{ "extras", SYS_keyctl, 0, 0, 0, EPERM },
	{ "extras", SYS_personality, 0, 0, 0, EPERM },
	{ "extras", SYS_landlock_create_ruleset, 0, 0, 0, ENOSYS },
};
#define N (sizeof(rules) / sizeof(rules[0]))

#define LOAD(off) (struct sock_filter)BPF_STMT(BPF_LD | BPF_W | BPF_ABS, off)
#define UNLESS(k, skip) (struct sock_filter)BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, k, 0, skip)
#define RET(k) (struct sock_filter)BPF_STMT(BPF_RET | BPF_K, k)

// has WORDS WORD: WORD is in the list; its value after "=" goes to *val.
static int has(const char *words, const char *word, long *val)
{
	size_t n = strlen(word);
	const char *p = words;

	for (; p; p = strchr(p, ','), p = p ? p + 1 : p)
		if (!strncmp(p, word, n) && (p[n] == ',' || !p[n] || (val && p[n] == '='))) {
			if (val)
				*val = atol(p + n + 1);
			return 1;
		}
	return 0;
}

// known WORDS: each word is a facility or another word of this program.
static int known(const char *words)
{
	static const char *const other[] = { "none", "nproc", "mdwe", "noreap", "kill" };
	char *copy = strdup(words), *w;
	unsigned i, ok = 1;

	for (w = strtok(copy, ","); w && ok; w = strtok(NULL, ",")) {
		w[strcspn(w, "=")] = 0;
		for (ok = i = 0; i < N; i++)
			ok |= !strcmp(rules[i].facility, w);
		for (i = 0; i < 5; i++)
			ok |= !strcmp(other[i], w);
		if (!ok)
			fprintf(stderr, "hostneeds: no word %s\n", w);
	}
	return ok;
}

// ended_children: the processes whose parent this is and that nobody collected.
static int ended_children(void)
{
	int n = 0, ppid;
	struct dirent *e;
	DIR *d = opendir("/proc");
	char path[300], line[512], *p, state;
	FILE *f;

	while (d && (e = readdir(d))) {
		if (e->d_name[0] < '1' || e->d_name[0] > '9')
			continue;
		snprintf(path, sizeof(path), "/proc/%s/stat", e->d_name);
		f = fopen(path, "r");
		if (!f)
			continue;
		if (fgets(line, sizeof(line), f) && (p = strrchr(line, ')')) &&
		    sscanf(p + 1, " %c %d", &state, &ppid) == 2)
			n += state == 'Z' && ppid == getpid();
		fclose(f);
	}
	if (d)
		closedir(d);
	return n;
}

// The parent that collects PROGRAM and nothing else.
static int noreap(void)
{
	int status;
	pid_t pid;

	prctl(PR_SET_CHILD_SUBREAPER, 1, 0, 0, 0);
	pid = fork();
	if (!pid)
		return 0;
	if (pid < 0 || waitpid(pid, &status, 0) != pid) {
		perror("hostneeds: noreap");
		exit(1);
	}
	usleep(300000);	// the others end after the first process
	printf("hostneeds: %d ended processes stay\n", ended_children());
	fflush(stdout);
	exit(WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status));
}

int main(int argc, char **argv)
{
	struct sock_filter f[5 + 6 * N];
	struct sock_fprog prog = { .filter = f };
	unsigned n = 0, i, found = 0, not;
	struct rlimit lim;
	long val;

	if (argc == 2 && !strcmp(argv[1], "list")) {
		for (i = 0; rules[i].facility[0]; i++)
			if (!i || strcmp(rules[i].facility, rules[i - 1].facility))
				puts(rules[i].facility);
		return 0;
	}
	if (argc < 3) {
		fprintf(stderr, "usage: %s WORD[,WORD...] PROGRAM [ARG...] | list\n", argv[0]);
		return 64;
	}
	if (!known(argv[1]))
		return 64;
	if (has(argv[1], "noreap", NULL))
		noreap();
	if (has(argv[1], "nproc", &val)) {
		lim.rlim_cur = lim.rlim_max = val;
		if (setrlimit(RLIMIT_NPROC, &lim)) {
			perror("hostneeds: nproc");
			return 1;
		}
	}
	if (has(argv[1], "mdwe", NULL) && prctl(PR_SET_MDWE, 1, 0, 0, 0)) {
		perror("hostneeds: mdwe needs Linux 6.3");
		return 1;
	}
	f[n++] = LOAD(offsetof(struct seccomp_data, arch));
	f[n++] = UNLESS(AUDIT_ARCH_X86_64, 1);
	f[n++] = (struct sock_filter)BPF_STMT(BPF_JMP | BPF_JA, 1);
	f[n++] = RET(SECCOMP_RET_ALLOW);
	for (i = 0; i < N; i++) {
		if (!rules[i].facility[0] || !has(argv[1], rules[i].facility, NULL))
			continue;
		found = 1;
		not = rules[i].arg & NOT;
		f[n++] = LOAD(offsetof(struct seccomp_data, nr));
		f[n++] = UNLESS(rules[i].nr, 4);
		// The low half of the argument: x86_64 is little-endian.
		f[n++] = LOAD(offsetof(struct seccomp_data, args) + 8 * (rules[i].arg & 7));
		f[n++] = (struct sock_filter)BPF_STMT(BPF_ALU | BPF_AND | BPF_K, rules[i].mask);
		f[n++] = (struct sock_filter)BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, rules[i].value, not ? 1 : 0, not ? 0 : 1);
		f[n++] = RET(has(argv[1], "kill", NULL) ? SECCOMP_RET_KILL_PROCESS : SECCOMP_RET_ERRNO | rules[i].err);
	}
	f[n++] = RET(SECCOMP_RET_ALLOW);
	prog.len = n;
	if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) || (found && syscall(SYS_seccomp, SECCOMP_SET_MODE_FILTER, 0, &prog))) {
		perror("hostneeds: the filter");
		return 1;
	}
	execv(argv[2], argv + 2);
	perror(argv[2]);
	return 1;
}
