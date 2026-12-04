// SPDX-License-Identifier: 0BSD
// The /init of the boot check (check.sh): it confirms that the kernel has
// the file systems and the virtio drivers of podvm's machine tier, prints
// one result line, and powers the machine off. Built static with zig cc.
// With /modules.order (the pvm-host check) it loads each module of that
// list in order and checks that kvm_pvm gives /dev/kvm instead. In both
// modes it checks the built-in tuning of podos (GitHub #1). A file /checks
// replaces the default lists (UML: no virtio, no THP): one check per line,
// "fs NAME", "path PATH" (exists) or "file PATH TEXT" (contains TEXT).
// A file /need-pci adds a check: the PCI bus must list a virtio device
// (vendor 0x1af4), which check.sh gives to QEMU.
#include <dirent.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/utsname.h>
#include <unistd.h>

static const char *fs[] = {"9p", "virtiofs", "ext4", "overlay", "squashfs", "erofs", "tmpfs", "fuse", "cgroup2",
			   NULL};
static const char *drv[] = {"virtio_blk", "virtio_net", "9pnet_virtio", "virtio_console",
			    "vmw_vsock_virtio_transport", NULL};

static int exists(const char *path);

// The built-in tuning: each file must contain the text (lru_gen: any
// value but 0x0000).
static const struct {
	const char *path, *want;
} tune[] = {
	{"/sys/module/zswap/parameters/enabled", "Y"},
	{"/sys/module/zswap/parameters/compressor", "zstd"},
	{"/proc/sys/net/ipv4/tcp_congestion_control", "bbr"},
	{"/proc/sys/net/core/default_qdisc", "fq"},
	{"/sys/kernel/mm/transparent_hugepage/enabled", "[madvise]"},
	{"/sys/kernel/mm/lru_gen/enabled", "0x"},
	{NULL, NULL},
};

static int tuning_check(void)
{
	char buf[256];
	int bad = 0, i;

	for (i = 0; tune[i].path; i++) {
		// THP needs a CPU facility that some emulated machines lack (QEMU
		// TCG on ppc64le and s390x): then the kernel offers no THP and no
		// directory. The config check holds TRANSPARENT_HUGEPAGE=y.
		if (strstr(tune[i].path, "transparent_hugepage") &&
		    !exists("/sys/kernel/mm/transparent_hugepage")) {
			printf("podos-boot: thp: not offered by this machine\n");
			continue;
		}
		int fd = open(tune[i].path, O_RDONLY | O_CLOEXEC);
		ssize_t n = fd < 0 ? -1 : read(fd, buf, sizeof(buf) - 1);

		if (fd >= 0)
			close(fd);
		if (n < 0)
			n = 0;
		buf[n] = 0;
		buf[strcspn(buf, "\n")] = 0;
		if (!strstr(buf, tune[i].want) || strstr(buf, "0x0000")) {
			printf("podos-boot: %s is '%s', not '%s'\n", tune[i].path, buf, tune[i].want);
			bad = 1;
		}
	}
	if (!bad)
		printf("podos-boot: tuning: zswap zstd, bbr, fq, thp madvise where offered, mglru\n");
	return bad;
}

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

static int file_has(const char *path, const char *want);

// With /need-pci: 1 when /sys/bus/pci/devices lists no virtio device.
static int pci_check(void)
{
	char path[320];
	struct dirent *e;
	DIR *d;
	int n = 0, virtio = 0;

	if (!exists("/need-pci"))
		return 0;
	d = opendir("/sys/bus/pci/devices");
	while (d && (e = readdir(d))) {
		if (e->d_name[0] == '.')
			continue;
		n++;
		snprintf(path, sizeof(path), "/sys/bus/pci/devices/%s/vendor", e->d_name);
		if (file_has(path, "0x1af4"))
			virtio++;
	}
	if (d)
		closedir(d);
	printf("podos-boot: pci: %d devices, %d virtio\n", n, virtio);
	return virtio == 0;
}

static int file_has(const char *path, const char *want)
{
	char buf[256];
	int fd = open(path, O_RDONLY | O_CLOEXEC);
	ssize_t n = fd < 0 ? -1 : read(fd, buf, sizeof(buf) - 1);

	if (fd >= 0)
		close(fd);
	buf[n < 0 ? 0 : n] = 0;
	return strstr(buf, want) != NULL;
}

// Run the checks of /checks; -1 when there is no such file.
static int list_check(void)
{
	char line[320], a[256], b[64];
	FILE *f = fopen("/checks", "r");
	int bad = 0;

	if (!f)
		return -1;
	while (fgets(line, sizeof(line), f)) {
		int ok = 1;

		b[0] = 0;
		if (sscanf(line, "fs %255s", a) == 1)
			ok = has_fs(a);
		else if (sscanf(line, "path %255s", a) == 1)
			ok = exists(a);
		else if (sscanf(line, "file %255s %63s", a, b) == 2)
			ok = file_has(a, b);
		else
			continue;
		if (!ok) {
			printf("podos-boot: check failed: %s", line);
			bad = 1;
		}
	}
	fclose(f);
	if (!bad)
		printf("podos-boot: every check of /checks passed\n");
	return bad;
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
	if ((bad = list_check()) >= 0)
		goto out;
	bad = tuning_check();
	if (exists("/modules.order")) {
		bad |= host_check() != 1;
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
	bad |= pci_check();
out:
	printf(bad ? "PODOS-BOOT-FAIL\n" : "PODOS-BOOT-OK\n");
	fflush(stdout);
	sync();
	reboot(RB_POWER_OFF);
	return 1;
}
