// SPDX-License-Identifier: 0BSD
// Print /proc/kallsyms of LKL in this program (kernels/lkl/check.sh).
#include <stdio.h>
#include <lkl.h>
#include <lkl_host.h>

static char buf[65536];

int main(void)
{
	long n;
	int fd;

	// No kernel log between the names.
	lkl_host_ops.print = NULL;
	if (lkl_init(&lkl_host_ops) < 0 || lkl_start_kernel("mem=64M") < 0 ||
	    lkl_mount_fs("proc") < 0)
		return 1;
	fd = lkl_sys_open("/proc/kallsyms", LKL_O_RDONLY, 0);
	if (fd < 0)
		return 1;
	while ((n = lkl_sys_read(fd, buf, sizeof(buf))) > 0)
		fwrite(buf, 1, n, stdout);
	lkl_sys_halt();
	return n < 0;
}
