// SPDX-License-Identifier: 0BSD
// The /init of grow.sh: /dev/ubda has a mounted ext4 and grows while a program
// writes to it. Word of the command line:
//
//   grow=rescan    ask for the new size with /sys/block/ubda/rescan
//   grow=mconsole  the host asks for it
//
// It prints "grow: ready" when the host may make the file larger. After the
// growth it resizes the file system as resize2fs does, fills it to beyond the
// old size, and reads everything back. Then the host makes the file smaller
// ("grow: small"): the disk must refuse that. Last, the disk gets 1 TiB
// ("grow: huge"). The last line is PODOS-BOOT-OK or PODOS-BOOT-FAIL.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/statfs.h>
#include <unistd.h>

#define MIB (1 << 20)
#define EXT4_IOC_RESIZE_FS _IOW('f', 16, uint64_t)

static int bad;
static volatile int stop;
static int laps;

static void ok(int good, const char *what)
{
	if (!good) {
		printf("grow: fail: %s (%s)\n", what, strerror(errno));
		bad = 1;
	}
}

static unsigned long long size(void)
{
	unsigned long long n = 0;
	FILE *f = fopen("/sys/block/ubda/size", "r");

	if (f) {
		if (fscanf(f, "%llu", &n) != 1)
			n = 0;
		fclose(f);
	}
	return n * 512;
}

static int rescan(void)
{
	int fd = open("/sys/block/ubda/rescan", O_WRONLY), r;

	if (fd < 0)
		return -1;
	r = write(fd, "1", 1);
	close(fd);
	return r == 1 ? 0 : -1;
}

// One MiB that follows from its number.
static void block(uint32_t *b, uint32_t n)
{
	uint32_t s = n * 0x9E3779B9u | 1;
	unsigned int i;

	for (i = 0; i < MIB / 4; i++) {
		s ^= s << 13, s ^= s >> 17, s ^= s << 5;
		b[i] = s;
	}
}

static int put(const char *path, int from, int mb)
{
	static __thread uint32_t b[MIB / 4];
	int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0600), i, r = fd < 0;

	for (i = 0; i < mb && !r; i++) {
		block(b, from + i);
		r = write(fd, b, MIB) != MIB;
	}
	r |= fsync(fd);
	close(fd);
	return r;
}

static int same(const char *path, int from, int mb)
{
	static __thread uint32_t b[MIB / 4], c[MIB / 4];
	int fd = open(path, O_RDONLY), i, r = fd < 0;

	for (i = 0; i < mb && !r; i++) {
		block(b, from + i);
		r = read(fd, c, MIB) != MIB || memcmp(b, c, MIB);
	}
	close(fd);
	return !r;
}

static void *writer(void *arg)
{
	(void)arg;
	while (!stop) {
		if (put("/m/busy", laps, 8)) {
			ok(0, "a write during the growth");
			break;
		}
		laps++;
	}
	return NULL;
}

int main(void)
{
	unsigned long long before, after;
	const char *how = getenv("grow") ?: "rescan";
	struct statfs a, b;
	uint64_t blocks;
	pthread_t t;
	int i, fd, mb;

	mkdir("/proc", 0755), mkdir("/sys", 0755), mkdir("/dev", 0755), mkdir("/m", 0755);
	mount("proc", "/proc", "proc", 0, NULL);
	mount("sysfs", "/sys", "sysfs", 0, NULL);
	mount("dev", "/dev", "devtmpfs", 0, NULL);
	setvbuf(stdout, NULL, _IOLBF, 0);
	ok(!mount("/dev/ubda", "/m", "ext4", 0, "discard"), "mount");
	ok(!put("/m/old", 1000, 32), "write a file before the growth");
	before = size();
	ok(!rescan() && size() == before, "a rescan with no new size changes nothing");
	statfs("/m", &a);
	pthread_create(&t, NULL, writer, NULL);
	printf("grow: ready\n");
	for (i = 0; i < 600 && size() == before; i++) {
		if (!strcmp(how, "rescan") && rescan()) {
			ok(0, "rescan");
			break;
		}
		usleep(50000);
	}
	after = size();
	ok(after > before, "the disk has a new size");

	// What resize2fs does for a mounted ext4.
	blocks = after / a.f_bsize;
	fd = open("/m", O_RDONLY);
	ok(!ioctl(fd, EXT4_IOC_RESIZE_FS, &blocks), "resize the mounted ext4");
	close(fd);
	ok(!statfs("/m", &b) && b.f_blocks > a.f_blocks, "the file system is larger");
	mb = before / MIB + (after - before) / MIB / 2;	// more than the old disk had room for
	ok(!put("/m/new", 2000, mb), "fill the new part");
	stop = 1;
	pthread_join(t, NULL);
	sync();
	fd = open("/proc/sys/vm/drop_caches", O_WRONLY);
	if (write(fd, "3", 1) != 1)
		ok(0, "drop the page cache");
	close(fd);
	ok(same("/m/old", 1000, 32), "the file from before the growth");
	ok(same("/m/new", 2000, mb), "the file in the new part");
	ok(!umount("/m"), "umount");

	printf("grow: small\n");
	for (i = 0; i < 600 && !rescan(); i++)
		usleep(50000);
	ok(i < 600 && errno == EINVAL && size() == after, "a smaller file is refused");
	printf("grow: huge\n");
	for (i = 0; i < 600 && size() == after; i++) {
		rescan();
		usleep(50000);
	}
	ok(size() == 1ULL << 40, "a disk of 1 TiB, for which the map of ubd.dirty= has room");
	printf("grow: %s: %llu MiB, then %llu MiB; the file system %llu MiB, then %llu MiB; %d MiB written after it; the writer did %d laps\n",
	       how, before >> 20, after >> 20, (unsigned long long)a.f_blocks * a.f_bsize >> 20,
	       (unsigned long long)b.f_blocks * b.f_bsize >> 20, mb, laps);
	printf(bad ? "PODOS-BOOT-FAIL\n" : "PODOS-BOOT-OK\n");
	fflush(stdout);
	reboot(RB_POWER_OFF);
	return 1;
}
