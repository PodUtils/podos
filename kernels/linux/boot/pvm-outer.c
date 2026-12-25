// SPDX-License-Identifier: 0BSD
// The /init of the PVM host in pvm-nested.sh: it loads kvm-pvm.ko and its
// dependencies (/modules.order), starts the static QEMU of /qemu with KVM
// for each guest of /tests, and then reads the kernel log of the host. kvm_pvm
// is the only vendor module, so KVM can run a guest only as a PVM guest.
// Result lines: "podos-pvm: ..." and PVM-HOST-OK or PVM-HOST-FAIL.
#define _GNU_SOURCE
#include "pvm-tests.h"
#include "pvm-vm.h"

#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/klog.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static char log_buf[4 << 20];

// 1 when the CPU leaves the memory of the kernel readable to user mode (Meltdown).
// Such a host runs with pti=off, and a guest is in user mode: kvm_pvm must refuse
// to load there until the parameter says that the operator accepts it.
static int has_meltdown(void)
{
	char b[64] = "";
	int fd = open("/sys/devices/system/cpu/vulnerabilities/meltdown", O_RDONLY | O_CLOEXEC);

	if (fd < 0 || read(fd, b, sizeof(b) - 1) <= 0)
		b[0] = 0;
	if (fd >= 0)
		close(fd);
	return !strncmp(b, "Vulnerable", 10);
}

static int load_modules(void)
{
	char line[256];
	FILE *f = fopen("/modules.order", "r");
	int bad = !f, meltdown = has_meltdown();

	while (f && fgets(line, sizeof(line), f)) {
		line[strcspn(line, "\n")] = 0;
		int fd = open(line, O_RDONLY | O_CLOEXEC);
		int gated = meltdown && strstr(line, "kvm-pvm.ko") != NULL;

		if (gated) {
			int r = fd < 0 ? 0 : (int)syscall(SYS_finit_module, fd, "", 0);

			printf("podos-pvm: meltdown: this CPU has it, and kvm_pvm %s\n", r ? "refuses to load: ok" : "loads: FAIL");
			if (!r)
				return 1;
		}
		if (fd < 0 || syscall(SYS_finit_module, fd, gated ? "allow_meltdown=1" : "", 0) != 0) {
			printf("podos-pvm: cannot load %s: %s\n", line, strerror(errno));
			bad = 1;
		}
		if (fd >= 0)
			close(fd);
	}
	if (f)
		fclose(f);
	return bad || access("/sys/module/kvm_pvm", F_OK) || access("/dev/kvm", R_OK | W_OK);
}

// Start the command of FILE (one word on each line).
static pid_t start(const char *file)
{
	static char args[8192];
	char *argv[64], *p, *save = NULL;
	int fd = open(file, O_RDONLY | O_CLOEXEC), n = 0;
	ssize_t len = fd < 0 ? -1 : read(fd, args, sizeof(args) - 1);
	pid_t pid;

	if (fd >= 0)
		close(fd);
	if (len <= 0)
		return -1;
	args[len] = 0;
	for (p = strtok_r(args, "\n", &save); p && n < 63; p = strtok_r(NULL, "\n", &save))
		argv[n++] = p;
	argv[n] = NULL;
	fflush(stdout);
	pid = fork();
	if (pid == 0) {
		execv(argv[0], argv);
		_exit(127);
	}
	return pid;
}

// The boot check of pvm-guest; its console is the console of the host.
static int run_guest(void)
{
	time_t t0 = time(NULL);
	char sha[80] = "";
	FILE *f = fopen("/guest-image.sha256", "r");
	pid_t pid;
	int st;

	if (f && fgets(sha, sizeof(sha), f))
		printf("podos-pvm: guest-image %s", sha);
	if (f)
		fclose(f);
	pid = start("/args/boot");
	if (pid < 0 || waitpid(pid, &st, 0) != pid)
		return 1;
	printf("\npodos-pvm: the guest ended after %ld s, status %#x\n", (long)(time(NULL) - t0), st);
	return st != 0;
}

// 1 when the console file of a test guest has TEXT; with SHOW it is printed.
static int console_has(const char *file, const char *text, int show)
{
	static char buf[1 << 20];
	int fd = open(file, O_RDONLY | O_CLOEXEC);
	ssize_t n = fd < 0 ? 0 : read(fd, buf, sizeof(buf) - 1);
	char *l, *save = NULL;
	int found;

	if (fd >= 0)
		close(fd);
	buf[n > 0 ? n : 0] = 0;
	found = strstr(buf, text) != NULL;
	for (l = show ? strtok_r(buf, "\r\n", &save) : NULL; l; l = strtok_r(NULL, "\r\n", &save))
		if (strstr(l, "pvm-guest:") || strstr(l, "Kernel panic"))
			printf("  %s\n", strstr(l, "pvm-guest:") ? strstr(l, "pvm-guest:") : l);
	return found;
}

// One small guest of pvm-guest.c. NAME is WORD or WORD-VARIANT.
static int run_test(const char *name)
{
	char args[64], con[64], ok[64], word[32];
	int idle = !strcmp(name, "idle"), one_cpu = !strcmp(name, "cpuid"), bad = 0, st = 0, i;
	pid_t pid, busy = 0;

	snprintf(args, sizeof(args), "/args/%s", name);
	snprintf(con, sizeof(con), "/tmp/%s.log", name);
	snprintf(word, sizeof(word), "%.*s", (int)strcspn(name, "-"), name);
	snprintf(ok, sizeof(ok), "pvm-guest: %s ok", word);
	// The guest of cpuid shares CPU 1 with a busy program: the host then
	// switches the vCPU out while the guest has CPUID faulting on.
	if (one_cpu) {
		busy = hog(1);
		pin(1);
	}
	pid = start(args);
	if (one_cpu)
		unpin();
	if (idle) {
		for (i = 0; i < 600 && !console_has(con, "pvm-guest: idle", 0); i++)
			usleep(100000);
		bad = bad_root("/tmp/gdb");
	}
	for (i = 0; pid > 0 && i < 1800 && waitpid(pid, &st, WNOHANG) == 0; i++)
		usleep(100000);
	if (pid <= 0 || i == 1800) {
		printf("podos-pvm: test %s: the guest did not end\n", name);
		if (pid > 0) {
			kill(pid, SIGKILL);
			waitpid(pid, &st, 0);
		}
		bad = 1;
	}
	if (busy > 0) {
		kill(busy, SIGKILL);
		waitpid(busy, NULL, 0);
	}
	// The guest with the bad root must end, and not by its own hand.
	bad |= console_has(con, idle ? "nobody stopped" : ok, 1) == idle;
	bad |= st != 0;
	bad |= cpuid_canary() != 0;
	printf("podos-pvm: test %s: %s\n", name, bad ? "FAIL" : "ok");
	fflush(stdout);
	return bad;
}

static int run_tests(void)
{
	char line[64];
	FILE *f = fopen("/tests", "r");
	int bad = 0;

	while (f && fgets(line, sizeof(line), f)) {
		line[strcspn(line, "\n")] = 0;
		if (!strcmp(line, "boot"))
			bad |= run_guest();
		else if (!strcmp(line, "abi"))
			bad |= run_abi();
		else if (!strcmp(line, "stress"))
			bad |= run_stress();
		else
			bad |= run_test(line);
	}
	if (!f)
		return 1;
	fclose(f);
	return bad;
}

// The number of faults in the kernel log of the host since its boot.
int log_faults(int print)
{
	// "cut here" starts each WARN() and BUG(). The word WARNING alone is
	// also in the SRSO message of a normal boot on an AMD CPU.
	static const char *const fault[] = {
		"[ cut here ]", "BUG:", "Oops", "general protection", "Call Trace:", "unchecked MSR access",
		"Inject event in non-PVM mode", "host bug", "switcher bug", "unknown exit_reason", "Unexpected #VE", NULL,
	};
	int n = klogctl(3, log_buf, sizeof(log_buf) - 1), i, sum = 0;

	if (n <= 0)
		return 1;
	log_buf[n] = 0;
	for (i = 0; fault[i]; i++)
		for (const char *p = log_buf; (p = strstr(p, fault[i])); p++) {
			if (print)
				printf("podos-pvm: the log of the host has \"%s\"\n", fault[i]);
			sum++;
			if (print)
				break;
		}
	return sum;
}

static int log_check(void)
{
	int bad = log_faults(1) != 0, want = 0;
	char taint[32] = "", cmdline[4096] = "";
	int fd = open("/proc/sys/kernel/tainted", O_RDONLY);

	if (fd >= 0) {
		ssize_t len = read(fd, taint, sizeof(taint) - 1);

		taint[len > 0 ? len : 0] = 0;
		taint[strcspn(taint, "\n")] = 0;
		close(fd);
	}
	// setcpuid= is a test aid, and taints the kernel (TAINT_CPU_OUT_OF_SPEC).
	fd = open("/proc/cmdline", O_RDONLY);
	if (fd >= 0) {
		if (read(fd, cmdline, sizeof(cmdline) - 1) > 0 && strstr(cmdline, "setcpuid="))
			want = 4;
		close(fd);
	}
	printf("podos-pvm: host taint %s\n", taint);
	return bad || atoi(taint) != want;
}

static int five_levels(void)
{
	static char line[8192];
	FILE *f = fopen("/proc/cpuinfo", "r");
	int r = 0;

	while (f && !r && fgets(line, sizeof(line), f))
		r = !strncmp(line, "flags", 5) && strstr(line, " la57") != NULL;
	if (f)
		fclose(f);
	return r;
}

int main(void)
{
	int bad;

	mkdir("/proc", 0755);
	mkdir("/sys", 0755);
	mkdir("/dev", 0755);
	mkdir("/tmp", 01777);
	mount("proc", "/proc", "proc", 0, NULL);
	mount("sysfs", "/sys", "sysfs", 0, NULL);
	mount("devtmpfs", "/dev", "devtmpfs", 0, NULL);
	mount("tmpfs", "/tmp", "tmpfs", 0, NULL);
	bad = load_modules();
	if (bad)
		printf("podos-pvm: kvm_pvm gave no /dev/kvm\n");
	else {
		printf("podos-pvm: kvm_pvm is loaded, %d-level paging\n", five_levels() ? 5 : 4);
		show_mitigations();
		fflush(stdout);
		bad = run_tests();
	}
	bad |= log_check();
	printf(bad ? "PVM-HOST-FAIL\n" : "PVM-HOST-OK\n");
	fflush(stdout);
	sync();
	reboot(RB_POWER_OFF);
	return 1;
}
