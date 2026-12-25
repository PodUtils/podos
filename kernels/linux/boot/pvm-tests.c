// SPDX-License-Identifier: 0BSD
// Host side of the tests of pvm-nested.sh: what a PVM guest must not do to
// its host (T-116). pvm-guest.c is the guest side.
#define _GNU_SOURCE
#include "pvm-tests.h"

#include <errno.h>
#include <fcntl.h>
#include <sched.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

void pin(int cpu)
{
	cpu_set_t s;

	CPU_ZERO(&s);
	CPU_SET(cpu, &s);
	sched_setaffinity(0, sizeof(s), &s);
}

void unpin(void)
{
	cpu_set_t s;

	memset(&s, 0xff, sizeof(s));
	sched_setaffinity(0, sizeof(s), &s);
}

pid_t hog(int cpu)
{
	pid_t pid = fork();

	if (pid == 0) {
		pin(cpu);
		for (;;)
			;
	}
	return pid;
}

static void nothing(int sig)
{
	(void)sig;
}

void alarm_on(int hz)
{
	struct itimerval t = {{0, hz ? 1000000 / hz : 0}, {0, hz ? 1000000 / hz : 0}};
	struct sigaction sa = {.sa_handler = nothing};

	sigaction(SIGALRM, &sa, NULL);
	setitimer(ITIMER_REAL, &t, NULL);
}

// The number of CPUs on which a program of the host gets a signal for CPUID.
int cpuid_canary(void)
{
	int n = (int)sysconf(_SC_NPROCESSORS_ONLN), bad = 0;

	for (int cpu = 0; cpu < n; cpu++) {
		int st = 0;
		pid_t pid = fork();

		if (pid == 0) {
			unsigned int a = 0, b, c = 0, d;

			pin(cpu);
			signal(SIGSEGV, SIG_DFL);
			__asm__ volatile("cpuid" : "+a"(a), "=b"(b), "+c"(c), "=d"(d));
			_exit(0);
		}
		if (pid < 0 || waitpid(pid, &st, 0) != pid || st != 0) {
			printf("podos-pvm: CPUID in a host program on CPU %d: status %#x\n", cpu, st);
			bad++;
		}
	}
	return bad;
}

// One packet of the GDB remote protocol, and its answer in OUT. With no CMD
// it only reads the next packet.
static int packet(int fd, const char *cmd, char *out, size_t size)
{
	char buf[256], ch;
	unsigned int sum = 0;
	size_t n = 0;
	int in = 0;

	for (const char *p = cmd; p && *p; p++)
		sum += (unsigned char)*p;
	snprintf(buf, sizeof(buf), "$%s#%02x", cmd ? cmd : "", sum & 255);
	if (cmd && write(fd, buf, strlen(buf)) != (ssize_t)strlen(buf))
		return -1;
	if (!out)
		return 0;
	while (read(fd, &ch, 1) == 1) {
		if (ch == '$')
			in = 1, n = 0;
		else if (ch == '#' && in) {
			out[n] = 0;
			if (read(fd, buf, 2) != 2 || write(fd, "+", 1) != 1)
				return -1;
			return 0;
		} else if (in && n + 1 < size)
			out[n++] = ch;
	}
	return -1;
}

static int set_reg(int fd, int reg, uint64_t v)
{
	char cmd[64], out[64];
	int n = snprintf(cmd, sizeof(cmd), "P%x=", reg);

	for (int i = 0; i < 8; i++)
		n += snprintf(cmd + n, sizeof(cmd) - n, "%02x", (unsigned int)(v >> (8 * i)) & 255);
	return packet(fd, cmd, out, sizeof(out)) || strcmp(out, "OK");
}

static int get_reg(int fd, int reg, uint64_t *v)
{
	char cmd[16], out[64], hex[3] = "";

	snprintf(cmd, sizeof(cmd), "p%x", reg);
	if (packet(fd, cmd, out, sizeof(out)) || strlen(out) != 16)
		return -1;
	*v = 0;
	for (int i = 7; i >= 0; i--) {
		memcpy(hex, out + 2 * i, 2);
		*v = *v << 8 | strtoul(hex, NULL, 16);
	}
	return 0;
}

// Make the idle guest load a page table root that is in no memory slot. The
// idle loop waits behind the SYSCALL of the halt hypercall: with RIP on that
// instruction and other registers, the guest makes PVM_HC_LOAD_PGTBL.
int bad_root(const char *path)
{
	enum { RAX = 0, RBX = 1, R10 = 10, RIP = 16, LOAD_PGTBL = 0x17088200 };
	struct sockaddr_un sa = {.sun_family = AF_UNIX};
	struct timeval tv = {.tv_sec = 10};
	char cmd[64], out[16384];
	uint64_t rip = 0;
	int fd = socket(AF_UNIX, SOCK_STREAM, 0);

	snprintf(sa.sun_path, sizeof(sa.sun_path), "%s", path);
	setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
	if (fd < 0 || connect(fd, (struct sockaddr *)&sa, sizeof(sa))) {
		printf("podos-pvm: root: no gdbstub: %s\n", strerror(errno));
		return 1;
	}
	for (int i = 0; i < 100; i++) {
		// "g" makes QEMU read the registers of the vCPU: "p" and "P" do not.
		if (packet(fd, "g", out, sizeof(out)) || get_reg(fd, RIP, &rip))
			break;
		snprintf(cmd, sizeof(cmd), "m%llx,2", (unsigned long long)rip - 2);
		if (rip >> 63 && !packet(fd, cmd, out, sizeof(out)) && !strcmp(out, "0f05")) {
			if (set_reg(fd, RAX, LOAD_PGTBL) || set_reg(fd, RBX, 1) ||
			    set_reg(fd, R10, 1ULL << 36) || set_reg(fd, RIP, rip - 2))
				break;
			printf("podos-pvm: root: the guest loads the root 0x1000000000 at %#llx\n",
			       (unsigned long long)rip - 2);
			fflush(stdout);
			packet(fd, "c", NULL, 0);
			// Keep the connection: its end would not stop the guest.
			return 0;
		}
		packet(fd, "c", NULL, 0);
		usleep(50000);
		// The guest stops, and QEMU says so with a packet of its own.
		if (write(fd, "\3", 1) != 1 || packet(fd, NULL, out, sizeof(out)))
			break;
	}
	printf("podos-pvm: root: the guest was not in its idle loop (RIP %#llx)\n", (unsigned long long)rip);
	return 1;
}

static void show(const char *dir, const char *name)
{
	char path[128], line[256];
	FILE *f;

	snprintf(path, sizeof(path), "%s/%s", dir, name);
	f = fopen(path, "r");
	if (f && fgets(line, sizeof(line), f))
		printf("podos-pvm: %s: %s", name, line);
	if (f)
		fclose(f);
}

// The mitigations of the host, and the switcher as the CPU runs it: the
// alternatives are in it. Decode the bytes with objdump.
void show_mitigations(void)
{
	static const char *const v[] = {"itlb_multihit", "l1tf", "mds", "mmio_stale_data", "retbleed",
		"spec_rstack_overflow", "spectre_v1", "spectre_v2", "srbds", "tsa", "vmscape", NULL};
	static unsigned char code[1536];
	char line[256], name[128];
	unsigned long long addr = 0, a;
	uint64_t eh[8], ph[7];
	FILE *f = fopen("/proc/kallsyms", "r");
	int fd = open("/proc/kcore", O_RDONLY);
	uint16_t n = 0;

	for (int i = 0; v[i]; i++)
		show("/sys/devices/system/cpu/vulnerabilities", v[i]);
	while (f && !addr && fgets(line, sizeof(line), f))
		if (sscanf(line, "%llx %*c %127s", &a, name) == 2 && !strcmp(name, "switcher_enter_guest"))
			addr = a;
	if (f)
		fclose(f);
	if (fd < 0 || !addr || pread(fd, eh, sizeof(eh), 0) != sizeof(eh) || pread(fd, &n, 2, 56) != 2) {
		printf("podos-pvm: switcher: not readable (kcore %d, symbol %#llx)\n", fd, addr);
		return;
	}
	for (int i = 0; i < n; i++) {
		if (pread(fd, ph, sizeof(ph), eh[4] + i * sizeof(ph)) != sizeof(ph))
			break;
		if (addr < ph[2] || addr - ph[2] >= ph[5] || pread(fd, code, sizeof(code), ph[1] + (addr - ph[2])) != sizeof(code))
			continue;
		for (size_t k = 0; k < sizeof(code); k++) {
			if (k % 64 == 0)
				printf("%spodos-pvm: switcher %#llx ", k ? "\n" : "", addr + k);
			printf("%02x", code[k]);
		}
		printf("\n");
		break;
	}
	close(fd);
}
