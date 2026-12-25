// SPDX-License-Identifier: 0BSD
// The /init of pcpfull.sh (T-176, patch 0200): the guest is full of tmpfs files but for 40 MiB. One CPU frees 110 MiB, and a
// program on another CPU takes them at once. Some of the free pages are in the lists of the first CPU, where no other one
// gets them. Linux must end nobody for them. Then a program takes more than there is, and that one must be ended.
#define _GNU_SOURCE
#include <fcntl.h>
#include <sched.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/sysinfo.h>
#include <sys/wait.h>
#include <unistd.h>

static void on(int cpu) { cpu_set_t s; CPU_ZERO(&s); CPU_SET(cpu, &s); sched_setaffinity(0, sizeof(s), &s); }

static int fill(int fd, long mb, int cpu)
{
	static char buf[1 << 20];
	int st;
	pid_t p = fork();

	if (!p) {
		on(cpu);
		for (; mb > 0; mb--)
			if (write(fd, buf, sizeof(buf)) != sizeof(buf))
				_exit(1);
		_exit(0);
	}
	waitpid(p, &st, 0);
	return st;
}

int main(void)
{
	int rounds = 60, keep = 40, bad = 0, cpus, fd, st;
	struct sysinfo si;
	off_t end;

	mkdir("/dev", 0755), mount("dev", "/dev", "devtmpfs", 0, 0);
	mkdir("/fill", 0755), mount("fill", "/fill", "tmpfs", 0, "size=100%");
	fd = open("/dev/console", O_RDWR); dup2(fd, 1); setvbuf(stdout, 0, _IONBF, 0);
	cpus = (int)sysconf(_SC_NPROCESSORS_ONLN);
	fd = open("/fill/f", O_RDWR | O_CREAT, 0600);
	sysinfo(&si);
	st = fill(fd, (long)(si.freeram >> 20) - keep, 0);
	sysinfo(&si);
	printf("pcpfull: %d CPUs, first fill %d, %ld MiB free\n", cpus, st, (long)(si.freeram >> 20));
	end = lseek(fd, 0, SEEK_CUR);
	for (int i = 0; i < rounds; i++) {
		on(i % cpus);
		if (ftruncate(fd, end - (110 << 20)) || lseek(fd, 0, SEEK_END) < 0)
			printf("pcpfull: no truncate\n");
		st = fill(fd, 110, (i + 1) % cpus);
		bad += st != 0;
	}
	st = fill(fd, 200, 0);		// there are 40
	printf("pcpfull: %d of %d rounds had no memory; a program that takes too much %s\n", bad, rounds, st ? "is ended" : "GOES ON");
	reboot(RB_POWER_OFF);
	return 0;
}
