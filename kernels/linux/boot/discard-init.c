// SPDX-License-Identifier: 0BSD
// The /init of discard.sh: small files are deleted on an ext4 with the
// mount option "discard", and the block layer says what went to the disk.
//
//   storm=N     write 2 N files of 16 KiB, delete each second one, then the
//               others. Each file of the second half lies in a free area
//               that grows with each file: a kernel that discards the whole
//               area for each file sends the same blocks again and again.
//   big=MB      write one file of this size and delete it: the disk gets a few
//               large discards
//   remount=N   delete N files, then remount with "nodiscard": the queue ends
//
// Lines "discard: ..." give the numbers. The last line is PODOS-BOOT-OK or
// PODOS-BOOT-FAIL.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

#define FILE_KIB 16

struct stat_line {
	unsigned long long ios, sectors, ms;
};

static int bad;
static volatile int stop;
static double worst_ms, sum_ms;
static int syncs;

static double now(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec + t.tv_nsec / 1e9;
}

static struct stat_line disk(void)
{
	unsigned long long v[17] = { 0 };
	struct stat_line s = { 0 };
	FILE *f = fopen("/sys/block/ubda/stat", "r");
	int n = 0;

	while (f && n < 17 && fscanf(f, "%llu", &v[n]) == 1)
		n++;
	if (f)
		fclose(f);
	if (n < 15) {
		printf("discard: no discard numbers in the stat file of ubda\n");
		bad = 1;
	}
	s.ios = v[11], s.sectors = v[13], s.ms = v[14];
	return s;
}

static void name(char *p, int i)
{
	sprintf(p, "/m/%d/%d", i / 1000, i);
}

static void fill(int n)
{
	static char buf[FILE_KIB << 10];
	char p[64];
	int i, fd;

	memset(buf, 0x5a, sizeof(buf));
	for (i = 0; i < n; i++) {
		if (i % 1000 == 0) {
			sprintf(p, "/m/%d", i / 1000);
			mkdir(p, 0755);
		}
		name(p, i);
		fd = open(p, O_WRONLY | O_CREAT | O_TRUNC, 0600);
		if (fd < 0 || write(fd, buf, sizeof(buf)) != sizeof(buf)) {
			printf("discard: %s: %s\n", p, strerror(errno));
			bad = 1;
			return;
		}
		close(fd);
	}
	sync();
}

static void drop(int from, int step, int n)
{
	char p[64];
	int i;

	for (i = from; i < n; i += step) {
		name(p, i);
		unlink(p);
	}
	sync();
}

// An fsync() of a small file each 20 ms, as a login or a database does it.
static void *syncer(void *arg)
{
	int fd = open("/m/log", O_WRONLY | O_CREAT, 0600);
	double t;

	while (!stop) {
		t = now();
		if (pwrite(fd, "x", 1, 0) != 1 || fsync(fd)) {
			printf("discard: fsync: %s\n", strerror(errno));
			bad = 1;
		}
		t = (now() - t) * 1000;
		if (t > worst_ms)
			worst_ms = t;
		sum_ms += t;
		syncs++;
		usleep(20000);
	}
	close(fd);
	return NULL;
}

// Wait until no discard ended for a second, and for the first one longer: the
// disk counts a discard at its end. The time of the last one.
static double quiet(unsigned long long before, double start, double limit)
{
	struct stat_line a = disk(), b;
	// seen: the freeing itself can take longer than the second without one.
	double last = start, seen = now();

	while (now() - seen < (a.ios == before ? 20 : 1) && now() - start < limit) {
		usleep(50000);
		b = disk();
		if (b.ios != a.ios)
			last = seen = now();
		a = b;
	}
	return last - start;
}

static void storm(int n)
{
	struct stat_line a, b;
	unsigned long long freed = (unsigned long long)n * FILE_KIB, sent;
	pthread_t t;
	double start, took;
	int half;

	fill(2 * n);
	for (half = 0; half < 2 && !bad; half++) {
		a = disk();
		stop = 0, worst_ms = 0, sum_ms = 0, syncs = 0;
		start = now();
		pthread_create(&t, NULL, syncer, NULL);
		drop(half, 2, 2 * n);
		took = quiet(a.ios, start, 60);
		stop = 1;
		pthread_join(t, NULL);
		b = disk();
		sent = (b.sectors - a.sectors) / 2;
		printf("discard: half %d: freed %llu KiB, sent %llu KiB in %llu discards, %.1f times, queue empty after %.1f s, fsync mean %.1f ms worst %.0f ms\n",
		       half + 1, freed, sent, b.ios - a.ios, (double)sent / freed, took, sum_ms / (syncs ?: 1), worst_ms);
		if (sent < freed * 9 / 10) {
			printf("discard: fail: the disk did not get the freed blocks\n");
			bad = 1;
		}
		if (sent > freed * 2) {
			printf("discard: fail: the same blocks went to the disk again and again\n");
			bad = 1;
		}
	}
}

static void big(int mb)
{
	static char buf[1 << 20];
	struct stat_line a, b;
	pthread_t t;
	double start, took;
	int i, fd = open("/m/big", O_WRONLY | O_CREAT | O_TRUNC, 0600);

	memset(buf, 0x5a, sizeof(buf));
	for (i = 0; i < mb; i++)
		if (write(fd, buf, sizeof(buf)) != sizeof(buf)) {
			printf("discard: big: %s\n", strerror(errno));
			bad = 1;
			break;
		}
	close(fd);
	sync();
	a = disk();
	stop = 0, worst_ms = 0, sum_ms = 0, syncs = 0;
	start = now();
	pthread_create(&t, NULL, syncer, NULL);
	unlink("/m/big");
	sync();
	took = quiet(a.ios, start, 60);
	stop = 1;
	pthread_join(t, NULL);
	b = disk();
	printf("discard: big: freed %d MiB, sent %llu MiB in %llu discards of %.1f ms each, queue empty after %.1f s, fsync mean %.1f ms worst %.0f ms\n",
	       mb, (b.sectors - a.sectors) >> 11, b.ios - a.ios, (double)(b.ms - a.ms) / (b.ios - a.ios ?: 1), took, sum_ms / (syncs ?: 1), worst_ms);
	if ((b.sectors - a.sectors) >> 11 < (unsigned long long)mb * 9 / 10 || (b.sectors - a.sectors) >> 11 > (unsigned long long)mb * 2) {
		printf("discard: fail: not the blocks of the file\n");
		bad = 1;
	}
}

static void remount(int n)
{
	struct stat_line a, b, c;

	fill(2 * n);
	a = disk();
	drop(0, 2, 2 * n);
	quiet(a.ios, now(), 60);
	a = disk();
	drop(1, 2, 2 * n);
	if (mount("/dev/ubda", "/m", "ext4", MS_REMOUNT, "nodiscard")) {
		printf("discard: remount: %s\n", strerror(errno));
		bad = 1;
	}
	usleep(500000);
	b = disk();
	sleep(2);
	c = disk();
	printf("discard: remount: %llu discards before the remount with nodiscard, %llu in the 2 s after it\n", b.ios - a.ios, c.ios - b.ios);
	if (c.ios != b.ios) {
		printf("discard: fail: the queue goes on after a remount with nodiscard\n");
		bad = 1;
	}
}

int main(int argc, char **argv)
{
	const char *w;

	mkdir("/proc", 0755), mkdir("/sys", 0755), mkdir("/dev", 0755), mkdir("/m", 0755);
	mount("proc", "/proc", "proc", 0, NULL);
	mount("sysfs", "/sys", "sysfs", 0, NULL);
	mount("dev", "/dev", "devtmpfs", 0, NULL);
	setvbuf(stdout, NULL, _IOLBF, 0);
	if (mount("/dev/ubda", "/m", "ext4", 0, "discard")) {
		printf("discard: mount: %s\n", strerror(errno));
		bad = 1;
	} else {
		if ((w = getenv("storm")))
			storm(atoi(w));
		if ((w = getenv("big")))
			big(atoi(w));
		if ((w = getenv("remount")))
			remount(atoi(w));
		if (umount("/m")) {
			printf("discard: umount: %s\n", strerror(errno));
			bad = 1;
		}
	}
	printf(bad ? "PODOS-BOOT-FAIL\n" : "PODOS-BOOT-OK\n");
	fflush(stdout);
	sync();
	reboot(RB_POWER_OFF);
	return 1;
}
