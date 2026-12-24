// SPDX-License-Identifier: 0BSD
// no-openat2 PROGRAM ARG...: run PROGRAM on a host that seems to have no
// openat2() (Linux before 5.6, some sandboxes): the call gives ENOSYS.
// no-openat2 -test: exit 0 when this host has none, else 1.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/syscall.h>
#include <unistd.h>

#define NR_OPENAT2 437

int main(int argc, char **argv)
{
	unsigned long long how[3] = { O_PATH | O_DIRECTORY, 0, 0 };
	struct sock_filter f[] = {
		BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, nr)),
		BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, NR_OPENAT2, 0, 1),
		BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ERRNO | ENOSYS),
		BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW),
	};
	struct sock_fprog p = { sizeof(f) / sizeof(f[0]), f };

	if (argc == 2 && !strcmp(argv[1], "-test"))
		return syscall(NR_OPENAT2, AT_FDCWD, ".", how, sizeof(how)) >= 0;
	if (argc < 2 || prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) || prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &p)) {
		perror("no-openat2");
		return 1;
	}
	execv(argv[1], argv + 1);
	perror(argv[1]);
	return 1;
}
