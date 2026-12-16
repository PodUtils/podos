/* SPDX-License-Identifier: 0BSD */
/* A disposable test disk, not a guest file system. */
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <unistd.h>

int main(void)
{
	char sector[512];
	mkdir("/dev", 0755);
	mount("devtmpfs", "/dev", "devtmpfs", 0, "");
	int fd = open("/dev/ubda", O_RDWR | O_SYNC);
	memset(sector, 0x51, sizeof(sector));
	if (fd < 0 || pwrite(fd, sector, sizeof(sector), 4096) != sizeof(sector) || fsync(fd)) {
		perror("write to test disk");
		return 1;
	}
	puts("CHECKPOINT-FIXTURE-READY");
	fflush(stdout);
	for (;;)
		pause();
}
