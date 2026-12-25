// SPDX-License-Identifier: 0BSD
// The init of both guests of hostcpu.sh. In the outer guest, a machine whose CPU
// lacks a feature, it starts the UML kernel /linux and prints how that ends:
//   hostcpu: exit N
// In the inner guest, which has no /linux, it prints "hostcpu: guest up".
// Both then power off.
#include <stdio.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void)
{
	static char *const env[] = { "HOME=/tmp", "TMPDIR=/tmp", NULL };
	int status = 0;
	pid_t pid;

	setvbuf(stdout, NULL, _IONBF, 0);
	if (access("/linux", F_OK)) {
		puts("hostcpu: guest up");
		sync();
		reboot(RB_POWER_OFF);
		return 1;
	}
	mkdir("/proc", 0755);
	mkdir("/tmp", 01777);
	if (mount("proc", "/proc", "proc", 0, NULL) || mount("tmpfs", "/tmp", "tmpfs", 0, NULL))
		perror("hostcpu: mount");
	pid = fork();
	if (!pid) {
		dup2(1, 2);
		execle("/linux", "linux", "mem=128M", "ncpus=1", "initrd=/inner.cpio", "con0=fd:0,fd:1", "con=null", "panic=-1", NULL, env);
		_exit(127);
	}
	if (pid < 0 || waitpid(pid, &status, 0) != pid)
		perror("hostcpu: start");
	else if (WIFSIGNALED(status))
		printf("hostcpu: signal %d\n", WTERMSIG(status));
	else
		printf("hostcpu: exit %d\n", WEXITSTATUS(status));
	sync();
	reboot(RB_POWER_OFF);
	return 1;
}
