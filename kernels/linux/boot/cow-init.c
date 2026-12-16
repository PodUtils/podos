// SPDX-License-Identifier: 0BSD
// The /init of the COW check (cow.sh, T-087): /dev/ubda is a small ext4
// behind a COW file. The word podoscow=ROUND of the command line gives the
// round. Round R > 1 first compares every file with what round R-1 left.
// Round 1 and 2 then write: four processes write FILES files each, with
// contents that follow from the round and the number of the file, in pieces
// of odd sizes, some with fsync() after each piece (a log that a database
// writes), and remove each seventh file. Then the file system is unmounted
// and the machine ends. Round 3 only compares.
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#define PROCS 4
#define FILES 60
#define MAXLEN (160 << 10)

static unsigned char want[MAXLEN], got[MAXLEN + 1];

static uint32_t next(uint32_t *s)
{
	*s ^= *s << 13;
	*s ^= *s >> 17;
	*s ^= *s << 5;
	return *s;
}

// Round 2 rewrites the even files. The others keep what round 1 wrote.
static int writer(int round, int f)
{
	return round >= 2 && f % 2 == 0 ? 2 : 1;
}

// 0 for a file that must not be there.
static size_t contents(int round, int p, int f)
{
	int w = writer(round, f);
	uint32_t s = 0x9E3779B9u * (uint32_t)(w * 10000 + p * 1000 + f + 1) | 1;
	size_t len = f % 3 == 0 ? 1 + next(&s) % 5000 : 1 + next(&s) % MAXLEN;

	if (f % 7 == 6)
		return 0;
	for (size_t i = 0; i < len; i++)
		want[i] = (unsigned char)(next(&s) >> 11) | 1;	// Never a block of zeros.
	return len;
}

static int compare(int round)
{
	char path[64];
	int bad = 0, n = 0;

	for (int p = 0; p < PROCS; p++)
		for (int f = 0; f < FILES; f++) {
			size_t len = contents(round, p, f);
			ssize_t r = 0, k = 0;
			int fd;

			snprintf(path, sizeof(path), "/mnt/d%d/f%d", p, f);
			fd = open(path, O_RDONLY | O_CLOEXEC);
			if (len == 0) {
				if (fd >= 0 || errno != ENOENT) {
					printf("podos-cow: %s is there\n", path);
					bad++;
				}
				if (fd >= 0)
					close(fd);
				continue;
			}
			while (fd >= 0 && (k = read(fd, got + r, sizeof(got) - r)) > 0)
				r += k;
			if (fd < 0 || k < 0 || (size_t)r != len || memcmp(got, want, len) != 0) {
				printf("podos-cow: %s is wrong: %zd bytes, not %zu%s%s\n", path, r, len, fd < 0 || k < 0 ? ": " : "",
				       fd < 0 || k < 0 ? strerror(errno) : "");
				bad++;
			}
			if (fd >= 0)
				close(fd);
			n++;
		}
	printf("podos-cow: compared %d files of round %d, %d wrong\n", n, round, bad);
	return bad;
}

// How often blk-mq sent a request again (patch 0046): more than 0 shows that
// the small pipe buffer had its effect.
static void requeues(void)
{
	char b[32] = "";
	int fd = open("/sys/module/ubd/parameters/requeues", O_RDONLY | O_CLOEXEC);

	if (fd >= 0 && read(fd, b, sizeof(b) - 1) > 0)
		printf("podos-cow: requeues %d\n", atoi(b));
	if (fd >= 0)
		close(fd);
}

static int write_files(int round, int p)
{
	char path[64];

	snprintf(path, sizeof(path), "/mnt/d%d", p);
	if (mkdir(path, 0755) != 0 && errno != EEXIST)
		return 1;
	for (int f = 0; f < FILES; f++) {
		size_t len, at = 0;
		uint32_t s = (uint32_t)(f + 1);
		int fd;

		if (writer(round, f) != round)
			continue;
		snprintf(path, sizeof(path), "/mnt/d%d/f%d", p, f);
		len = contents(round, p, f);
		// A file that must go is written before.
		fd = open(path, O_CREAT | O_WRONLY | O_CLOEXEC, 0644);
		if (fd < 0)
			return 1;
		while (at < len) {
			size_t n = 1 + next(&s) % 9000;

			if (n > len - at)
				n = len - at;
			if (write(fd, want + at, n) != (ssize_t)n)
				return 1;
			at += n;
			if (f % 5 == 0 && fsync(fd) != 0)
				return 1;
		}
		if (ftruncate(fd, (off_t)len) != 0 || close(fd) != 0)
			return 1;
		if (len == 0 && unlink(path) != 0)
			return 1;
	}
	return 0;
}

static int run(int round)
{
	int bad = 0, st;

	if (mount("/dev/ubda", "/mnt", "ext4", 0, NULL) != 0) {
		printf("podos-cow: cannot mount /dev/ubda: %s\n", strerror(errno));
		return 1;
	}
	if (round > 1)
		bad = compare(round - 1);
	for (int p = 0; round < 3 && p < PROCS; p++)
		if (fork() == 0)
			_exit(write_files(round, p));
	while (wait(&st) > 0)
		if (st != 0) {
			printf("podos-cow: a writer failed\n");
			bad++;
		}
	if (umount("/mnt") != 0) {
		printf("podos-cow: cannot unmount: %s\n", strerror(errno));
		bad++;
	}
	return bad;
}

int main(void)
{
	char line[4096] = "", *w;
	int fd, round = 0, st;

	mkdir("/proc", 0755);
	mkdir("/dev", 0755);
	mkdir("/mnt", 0755);
	mkdir("/sys", 0755);
	mount("sysfs", "/sys", "sysfs", 0, NULL);
	mount("proc", "/proc", "proc", 0, NULL);
	mount("dev", "/dev", "devtmpfs", 0, NULL);
	fd = open("/proc/cmdline", O_RDONLY | O_CLOEXEC);
	if (fd >= 0 && read(fd, line, sizeof(line) - 1) > 0 && (w = strstr(line, "podoscow=")))
		round = atoi(w + 9);
	st = round >= 1 && round <= 3 ? run(round) : 1;
	requeues();
	printf(st == 0 ? "PODOS-COW-OK\n" : "PODOS-COW-FAIL\n");
	fflush(stdout);
	sync();
	reboot(RB_POWER_OFF);
	return 1;
}
