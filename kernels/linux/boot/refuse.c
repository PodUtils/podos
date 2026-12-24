// SPDX-License-Identifier: 0BSD
// refuse WHAT[:ERRNO] PROGRAM ARGS: start PROGRAM on a host that refuses one thing: memfd, wx (shared memory that is
// writable and executable), threads, processes, sud (syscall user dispatch), waitid. For the boot check of uml-inproc.
#include <errno.h>
#include <linux/audit.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/syscall.h>
#include <unistd.h>
#define L(o) BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, o))
#define EQ(v, t, f) BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, v, t, f)
#define ALL(v, t, f) BPF_JUMP(BPF_JMP | BPF_JSET | BPF_K, v, t, f)
#define OK BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW)
#define NO(e) BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ERRNO | (e))
int main(int c, char **v)
{
	char *e = c > 2 ? strchr(v[1], ':') : 0;
	unsigned int no = e ? atoi(e + 1) : EPERM;
	struct sock_filter memfd[] = { L(nr), EQ(__NR_memfd_create, 0, 1), NO(no), OK };
	struct sock_filter wx[] = { L(nr), EQ(__NR_mmap, 0, 6), L(args[2]), ALL(PROT_WRITE, 0, 4), ALL(PROT_EXEC, 0, 3), L(args[3]), ALL(MAP_SHARED, 0, 1), NO(no), OK };
	struct sock_filter thr[] = { L(nr), EQ(__NR_clone3, 0, 1), NO(ENOSYS), EQ(__NR_clone, 0, 3), L(args[0]), ALL(0x10000, 0, 1), NO(no), OK };
	struct sock_filter prc[] = { L(nr), EQ(__NR_clone3, 0, 1), NO(ENOSYS), EQ(__NR_clone, 0, 3), L(args[0]), ALL(0x10000, 1, 0), NO(no), OK };
	struct sock_filter sud[] = { L(nr), EQ(__NR_prctl, 0, 3), L(args[0]), EQ(59, 0, 1), NO(no), OK };
	struct sock_filter wai[] = { L(nr), EQ(__NR_waitid, 0, 1), NO(no), OK };
	struct { char *n; struct sock_filter *f; int l; } t[] = { { "memfd", memfd, sizeof memfd }, { "wx", wx, sizeof wx }, { "threads", thr, sizeof thr },
		{ "processes", prc, sizeof prc }, { "sud", sud, sizeof sud }, { "waitid", wai, sizeof wai } };
	if (c < 3) return 64;
	if (e) *e = 0;
	for (int i = 0; i < 6; i++) if (!strcmp(t[i].n, v[1])) {
		struct sock_fprog p = { t[i].l / sizeof(struct sock_filter), t[i].f };
		if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) || prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &p)) { perror("refuse"); return 65; }
		execv(v[2], v + 2); perror(v[2]); return 66;
	}
	fprintf(stderr, "refuse: what is %s?\n", v[1]); return 64;
}
