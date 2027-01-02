// SPDX-License-Identifier: 0BSD
// The /init of the boot check (check.sh): it confirms that the kernel has the file systems and the virtio
// drivers of podvm's machine tier, prints one result line, and powers the machine off. Built static with
// zig cc. With /modules.order (the pvm-host check) it loads each module of that list in order and checks
// that kvm_pvm gives /dev/kvm instead. In both modes it checks the built-in tuning of podos (GitHub #1). A
// file /checks replaces the default lists (UML: no virtio, no THP): one check per line, "fs NAME", "path
// PATH" (exists), "file PATH TEXT" (contains TEXT) or "net IF A.B.C.D/N PEER" (IF gets the address and
// PEER answers an ICMP echo request: net.c) or "cpu MS" (a busy child gets at least half of MS ms as user
// time: on UML, patch linux-7.4/0012), "bench MS" (print the cost of successful operations, no speed
// threshold) or "vdso" (the vDSO clocks agree with the system call): bench.c, or "idle MS" (print a line
// and sleep MS ms; check.sh lists the FDs of the UML stub processes then, never fails) or "maplimit PAGES
// S" (scattered pages past the host mapping limit make progress) or "ext4rw DEV N" (write N files to the
// ext4 on DEV) or "freerep MIB DIR S" (free page reporting: umlmem.c) or "unmap2 S" (two threads unmap at
// once: unmap2.c) or "growmap", "around", "chunk S", "swapped", "remote [DEV]" or "hugezap S" (mappings of
// files: filemap.c) or "panic" or "standstill" (the host looks at the exit code) or "refill S", "upper S"
// or "low S" (memory that was given back is gone, also behind the upper page tables and at the lowest
// address: refill.c, refill_upper.c) or "tlbsmp S" (a TLB flush reaches guest code on the other CPU:
// tlbsmp.c) or "hostvdso STRICT" (guest code reaches the host vDSO only for the clock: hostvdso.c) or
// "sigbus" (its fault address: sigbus.c) or "nxjump [limit]", "pgtables N" or "badexec MS" (nxjump.c) or
// "fusemap" (fusemap.c), "forksig S" (forksig.c), "uffd" or "xt6" (feat.c), "nat" (nat.c), "oddflags S"
// (oddflags.c), "segbase" or "gsinsn" (segbase.c), "bigrange" or "populate" (bigrange.c), "swapwin" (swapwin.c), "forkframe" (forkframe.c), "vecnet IF PEER" (vecnet.c),
// "sigload DEV" (writes until the host sends a signal: sigload.c), "thpsplit", "swapthp DEV MIB LIMIT" or
// "forkburst N MS" (cover.c), a line of umlthreads.c or "noarg PREFIX" (no word of the argv or the
// environment of init starts with PREFIX) or "reboot DIR" (the first boot starts 12 processes, ends them,
// and reboots; the hostfs directory DIR holds the mark of the second boot). "/init -exit" exits at once:
// the exec of the bench. A file /extra adds checks of the /checks format to the default lists. A file
// /need-pci adds a check: the PCI bus must list a virtio device (vendor 0x1af4), which check.sh gives to
// QEMU. Each target must answer a query of the BPF_CGROUP_DEVICE programs of the root cgroup (runc and
// Docker need it) and have a clock after 1970 (from the RTC; a file /no-rtc skips this check) and BTF
// (/sys/kernel/btf/vmlinux); each target but UML must run BPF programs with the JIT only, offer sched_ext
// and BPF LSM, and give /proc/config.gz; a guest (no /modules.order) must load no module.
#include <dirent.h>
#include <errno.h>
#include <linux/bpf.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/utsname.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include "kcheck.h"

static const char *fs[] = {"9p", "virtiofs", "ext4", "overlay", "squashfs", "erofs", "tmpfs", "fuse", "cgroup2",
			   NULL};
static const char *drv[] = {"virtio_blk", "virtio_net", "9pnet_virtio", "virtio_console",
			    "vmw_vsock_virtio_transport", NULL};

extern char **environ;
static char **init_argv;
int net_check(const char *ifname, const char *cidr, const char *peer);
int bench_run(int ms);
int vdso_check(void);
int hostvdso_check(int strict);
int sigbus_check(void);
int pgtables_check(int n);
int badexec_check(int ms);
int sigload_check(const char *dev);
int vecnet_check(const char *ifname, const char *peer);
int forksig_check(int secs);
int maplimit_check(long pages, int secs);
int ext4_check(const char *dev, int n);
int tlbsmp_check(int secs);
int unmap2_check(int secs);
int filemap_check(const char *line), stands_check(const char *line);
int refill_check(int secs);
int refill_upper_check(const char *part, int secs);
int inproc_check(const char *line);
int textpatch_check(const char *line);
int oddflags_check(int secs);
int freerep_check(long mib, const char *dir, int secs);
int fusemap_check(void);
int thpsplit_check(void);
int swapthp_check(const char *dev, long mib, long limit);
int forkburst_check(int n, int ms);
int umlthreads_check(const char *line);
int moveback_check(void), stale5_check(const char *dev), stale5_cg_exec(const char *dir), smaps_check(void);

// The built-in tuning: each file must contain the text (lru_gen: any
// value but 0x0000).
static const struct {
	const char *path, *want;
} tune[] = {
	{"/sys/module/zswap/parameters/enabled", "Y"},
	{"/sys/module/zswap/parameters/compressor", "zstd"},
	{"/sys/module/zswap/parameters/shrinker_enabled", "Y"},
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
		printf("podos-boot: tuning: zswap zstd with the shrinker, bbr, fq, thp madvise where offered, mglru\n");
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

int exists(const char *path)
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

// 1 when a module is loaded. The initramfs of a guest check holds no
// module, so each file system and driver that the checks find is built
// in. No /proc/modules: the kernel has no module support.
static int modules_check(void)
{
	char line[128];
	FILE *f = fopen("/proc/modules", "r");
	int bad = 0;

	if (!f)
		return 0;
	if (fgets(line, sizeof(line), f)) {
		printf("podos-boot: a module is loaded: %s", line);
		bad = 1;
	}
	fclose(f);
	if (!bad)
		printf("podos-boot: no module loaded\n");
	return bad;
}

// sched_ext and BPF LSM (bpf-ext.config): both need BTF and the JIT.
static int ext_check(void)
{
	int bad = 0;

	if (!exists("/sys/kernel/sched_ext")) {
		printf("podos-boot: no sched_ext: /sys/kernel/sched_ext is missing\n");
		bad = 1;
	}
	mount("securityfs", "/sys/kernel/security", "securityfs", 0, NULL);
	if (!file_has("/sys/kernel/security/lsm", "bpf")) {
		printf("podos-boot: BPF LSM is not in /sys/kernel/security/lsm\n");
		bad = 1;
	}
	return bad;
}

// cpu_check: a child runs a busy loop in user code for MS ms of CPU time.
// The kernel must account at least half of it as user time: "openssl
// speed" and other tools divide by the user time.
static int cpu_check(int ms)
{
	struct rusage ru;
	long user, sys;
	int st;
	pid_t p = fork();

	if (p == 0) {
		struct timespec t;
		volatile unsigned long n = 0;

		do {
			// Long against the system call below, which costs up to
			// 100 us in ptrace mode and is system time.
			for (int i = 0; i < 2000000; i++)
				n++;
			clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &t);
		} while (t.tv_sec * 1000L + t.tv_nsec / 1000000 < ms);
		_exit(0);
	}
	if (p < 0 || waitpid(p, &st, 0) != p || getrusage(RUSAGE_CHILDREN, &ru) != 0)
		return 0;
	user = ru.ru_utime.tv_sec * 1000L + ru.ru_utime.tv_usec / 1000;
	sys = ru.ru_stime.tv_sec * 1000L + ru.ru_stime.tv_usec / 1000;
	printf("podos-boot: cpu: %d ms busy: user %ld ms, system %ld ms\n", ms, user, sys);
	return user >= ms / 2;
}

// 1 when a word of argv or of the environment starts with prefix: the
// kernel gives init each word of its command line that no handler took.
static int noarg_check(const char *prefix)
{
	char **v[] = {init_argv, environ};
	int bad = 0;

	for (int k = 0; k < 2; k++)
		for (char **w = v[k]; w && *w; w++)
			if (strncmp(*w, prefix, strlen(prefix)) == 0) {
				printf("podos-boot: noarg: init got \"%s\"\n", *w);
				bad = 1;
			}
	return bad;
}

// The first boot (no mark in the hostfs directory dir): 12 processes live
// at once and end (the stubs of their MMs go to the stub pool of seccomp
// mode), then a reboot. The second boot returns 0.
static int reboot_check(const char *dir)
{
	int fds[2];

	mkdir("/rb", 0755);
	if (mount("none", "/rb", "hostfs", 0, dir) != 0) {
		printf("podos-boot: reboot: cannot mount hostfs %s: %s\n", dir, strerror(errno));
		return 1;
	}
	if (exists("/rb/second")) {
		printf("podos-boot: reboot: second boot\n");
		umount("/rb");
		return 0;
	}
	close(open("/rb/second", O_CREAT | O_WRONLY | O_CLOEXEC, 0644));
	umount("/rb");
	if (pipe(fds) != 0)
		return 1;
	for (int i = 0; i < 12; i++)
		if (fork() == 0) {
			char c;

			close(fds[1]);
			_exit(read(fds[0], &c, 1) < 0);
		}
	close(fds[0]);
	close(fds[1]);
	while (wait(NULL) > 0)
		;
	printf("podos-boot: reboot: first boot, 12 processes ended, reboot\n");
	fflush(stdout);
	sync();
	reboot(RB_AUTOBOOT);
	return 1;
}

// The checks with no argument: the line of the list, and what it runs.
static const struct {
	const char *name;
	int (*check)(void);
} plain[] = {
	{"vdso\n", vdso_check}, {"sigbus\n", sigbus_check}, {"nxjump\n", nxjump_check}, {"nxjump limit\n", nxlimit_check},
	{"fusemap\n", fusemap_check}, {"thpsplit\n", thpsplit_check}, {"uffd\n", uffd_check},
	{"xt6\n", xt6_check}, {"nat\n", nat_check}, {"segbase\n", segbase_check}, {"bigrange\n", bigrange_check}, {"populate\n", populate_check}, {"gsinsn\n", gsinsn_check}, {"fpregs\n", fpregs_check}, {"swapwin\n", swapwin_check}, {"smaps\n", smaps_check}, {"moveback\n", moveback_check}, {"forkframe\n", forkframe_check}, {NULL, NULL},
};

// Run the checks of the list file path; -1 when there is no such file.
static int list_check(const char *path)
{
	char line[320], a[256], b[64], c[64];
	FILE *f = fopen(path, "r");
	int bad = 0, ms, i;
	long pages;

	if (!f)
		return -1;
	while (fgets(line, sizeof(line), f)) {
		int ok = 1;

		b[0] = 0;
		for (i = 0; plain[i].name && strcmp(line, plain[i].name) != 0; i++)
			;
		if (plain[i].name)
			ok = !plain[i].check();
		else if (sscanf(line, "fs %255s", a) == 1)
			ok = has_fs(a);
		else if (sscanf(line, "path %255s", a) == 1)
			ok = exists(a);
		else if (sscanf(line, "file %255s %63s", a, b) == 2)
			ok = file_has(a, b);
		else if (sscanf(line, "net %255s %63s %63s", a, b, c) == 3)
			ok = !net_check(a, b, c);
		else if (sscanf(line, "vecnet %255s %63s", a, b) == 2)
			ok = !vecnet_check(a, b);
		else if (sscanf(line, "forksig %d", &ms) == 1)
			ok = !forksig_check(ms);
		else if (sscanf(line, "cpu %d", &ms) == 1)
			ok = ms > 0 && cpu_check(ms);
		else if (sscanf(line, "bench %d", &ms) == 1)
			ok = !bench_run(ms > 0 ? ms : 1);
		else if (sscanf(line, "maplimit %ld %d", &pages, &ms) == 2)
			ok = !maplimit_check(pages, ms);
		else if (sscanf(line, "ext4rw %255s %d", a, &ms) == 2) ok = !ext4_check(a, ms);
		else if (sscanf(line, "stale5 %255s", a) == 1) ok = !stale5_check(a);
		else if (sscanf(line, "freerep %ld %255s %d", &pages, a, &ms) == 3) ok = !freerep_check(pages, a, ms);
		else if (sscanf(line, "hostvdso %d", &ms) == 1) ok = !hostvdso_check(ms);
		else if (strcmp(line, "panic\n") == 0)	/* never comes back */
			ok = !write(open("/proc/sysrq-trigger", O_WRONLY), "c", 1);
		else if (sscanf(line, "pgtables %d", &ms) == 1)
			ok = !pgtables_check(ms);
		else if (sscanf(line, "badexec %d", &ms) == 1)
			ok = ms > 0 && !badexec_check(ms);
		else if (sscanf(line, "swapthp %255s %ld %d", a, &pages, &ms) == 3)
			ok = !swapthp_check(a, pages, ms);
		else if (sscanf(line, "forkburst %ld %d", &pages, &ms) == 2)
			ok = !forkburst_check(pages, ms);
		else if (sscanf(line, "sigload %255s", a) == 1)
			ok = !sigload_check(a);
		else if (sscanf(line, "tlbsmp %d", &ms) == 1)
			ok = !tlbsmp_check(ms);
		else if (sscanf(line, "unmap2 %d", &ms) == 1)
			ok = !unmap2_check(ms);
		else if ((ms = filemap_check(line)) >= 0 || (ms = stands_check(line)) >= 0)	// stands.c: standstill, helddisk
			ok = !ms;
		else if (sscanf(line, "refill %d", &ms) == 1)
			ok = !refill_check(ms);
		else if (sscanf(line, "upper %d", &ms) == 1 || sscanf(line, "low %d", &ms) == 1)
			ok = !refill_upper_check(line[0] == 'u' ? "upper" : "low", ms);
		else if (!strncmp(line, "guestpages", 10) || !strncmp(line, "cowprot", 7) || !strncmp(line, "forkcow", 7) ||
			 !strncmp(line, "badframe", 8) || !strncmp(line, "fill ", 5) || !strncmp(line, "stacks", 6) || !strncmp(line, "aged ", 5) || !strncmp(line, "takes ", 6))
			ok = !inproc_check(line);	// inproc.c
		else if (!strncmp(line, "textpatch", 9))
			ok = !textpatch_check(line);
		else if (sscanf(line, "oddflags %d", &ms) == 1)
			ok = !oddflags_check(ms);
		else if (sscanf(line, "noarg %255s", a) == 1)
			ok = !noarg_check(a);
		else if (sscanf(line, "reboot %255s", a) == 1)
			ok = !reboot_check(a);
		else if (sscanf(line, "idle %d", &ms) == 1 && ms > 0) {
			printf("podos-boot: idle %d ms\n", ms);
			fflush(stdout);
			usleep(ms * 1000);
		}
		else if ((ms = umlthreads_check(line)) >= 0)
			ok = !ms;	// umlthreads.c
		else
			continue;
		if (!ok) {
			printf("podos-boot: check failed: %s", line);
			bad = 1;
		}
	}
	fclose(f);
	if (!bad)
		printf("podos-boot: every check of %s passed\n", path);
	return bad;
}

int main(int argc, char **argv)
{
	struct utsname u;
	int bad = 0, i, r;

	if (argc > 1 && strcmp(argv[1], "-exit") == 0 && getpid() != 1)
		return 0;
	if (argc > 1 && strcmp(argv[1], "-fpregs") == 0) return fpregs_exec();
	if (argc > 2 && strcmp(argv[1], "-stale5-cg") == 0) return stale5_cg_exec(argv[2]);
	if (argc > 1 && (strcmp(argv[1], "-gsbase") == 0 || strcmp(argv[1], "-nxjump") == 0))
		return argv[1][1] == 'g' ? segbase_exec() : nxjump_exec();
	init_argv = argv;
	mkdir("/proc", 0755);
	mkdir("/sys", 0755);
	mount("proc", "/proc", "proc", 0, NULL);
	mount("sysfs", "/sys", "sysfs", 0, NULL);
	uname(&u);
	printf("podos-boot: %s %s %s\n", u.sysname, u.release, u.machine);
	bad = bpf_check() | cgroup_check() | clock_check() | btf_check();
	if ((r = list_check("/checks")) >= 0) {
		bad |= r;
		goto out;
	}
	bad |= tuning_check() | jit_check() | ext_check() | ikconfig_check();
	if (exists("/modules.order")) {
		bad |= uffd_check() | vmalloc_check() | (host_check() != 1);
		goto out;
	}
	bad |= modules_check() | features_check();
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
	// /extra: checks of the list format after the default lists (a QEMU
	// target: swapthp on a second virtio disk).
	if ((r = list_check("/extra")) > 0)
		bad = 1;
out:
	printf(bad ? "PODOS-BOOT-FAIL\n" : "PODOS-BOOT-OK\n");
	fflush(stdout);
	sync();
	reboot(RB_POWER_OFF);
	return 1;
}
