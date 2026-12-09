// SPDX-License-Identifier: 0BSD
// The checks of the kernel features of the boot check: BPF of the cgroup
// root, the cgroup controllers, the RTC clock, the BPF JIT, BTF and
// /proc/config.gz and userfaultfd. init.c runs them; kcheck.h declares them.
#include <errno.h>
#include <fcntl.h>
#include <linux/userfaultfd.h>
#include <linux/bpf.h>
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>
#include "kcheck.h"

int file_has(const char *path, const char *want)
{
	char buf[256];
	int fd = open(path, O_RDONLY | O_CLOEXEC);
	ssize_t n = fd < 0 ? -1 : read(fd, buf, sizeof(buf) - 1);

	if (fd >= 0)
		close(fd);
	buf[n < 0 ? 0 : n] = 0;
	return strstr(buf, want) != NULL;
}

// 1 when bpf(2) cannot query the BPF_CGROUP_DEVICE programs of the root
// cgroup (no BPF_SYSCALL: ENOSYS; no CGROUP_BPF: EINVAL).
int bpf_check(void)
{
	union bpf_attr a;
	int fd, r;

	mkdir("/sys/fs/cgroup", 0755);
	mount("cgroup2", "/sys/fs/cgroup", "cgroup2", 0, NULL);
	fd = open("/sys/fs/cgroup", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
	if (fd < 0) {
		printf("podos-boot: no cgroup2 root: %s\n", strerror(errno));
		return 1;
	}
	memset(&a, 0, sizeof(a));
	a.query.target_fd = fd;
	a.query.attach_type = BPF_CGROUP_DEVICE;
	r = syscall(SYS_bpf, BPF_PROG_QUERY, &a, sizeof(a));
	if (r != 0)
		printf("podos-boot: bpf(BPF_PROG_QUERY, BPF_CGROUP_DEVICE): %s\n", strerror(errno));
	close(fd);
	return r != 0;
}

// 1 when the file holds the word (separated by blanks or line ends).
int file_has_word(const char *path, const char *word)
{
	char buf[256], *t, *save = NULL;
	int fd = open(path, O_RDONLY | O_CLOEXEC);
	ssize_t n = fd < 0 ? -1 : read(fd, buf, sizeof(buf) - 1);

	if (fd >= 0)
		close(fd);
	buf[n < 0 ? 0 : n] = 0;
	for (t = strtok_r(buf, " \n", &save); t; t = strtok_r(NULL, " \n", &save))
		if (!strcmp(t, word))
			return 1;
	return 0;
}

// 1 when the cgroup v2 root lacks the cpu controller (CFS_BANDWIDTH: cpu.max)
// or, on an SMP kernel, the cpuset controller (cpuset.cpus). bpf_check mounts it.
int cgroup_check(void)
{
	int bad = 0;

	if (!file_has_word("/sys/fs/cgroup/cgroup.controllers", "cpu")) {
		printf("podos-boot: no cpu cgroup controller\n");
		bad = 1;
	}
	if (file_has("/sys/devices/system/cpu/possible", "-") &&
	    !file_has_word("/sys/fs/cgroup/cgroup.controllers", "cpuset")) {
		printf("podos-boot: no cpuset cgroup controller\n");
		bad = 1;
	}
	return bad;
}

// 1 when the clock still reads 1970: the kernel did not read the RTC.
int clock_check(void)
{
	time_t t = time(NULL);
	struct tm tm;

	if (exists("/no-rtc"))
		return 0;
	gmtime_r(&t, &tm);
	if (tm.tm_year + 1900 > 1970)
		return 0;
	printf("podos-boot: the clock reads %d: no RTC_HCTOSYS\n", tm.tm_year + 1900);
	return 1;
}

// 1 when the BPF JIT is not on for good (BPF_JIT_ALWAYS_ON gives 1).
int jit_check(void)
{
	if (file_has("/proc/sys/net/core/bpf_jit_enable", "1"))
		return 0;
	printf("podos-boot: the BPF JIT is not always on\n");
	return 1;
}

int btf_check(void)
{
	if (exists("/sys/kernel/btf/vmlinux"))
		return 0;
	printf("podos-boot: no BTF: /sys/kernel/btf/vmlinux is missing\n");
	return 1;
}

// 1 when /proc/config.gz (IKCONFIG_PROC) is missing: pod-guest reads the
// config of a lone kernel file there.
int ikconfig_check(void)
{
	if (exists("/proc/config.gz"))
		return 0;
	printf("podos-boot: no /proc/config.gz (IKCONFIG_PROC)\n");
	return 1;
}

#ifndef UFFD_USER_MODE_ONLY
#define UFFD_USER_MODE_ONLY 1
#endif

// 1 when userfaultfd() gives ENOSYS (USERFAULTFD is off). EPERM is fine:
// the call exists and the sysctl or the user forbids it.
int userfaultfd_check(void)
{
	int fd = syscall(SYS_userfaultfd, O_CLOEXEC | UFFD_USER_MODE_ONLY);

	if (fd >= 0) {
		close(fd);
		return 0;
	}
	if (errno != ENOSYS)
		return 0;
	printf("podos-boot: no userfaultfd (USERFAULTFD)\n");
	return 1;
}
