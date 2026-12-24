// SPDX-License-Identifier: 0BSD
// "sigload DEV" of the UML boot check (init.c, T-113; umlsig.sh): the guest
// of a power-off by a host signal. Two processes make system calls all the
// time. This one writes a number that grows to the file "last" of the ext4
// on DEV, with no fsync(), and prints each number after its write. It never
// returns: the host sends SIGTERM or SIGINT to the UML process. The number
// on the disk must then not be lower than the last one that was printed
// before the signal.
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <unistd.h>

int sigload_check(const char *dev)
{
	char buf[16];
	int fd;

	mkdir("/dev", 0755);
	mkdir("/sl", 0755);
	if (mount("devtmpfs", "/dev", "devtmpfs", 0, NULL) != 0 && errno != EBUSY)
		return 1;
	if (mount(dev, "/sl", "ext4", 0, NULL) != 0 ||
	    (fd = open("/sl/last", O_CREAT | O_RDWR | O_CLOEXEC, 0644)) < 0) {
		printf("podos-boot: sigload: %s: %s\n", dev, strerror(errno));
		return 1;
	}
	for (int i = 0; i < 2; i++)
		if (fork() == 0)
			for (volatile unsigned long n = 0;; n++) {
				syscall(SYS_getppid);
				if (n % 7 == 0)
					for (volatile int k = 0; k < 3000; k++)
						;
			}
	for (int n = 1;; n++) {
		snprintf(buf, sizeof(buf), "%08d\n", n);
		if (pwrite(fd, buf, 9, 0) != 9) {
			printf("podos-boot: sigload: write: %s\n", strerror(errno));
			return 1;
		}
		printf("podos-boot: sigload: wrote %08d\n", n);
		fflush(stdout);
		usleep(20000);
	}
}
