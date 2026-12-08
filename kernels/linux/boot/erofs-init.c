// SPDX-License-Identifier: 0BSD
// The /init of the EROFS mount check (erofs-check.sh). It mounts the
// erofs image of /dev/ubda read-only, puts a tmpfs upper over it in an
// overlay, and in a chroot to that overlay reads /etc/os-release, writes
// a marker to the upper layer, and runs /bin/sh of the image. Then it
// prints one result line and powers off. A mount that the kernel cannot
// decode fails here; the kernel log names the algorithm. Built static
// with zig cc. Result lines: PODOS-EROFS-OK, or PODOS-EROFS-FAIL with the
// failed step.
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#define MARKER "/podos-erofs-marker"

static void off(void)
{
	fflush(stdout);
	sync();
	reboot(RB_POWER_OFF);
	// reboot returns only on an error: stop, so the kernel panics and
	// panic=-1 ends the UML process.
	_exit(1);
}

static void fail(const char *step)
{
	printf("PODOS-EROFS-FAIL %s: %s\n", step, strerror(errno));
	off();
}

// The child: in the overlay, read os-release, write the marker, run the
// shell of the image. Exit codes go to the parent.
static int in_root(void)
{
	char buf[4096];
	int fd;
	ssize_t n;

	if (chroot("/root") != 0 || chdir("/") != 0)
		return 10;
	fd = open("/etc/os-release", O_RDONLY | O_CLOEXEC);
	if (fd < 0)
		return 11;
	n = read(fd, buf, sizeof(buf) - 1);
	close(fd);
	if (n <= 0)
		return 12;
	buf[n] = 0;
	for (char *l = strtok(buf, "\n"); l; l = strtok(NULL, "\n"))
		if (!strncmp(l, "ID=", 3) || !strncmp(l, "VERSION_ID=", 11) || !strncmp(l, "PRETTY_NAME=", 12))
			printf("PODOS-EROFS os-release %s\n", l);
	fd = open(MARKER, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0644);
	if (fd < 0 || write(fd, "podos\n", 6) != 6)
		return 13;
	close(fd);
	fflush(stdout);
	// A program of the image: its shell, with its own loader and C
	// library for a dynamic shell.
	execl("/bin/sh", "sh", "-c", "echo PODOS-EROFS-EXEC /bin/sh ran in the image", (char *)NULL);
	return 14;
}

int main(void)
{
	static const char *why[] = {"", "", "", "", "", "", "", "", "", "", "chroot", "open /etc/os-release",
				    "read /etc/os-release", "write the marker", "exec /bin/sh"};
	struct stat st;
	pid_t pid;
	int status;

	mkdir("/dev", 0755);
	mkdir("/proc", 0755);
	if (mount("devtmpfs", "/dev", "devtmpfs", 0, NULL) != 0 && errno != EBUSY)
		fail("mount devtmpfs");
	if (mount("proc", "/proc", "proc", 0, NULL) != 0)
		fail("mount proc");
	mkdir("/lower", 0755);
	mkdir("/rw", 0755);
	mkdir("/root", 0755);
	if (mount("/dev/ubda", "/lower", "erofs", MS_RDONLY, NULL) != 0)
		fail("mount erofs /dev/ubda");
	printf("PODOS-EROFS mounted /dev/ubda read-only as erofs\n");
	if (mount("tmpfs", "/rw", "tmpfs", 0, "size=16m") != 0)
		fail("mount tmpfs upper");
	if (mkdir("/rw/upper", 0755) != 0 || mkdir("/rw/work", 0755) != 0)
		fail("mkdir upper");
	if (mount("overlay", "/root", "overlay", 0, "lowerdir=/lower,upperdir=/rw/upper,workdir=/rw/work") != 0)
		fail("mount overlay");
	fflush(stdout);
	pid = fork();
	if (pid < 0)
		fail("fork");
	if (pid == 0)
		_exit(in_root());
	if (waitpid(pid, &status, 0) != pid)
		fail("waitpid");
	if (!WIFEXITED(status) || WEXITSTATUS(status) != 0) {
		int c = WIFEXITED(status) ? WEXITSTATUS(status) : -1;

		printf("PODOS-EROFS-FAIL in the image: %s (status 0x%x)\n",
		       c >= 10 && c <= 14 ? why[c] : "/bin/sh failed", (unsigned)status);
		off();
	}
	// The write went to the tmpfs upper, not to the read-only lower.
	if (stat("/rw/upper" MARKER, &st) != 0)
		fail("the marker is not in the upper layer");
	if (stat("/lower" MARKER, &st) == 0) {
		errno = EEXIST;
		fail("the marker is in the lower layer");
	}
	printf("PODOS-EROFS-OK\n");
	off();
	return 0;
}
