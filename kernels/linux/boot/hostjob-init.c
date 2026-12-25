// SPDX-License-Identifier: 0BSD
// The /init of hostjob.sh (T-207): the console and hostfs, whose writes a host
// thread makes. Words of the command line:
//
//   mode=burst   1 MiB of numbered lines to the console, while the host holds
//                its file for the first seconds
//   mode=printk  300 lines to the kernel log, while another program floods the
//                console and the host holds its file
//   mode=panic   numbered lines to the kernel log, and then init ends
//   mode=files   on hostfs: a truncate beside a write-back; then writes of all
//                sizes, stores to mapped pages and truncates in turns, against a
//                copy in memory; then the same with write() only and an empty cache
//   mode=held    write to /h/held, or to the console with what=console, while the
//                host holds that file. The clock of each guest CPU goes on
//   mode=holes   256 MiB are used and free again, and go back to the host, which
//                holds up one of the calls. The clocks go on
//
// Lines "hostjob: ..." say what was found. The last line is PODOS-BOOT-OK or
// PODOS-BOOT-FAIL.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static long now_ms(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static int all(int fd, const char *b, size_t n)
{
	while (n) {
		ssize_t r = write(fd, b, n);

		if (r <= 0)
			return -1;
		b += r;
		n -= r;
	}
	return 0;
}

static int burst(void)
{
	int fd = open("/dev/console", O_WRONLY), bad = 0;
	char b[8192];
	size_t n = 0;

	printf("hostjob: begins\n");
	sleep(2);
	for (int i = 0; i < 16384; i++) {
		n += sprintf(b + n, "L%06d %056d\n", i, 0);
		if (n > sizeof(b) - 80) {
			bad |= all(fd, b, n);
			n = 0;
		}
	}
	bad |= all(fd, b, n);
	return bad;
}

static int printk_beside_flood(void)
{
	int fd = open("/dev/kmsg", O_WRONLY), con = open("/dev/console", O_WRONLY);
	static char b[4096];
	pid_t p;

	memset(b, '.', sizeof(b));
	b[sizeof(b) - 1] = '\n';
	printf("hostjob: begins\n");
	sleep(2);
	p = fork();
	if (p == 0)
		for (;;)
			if (write(con, b, sizeof(b)) < 0)
				_exit(1);
	sleep(1);	// the flood has all the room that it can get
	for (int i = 0; i < 300; i++) {
		dprintf(fd, "<1>P%05d %060d", i, 0);
		usleep(1000);
	}
	sleep(1);
	kill(p, SIGKILL);
	return p < 0 || fd < 0 || waitpid(p, NULL, 0) != p;
}

static int cut_beside_write_back(int files)
{
	static char data[65536];

	memset(data, 'a', sizeof(data));
	mkdir("/h/cut", 0755);
	for (int i = 0; i < files; i++) {
		char name[32], *m;
		pid_t p;
		int fd;

		snprintf(name, sizeof(name), "/h/cut/%d", i);
		fd = open(name, O_RDWR | O_CREAT, 0644);
		if (fd < 0 || all(fd, data, sizeof(data)))
			return -1;
		m = mmap(NULL, sizeof(data), PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
		if (m == MAP_FAILED)
			return -1;
		for (size_t k = 0; k < sizeof(data); k += 4096)
			m[k] = 'S';
		p = fork();
		if (p == 0) {
			sync_file_range(fd, 0, sizeof(data), SYNC_FILE_RANGE_WRITE | SYNC_FILE_RANGE_WAIT_AFTER);
			_exit(0);
		}
		for (volatile int k = 0; k < (i % 50) * 400; k++)
			;
		sched_yield();
		if (ftruncate(fd, 0))
			return -1;
		waitpid(p, NULL, 0);
		munmap(m, sizeof(data));
		fsync(fd);
		close(fd);
	}
	return 0;
}

#define FILE_MAX_SIZE	(3 << 20)
static int same(const char *when, int fd, const char *model, long size, int step)
{
	static char b[1 << 20];
	struct stat st;
	long at = 0, n;

	if (fstat(fd, &st) || st.st_size != size) {
		printf("hostjob: files: %s, step %d: %ld bytes, and it must be %ld\n", when, step, (long)st.st_size, size);
		return -1;
	}
	for (; at < size; at += n) {
		n = pread(fd, b, sizeof(b), at);
		if (n <= 0 || memcmp(b, model + at, n)) {
			printf("hostjob: files: %s, step %d: other data near %ld of %ld\n", when, step, at, size);
			return -1;
		}
	}
	return 0;
}

// "mapped": also stores to mapped pages. Else each page has bytes of write() only, and at times nothing of the rest of the page is in the cache
static int against_a_copy(int steps, int mapped)
{
	char *model = calloc(1, 2 * FILE_MAX_SIZE), *src = malloc(1 << 20), *m;
	int fd = open("/h/data", O_RDWR | O_CREAT | O_TRUNC, 0644), drop = open("/proc/sys/vm/drop_caches", O_WRONLY), i;
	long size = 0, at, n;

	m = mapped ? mmap(NULL, FILE_MAX_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0) : NULL;
	if (fd < 0 || drop < 0 || !model || !src || m == MAP_FAILED)
		return -1;
	srandom(207 + mapped);
	for (i = 0; i < steps; i++) {
		at = random() % (FILE_MAX_SIZE / 2);
		n = 1 + (random() % 3 ? random() % (mapped ? 9000 : 300) : random() % (1 << 20));
		if (!mapped && random() % 8 == 0 && (fsync(fd) || write(drop, "1", 1) != 1))
			return -1;
		switch (random() % 6) {
		case 0:		// shorter or longer
			if (ftruncate(fd, at))
				return -1;
			if (at < size)
				memset(model + at, 0, size - at);
			size = at;
			break;
		case 1:		// a store to mapped pages
			if (!mapped || at + n > size)
				break;
			memset(m + at, i, n);
			memset(model + at, i, n);
			if (random() % 2)
				msync(m, FILE_MAX_SIZE, MS_ASYNC);
			break;
		case 2:		// the source is the same file
			if (!mapped || n + 4096 > size)
				break;
			at = random() % (size - n);
			memcpy(src, model + at, n);
			if (pwrite(fd, m + at, n, size) != n)
				return -1;
			memcpy(model + size, src, n);
			size += n;
			break;
		default:
			for (long k = 0; k < n; k++)
				src[k] = random();
			if (pwrite(fd, src, n, at) != n)
				return -1;
			memcpy(model + at, src, n);
			if (at + n > size)
				size = at + n;
		}
		if (size > FILE_MAX_SIZE - (1 << 20)) {
			if (ftruncate(fd, 5000))
				return -1;
			memset(model + 5000, 0, size - 5000);
			size = 5000;
		}
		if (i % 20 == 0 && same("in the cache", fd, model, size, i))
			return -1;
	}
	if (mapped)
		munmap(m, FILE_MAX_SIZE);
	if (fsync(fd) || write(drop, "3", 1) != 1 || same("on the host", fd, model, size, steps))
		return -1;
	free(model);
	free(src);
	close(drop);
	return close(fd);
}

// Memory that was used and is free: the kernel gives it back to the host
static void use_and_free(void)
{
	size_t n = 256 << 20;
	char *m = mmap(NULL, n, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);

	if (m == MAP_FAILED)
		return;
	memset(m, 1, n);
	munmap(m, n);
}

static int held(const char *name)	// NULL: the holes
{
	long *longest = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0), gap = 0;
	int cpus = sysconf(_SC_NPROCESSORS_ONLN), fd = name ? open(name, O_WRONLY | O_CREAT, 0644) : -1, i;
	long end = now_ms() + 14000, slowest = 0, writes = 0;
	pid_t p[65];

	if (cpus > 64)
		cpus = 64;
	for (i = 0; i < cpus; i++) {
		p[i] = fork();
		if (p[i] == 0) {
			long last = now_ms(), t;
			cpu_set_t set;

			CPU_ZERO(&set);
			CPU_SET(i, &set);
			sched_setaffinity(0, sizeof(set), &set);
			while (last < end) {
				usleep(1000);
				t = now_ms();
				if (t - last > longest[i])
					longest[i] = t - last;
				last = t;
			}
			_exit(0);
		}
	}
	printf("hostjob: begins\n");
	if (!name) {
		use_and_free();
		sleep(12);
	}
	while (name && now_ms() < end) {
		long t = now_ms();

		if (write(fd, "a line for the host to hold up\n", 31) != 31)
			return -1;
		t = now_ms() - t;
		if (t > slowest)
			slowest = t;
		writes++;
		usleep(500);
	}
	for (i = 0; i < cpus; i++) {
		waitpid(p[i], NULL, 0);
		if (longest[i] > gap)
			gap = longest[i];
	}
	printf("\nhostjob: held: %ld writes, the longest %ld ms; the clock of a CPU stood still for %ld ms at most\n", writes, slowest, gap);
	return gap > 1000;
}

int main(void)
{
	const char *mode = getenv("mode"), *what = getenv("what");
	int bad = 1, fd;

	mkdir("/dev", 0755);
	mkdir("/proc", 0755);
	mkdir("/h", 0755);
	mount("dev", "/dev", "devtmpfs", 0, NULL);
	mount("proc", "/proc", "proc", 0, NULL);
	fd = open("/dev/console", O_RDWR);
	for (int i = 0; i < 3; i++)
		dup2(fd, i);
	setvbuf(stdout, NULL, _IONBF, 0);
	if (!mode)
		mode = "";
	if (!strcmp(mode, "panic")) {
		fd = open("/dev/kmsg", O_WRONLY);
		for (int i = 0; i < 300; i++)
			dprintf(fd, "<1>K%05d %060d", i, 0);
		_exit(3);
	}
	if (!strcmp(mode, "burst")) {
		bad = burst();
	} else if (!strcmp(mode, "printk")) {
		bad = printk_beside_flood();
	} else if (!strcmp(mode, "holes")) {
		bad = held(NULL);
	} else if (mount("none", "/h", "hostfs", 0, "")) {
		printf("hostjob: no hostfs: %s\n", strerror(errno));
	} else if (!strcmp(mode, "files")) {
		bad = cut_beside_write_back(400) || against_a_copy(1500, 1) || against_a_copy(1500, 0);
	} else if (!strcmp(mode, "held")) {
		bad = held(what ? "/dev/console" : "/h/held");
	}
	printf("\n%s\n", bad ? "PODOS-BOOT-FAIL" : "PODOS-BOOT-OK");
	sync();
	reboot(RB_POWER_OFF);
	return 0;
}
