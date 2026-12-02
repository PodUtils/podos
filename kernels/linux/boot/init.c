// SPDX-License-Identifier: 0BSD
// The /init of the boot check (check.sh): it confirms that the kernel has
// the file systems and the virtio drivers of podvm's machine tier, prints
// one result line, and powers the machine off. Built static with zig cc.
// With /modules.order (the pvm-host check) it loads each module of that
// list in order and checks that kvm_pvm gives /dev/kvm instead.
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/utsname.h>
#include <unistd.h>

static const char *fs[] = {"9p", "ext4", "overlay", "squashfs", "erofs", "tmpfs", "fuse", "cgroup2", NULL};
static const char *drv[] = {"virtio_blk", "virtio_net", "9pnet_virtio", "virtio_console",
			    "vmw_vsock_virtio_transport", NULL};

static int has_fs(const char *want)
{
	char line[128], name[64];
	FILE *f = fopen("/proc/filesystems", "r");
	int found = 0;

	if (!f)
		return 0;
	while (!found && fgets(line, sizeof(line), f)) {
		// A line is "nodev\tNAME" or "\tNAME".
		char *tab = strrchr(line, '\t');
		if (tab && sscanf(tab + 1, "%63s", name) == 1 && strcmp(name, want) == 0)
			found = 1;
	}
	fclose(f);
	return found;
}

static int exists(const char *path);

static int has_drv(const char *want)
{
	char path[160];

	snprintf(path, sizeof(path), "/sys/bus/virtio/drivers/%s", want);
	return exists(path);
}

static int exists(const char *path)
{
	struct stat st;

	return stat(path, &st) == 0;
}

// Load the modules of /modules.order (one path per line, dependencies
// first); 1 when kvm_pvm then gives the misc device kvm.
static int host_check(void)
{
	char line[256];
	FILE *f = fopen("/modules.order", "r");
	int bad = 0;

	if (!f)
		return 0;
	while (fgets(line, sizeof(line), f)) {
		line[strcspn(line, "\n")] = 0;
		if (!line[0])
			continue;
		int fd = open(line, O_RDONLY | O_CLOEXEC);
		if (fd < 0 || syscall(SYS_finit_module, fd, "", 0) != 0) {
			printf("podos-boot: cannot load %s\n", line);
			bad = 1;
		}
		if (fd >= 0)
			close(fd);
	}
	fclose(f);
	if (!exists("/sys/module/kvm_pvm") || !exists("/sys/class/misc/kvm")) {
		printf("podos-boot: kvm_pvm gave no /dev/kvm\n");
		bad = 1;
	} else {
		printf("podos-boot: kvm_pvm loaded, /dev/kvm present\n");
	}
	return bad ? -1 : 1;
}

int main(void)
{
	struct utsname u;
	int bad = 0, i;

	mkdir("/proc", 0755);
	mkdir("/sys", 0755);
	mount("proc", "/proc", "proc", 0, NULL);
	mount("sysfs", "/sys", "sysfs", 0, NULL);
	uname(&u);
	printf("podos-boot: %s %s %s\n", u.sysname, u.release, u.machine);
	if (exists("/modules.order")) {
		bad = host_check() != 1;
		goto out;
	}
	for (i = 0; fs[i]; i++)
		if (!has_fs(fs[i])) {
			printf("podos-boot: no file system %s\n", fs[i]);
			bad = 1;
		}
	for (i = 0; drv[i]; i++)
		if (!has_drv(drv[i])) {
			printf("podos-boot: no virtio driver %s\n", drv[i]);
			bad = 1;
		}
out:
	printf(bad ? "PODOS-BOOT-FAIL\n" : "PODOS-BOOT-OK\n");
	fflush(stdout);
	sync();
	reboot(RB_POWER_OFF);
	return 1;
}
