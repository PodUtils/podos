// SPDX-License-Identifier: 0BSD
// The /init of the PVM host in pvm-nested.sh: it loads kvm-pvm.ko and its
// dependencies (/modules.order), starts the static QEMU of /qemu with KVM
// for a PVM guest, and then reads the kernel log of the host. kvm_pvm is the
// only vendor module, so KVM can run the guest only as a PVM guest.
// Result lines: "podos-pvm: ..." and PVM-HOST-OK or PVM-HOST-FAIL.
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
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

static int load_modules(void)
{
	char line[256];
	FILE *f = fopen("/modules.order", "r");
	int bad = !f;

	while (f && fgets(line, sizeof(line), f)) {
		line[strcspn(line, "\n")] = 0;
		int fd = open(line, O_RDONLY | O_CLOEXEC);

		if (fd < 0 || syscall(SYS_finit_module, fd, "", 0) != 0) {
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

// Run the command of /guest.args (one word on each line) to its end.
static int run_guest(void)
{
	static char args[8192];
	char *argv[64], *p, *save = NULL;
	int fd = open("/guest.args", O_RDONLY), n = 0, st;
	ssize_t len = fd < 0 ? -1 : read(fd, args, sizeof(args) - 1);
	time_t t0 = time(NULL);
	pid_t pid;

	if (len <= 0)
		return 1;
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
	if (pid < 0 || waitpid(pid, &st, 0) != pid)
		return 1;
	printf("\npodos-pvm: the guest ended after %ld s, status %#x\n", (long)(time(NULL) - t0), st);
	return st != 0;
}

// 1 when the kernel of the host reports a fault after the guest ran.
static int log_check(void)
{
	// "cut here" starts each WARN() and BUG(). The word WARNING alone is
	// also in the SRSO message of a normal boot on an AMD CPU.
	static const char *const fault[] = {
		"[ cut here ]", "BUG:", "Oops", "general protection", "Call Trace:",
		"Inject event in non-PVM mode", "host bug", "unknown exit_reason", "Unexpected #VE", NULL,
	};
	int n = klogctl(3, log_buf, sizeof(log_buf) - 1), i, bad = 0;
	char taint[32] = "";
	int fd = open("/proc/sys/kernel/tainted", O_RDONLY);

	if (n <= 0)
		return 1;
	log_buf[n] = 0;
	for (i = 0; fault[i]; i++)
		if (strstr(log_buf, fault[i])) {
			printf("podos-pvm: the log of the host has \"%s\"\n", fault[i]);
			bad = 1;
		}
	if (fd >= 0) {
		ssize_t len = read(fd, taint, sizeof(taint) - 1);

		taint[len > 0 ? len : 0] = 0;
		taint[strcspn(taint, "\n")] = 0;
		close(fd);
	}
	printf("podos-pvm: host taint %s\n", taint);
	return bad || strcmp(taint, "0") != 0;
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
	else
		bad = run_guest();
	bad |= log_check();
	printf(bad ? "PVM-HOST-FAIL\n" : "PVM-HOST-OK\n");
	fflush(stdout);
	sync();
	reboot(RB_POWER_OFF);
	return 1;
}
