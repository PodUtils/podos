// SPDX-License-Identifier: 0BSD
// Checks of a guest CPU of uml-inproc that does not come back.
//
// "standstill" (T-208): a CPU spins for ever with interrupts off. The kernel
// says so and ends; the host looks at the exit code.
//
// "stophandoff S W" (T-208): two programs on CPU 1 wake each other for S seconds.
// The kernel stops the process that a guest CPU leaves, one time
// (um.stop_handoff=W). A host can do that at any moment. W=1: before it has woken
// the next thread. W=2: after that, and before it gives back its claim. CPU 0 is idle
// in that process and holds its other thread, so CPU 1 waits for a claim.
// The caller lets the process go on later. The guest is healthy and must live.
//
// "lostclaim K" (T-334): two programs on CPU 1 wake each other, and the kernel loses
// the claims of one of them (um.stop_handoff=3). That one waits for its turn for ever.
// K=1: both can be killed all the same. K=0: the kernel says so and ends; the host
// looks at the exit code.
//
// "lostclaim K" (T-334): two programs on CPU 1 wake each other, and the kernel loses
// the claims of one of them (um.stop_handoff=3). That one waits for its turn for ever.
// K=1: both can be killed all the same. K=0: the kernel says so and ends; the host
// looks at the exit code.
//
// "helddisk DEV S" (T-207): programs write 4 KiB to DEV with O_DIRECT for S
// seconds, while the host holds the lock of the file of that disk
// (hold-file.py). A clock runs on each guest CPU. A write can take as long as
// the host wants, but no clock may stand still with it: the CPU that wrote
// waited in the host itself, and took no interrupt. Then all others waited for
// it.
//
// "diskerror DEV" (T-207): the host refuses writes behind the middle of DEV for
// a while (limit-file.py). A host thread makes the write, and its error must
// come to the program that wrote: below the limit each write is done, a write
// over the limit and one behind it fail, and afterwards all is written again.
//
// "diskfull DEV" (T-207): the host has no room for the first writes of each
// thread (the caller sees to that with strace), and eight writers wait. Then a
// part of DEV is given back: that discard makes room, so it must not wait for
// the writes. Afterwards the writers end.
//
// "batch DEV" (T-207): three reads in one io_submit(). The host has each third
// read in its cache and no other (the caller sees to that with strace). One more
// read in each round moves that place, so the last of three is the one with the
// data in some rounds. Each read ends, and none waits until somebody reads again.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/aio_abi.h>
#include <linux/fs.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

int stands_check(const char *line);
int turns_check(const char *line);	// turns.c

#define WRITERS 80	// more than the 64 tags of a queue
static struct shared {
	long writes[WRITERS], longest[WRITERS], failed;
	long reads, read_longest;
	long gap[64];
	int stop;
} *sh;

static long now_us(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000000L + t.tv_nsec / 1000;
}

static void writer(const char *dev, int nr)
{
	char *b = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	int fd = open(dev, O_WRONLY | O_DIRECT);

	if (fd < 0 || b == MAP_FAILED) {
		sh->failed = 1;
		_exit(1);
	}
	memset(b, 'h', 4096);
	while (!__atomic_load_n(&sh->stop, __ATOMIC_RELAXED)) {
		long t = now_us();

		if (pwrite(fd, b, 4096, (nr * 500L + sh->writes[nr] % 500) * 4096) != 4096)
			sh->failed = 1;
		t = now_us() - t;
		if (t > sh->longest[nr])
			sh->longest[nr] = t;
		sh->writes[nr]++;
		usleep(200);
	}
	_exit(0);
}

// A read needs no lock of the file: it does not wait behind the writes
static void reader(const char *dev)
{
	char *b = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	int fd = open(dev, O_RDONLY | O_DIRECT);

	if (fd < 0 || b == MAP_FAILED)
		_exit(1);
	while (!__atomic_load_n(&sh->stop, __ATOMIC_RELAXED)) {
		long t = now_us();

		if (pread(fd, b, 4096, (200L << 20) + sh->reads % 1000 * 4096) != 4096)
			sh->failed = 1;
		t = now_us() - t;
		if (t > sh->read_longest)
			sh->read_longest = t;
		sh->reads++;
		usleep(1000);
	}
	_exit(0);
}

static void *clock_on(void *arg)
{
	int cpu = (int)(long)arg;
	long last = now_us();
	cpu_set_t set;

	CPU_ZERO(&set);
	CPU_SET(cpu, &set);
	sched_setaffinity(0, sizeof(set), &set);
	while (!__atomic_load_n(&sh->stop, __ATOMIC_RELAXED)) {
		long t;

		usleep(10000);
		t = now_us();
		if (t - last > sh->gap[cpu])
			sh->gap[cpu] = t - last;
		last = t;
	}
	return NULL;
}

static int helddisk(const char *dev, int seconds)
{
	int cpus = (int)sysconf(_SC_NPROCESSORS_ONLN), i, worst = 0;
	long longest = 0, writes = 0, end;
	pthread_t t[64];
	pid_t p[WRITERS + 1];

	mkdir("/dev", 0755);
	mount("dev", "/dev", "devtmpfs", 0, NULL);	// no harm when it is there
	if (access(dev, W_OK)) {
		printf("podos-boot: helddisk: no disk %s\n", dev);
		return 1;
	}
	sh = mmap(NULL, sizeof(*sh), PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	if (sh == MAP_FAILED || cpus < 1 || cpus > 64)
		return 1;
	for (i = 0; i <= WRITERS; i++) {
		p[i] = fork();
		if (p[i] == 0 && i == WRITERS)
			reader(dev);
		if (p[i] == 0)
			writer(dev, i);
		if (p[i] < 0)
			return 1;
	}
	for (i = 0; i < cpus; i++)
		if (pthread_create(&t[i], NULL, clock_on, (void *)(long)i))
			return 1;
	// The host looks for this line and begins.
	printf("podos-boot: helddisk: begins\n");
	fflush(stdout);
	end = now_us() + seconds * 1000000L;
	while (now_us() < end)
		usleep(100000);
	__atomic_store_n(&sh->stop, 1, __ATOMIC_RELAXED);
	for (i = 0; i < cpus; i++) {
		pthread_join(t[i], NULL);
		if (sh->gap[i] > sh->gap[worst])
			worst = i;
	}
	for (i = 0; i < WRITERS; i++) {
		waitpid(p[i], NULL, 0);
		writes += sh->writes[i];
		if (sh->longest[i] > longest)
			longest = sh->longest[i];
	}
	waitpid(p[WRITERS], NULL, 0);
	printf("podos-boot: helddisk: %ld writes, the longest %ld ms; %ld reads, the longest %ld ms; the clock of CPU %d stood still for %ld ms at most\n",
	       writes, longest / 1000, sh->reads, sh->read_longest / 1000, worst, sh->gap[worst] / 1000);
	return sh->failed || sh->gap[worst] > 700000 || sh->read_longest > 700000;
}

static int open_disk(const char *dev, int flags)
{
	mkdir("/dev", 0755);
	mount("dev", "/dev", "devtmpfs", 0, NULL);
	return open(dev, flags);
}

// 0: written and read back; EILSEQ: "written", and it is not there; else the
// error that the program got
static int put(int fd, char *b, char *back, size_t n, off_t at, int mark)
{
	memset(b, mark, n);
	errno = 0;
	if (pwrite(fd, b, n, at) != (ssize_t)n)
		return errno ? errno : EIO;
	return pread(fd, back, n, at) == (ssize_t)n && !memcmp(b, back, n) ? 0 : EILSEQ;
}

static int refused(int err)
{
	return err && err != EILSEQ;
}

static int diskerror(const char *dev)
{
	long big = 64 << 10, size, mid;
	char *b = mmap(NULL, 2 * big, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0), *back = b + big;
	int fd, i, below = 0, over = 0, behind = 0;

	fd = open_disk(dev, O_RDWR | O_DIRECT);
	size = lseek(fd, 0, SEEK_END);
	if (fd < 0 || b == MAP_FAILED || size < (4 << 20))
		return 1;
	mid = size / 2;
	if (put(fd, b, back, big, mid - big / 2, 1) || put(fd, b, back, 4096, size - 4096, 1))
		return 1;
	printf("podos-boot: diskerror: begins\n");
	fflush(stdout);
	for (i = 0; i < 600 && !put(fd, b, back, 4096, size - 4096, 2 + i % 9); i++)
		usleep(50000);	// until the host has its limit
	if (i == 600) {
		printf("podos-boot: diskerror: the host set no limit\n");
		return 1;
	}
	for (i = 0; i < 100; i++) {
		below += !put(fd, b, back, i % 2 ? big : 4096, i * big % (mid - big), 3 + i);
		over += refused(put(fd, b, back, big, mid - big / 2, 3 + i));
		behind += refused(put(fd, b, back, i % 2 ? big : 4096, mid + i * big % (mid - big), 3 + i));
	}
	printf("podos-boot: diskerror: of 100 each: %d below the limit written, %d over it and %d behind it refused\n", below, over, behind);
	fflush(stdout);
	for (i = 0; i < 600 && put(fd, b, back, 4096, size - 4096, 5); i++)
		usleep(50000);	// until the limit is gone
	i = put(fd, b, back, big, mid - big / 2, 6);
	printf("podos-boot: diskerror: without the limit: %s\n", i ? strerror(i) : "written");
	return below != 100 || over != 100 || behind != 100 || i;
}

static int diskfull(const char *dev)
{
	long size = 256 << 10;	// 32 requests of 64 KiB in flight: with all 64 tags in use no discard gets in (T-223)
	unsigned long long part[2] = { 0, 30 << 20 };
	char *b = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	int fd = open_disk(dev, O_RDWR | O_DIRECT), i, ended = 0, bad = 0, st;
	long t, discard;
	pid_t p[8], d;

	if (fd < 0 || b == MAP_FAILED)
		return 1;
	memset(b, 'f', size);
	for (i = 0; i < 8; i++) {
		p[i] = fork();
		if (p[i] == 0) {
			for (int k = 0; k < 4; k++)
				if (pwrite(fd, b, size, (40L << 20) + (i * 4 + k) * size) != size)
					_exit(1);
			_exit(0);
		}
	}
	sleep(2);
	for (i = 0; i < 8; i++)
		if (p[i] > 0 && waitpid(p[i], &st, WNOHANG) == p[i]) {
			p[i] = 0;
			ended++;
		}
	if (ended) {
		printf("podos-boot: diskfull: the host had room: it shows nothing\n");
		return 1;
	}
	t = now_us();
	d = fork();
	if (d == 0)
		_exit(!!ioctl(fd, BLKDISCARD, part));
	while (waitpid(d, &st, WNOHANG) == 0 && now_us() - t < 10000000)
		usleep(1000);
	discard = (now_us() - t) / 1000;
	while (ended < 8 && now_us() - t < 40000000) {
		for (i = 0; i < 8; i++)
			if (p[i] > 0 && waitpid(p[i], &st, WNOHANG) == p[i]) {
				bad += st != 0;
				p[i] = 0;
				ended++;
			}
		usleep(1000);
	}
	printf("podos-boot: diskfull: the discard took %ld ms, %d of 8 writers ended, %d with an error\n", discard, ended, bad);
	return discard > 3000 || ended != 8 || bad;
}

static int batch(const char *dev)
{
	static const long at[3] = { 10 << 20, 12 << 20, 14 << 20 };
	char *b = mmap(NULL, 3 * 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_POPULATE, -1, 0);
	int fd = open_disk(dev, O_RDONLY | O_DIRECT), i, round, n, least = 3;
	struct timespec three = { .tv_sec = 3 };
	struct io_event ev[3];
	aio_context_t ctx = 0;
	struct iocb cb[3], *list[3];

	if (fd < 0 || b == MAP_FAILED || syscall(SYS_io_setup, 8, &ctx))
		return 1;
	for (round = 0; round < 9; round++) {
		if (pread(fd, b, 4096, (20 << 20) + round * 65536) != 4096)
			return 1;
		usleep(300000);	// the threads of the disk sleep again
		for (i = 0; i < 3; i++) {
			cb[i] = (struct iocb){ .aio_fildes = fd, .aio_lio_opcode = IOCB_CMD_PREAD, .aio_buf = (unsigned long)(b + i * 4096),
					       .aio_nbytes = 4096, .aio_offset = at[i] + round * 65536 };
			list[i] = &cb[i];
		}
		if (syscall(SYS_io_submit, ctx, 3, list) != 3)
			return 1;
		n = (int)syscall(SYS_io_getevents, ctx, 3, 3, ev, &three);
		if (n < least)
			least = n;
		if (n < 3)
			break;
	}
	printf("podos-boot: batch: %d of 3 reads ended in the worst round\n", least);
	fflush(stdout);
	return least != 3;
}

// -1: not a line of this file
static int pin(int cpu)
{
	cpu_set_t set;

	CPU_ZERO(&set);
	CPU_SET(cpu, &set);
	return sched_setaffinity(0, sizeof(set), &set);
}

static int stophandoff(int secs, int where)
{
	int a[2], b[2], fd = open("/sys/module/um/parameters/stop_handoff", O_WRONLY);
	long t, last, longest = 0, end, n = 0;
	char c = 'x', w = (char)('0' + where);
	pid_t p;

	if (fd < 0 || pipe(a) || pipe(b))
		return 1;
	fflush(stdout);
	p = fork();
	if (p < 0 || pin(1))
		return 1;
	if (p == 0) {
		close(a[1]);
		close(b[0]);
		pin(0);
		while (read(a[0], &c, 1) == 1 && write(b[1], &c, 1) == 1)
			if (++n == 200)
				pin(1);		// CPU 0 stays in this process, idle
		_exit(0);
	}
	last = now_us();
	end = last + secs * 1000000L;
	do {
		if (++n == 1000 && write(fd, &w, 1) != 1)
			return 1;
		if (write(a[1], &c, 1) != 1 || read(b[0], &c, 1) != 1)
			return 1;
		t = now_us();
		if (t - last > longest)
			longest = t - last;
		last = t;
	} while (t < end);
	close(a[1]);
	waitpid(p, NULL, 0);
	printf("podos-boot: stophandoff: the guest CPU stood still for %ld s (stop %d)\n", longest / 1000000, where);
	return longest < 20000000;
}

static int lostclaim(int kill_them)
{
	int a[2], b[2], fd = open("/sys/module/um/parameters/stop_handoff", O_WRONLY), i, left = 2;
	char c = 'x';
	pid_t p[2];

	if (fd < 0 || pipe(a) || pipe(b) || pin(0))
		return 1;
	fflush(stdout);
	for (i = 0; i < 2; i++) {
		p[i] = fork();
		if (p[i] < 0)
			return 1;
		if (p[i])
			continue;
		pin(1);
		if (i == 0)
			for (long n = 0; write(a[1], &c, 1) == 1 && read(b[0], &c, 1) == 1; )
				if (++n == 1000 && write(fd, "3", 1) != 1)
					break;
		if (i == 1)
			while (read(a[0], &c, 1) == 1 && write(b[1], &c, 1) == 1)
				;
		_exit(1);
	}
	sleep(kill_them ? 5 : 100);
	for (i = 0; i < 2; i++)
		kill(p[i], SIGKILL);
	for (i = 0; i < 200 && left; i++) {
		while (left && waitpid(-1, NULL, WNOHANG) > 0)
			left--;
		usleep(100000);
	}
	printf("podos-boot: lostclaim: %d of 2 programs are left %d ms after the kill\n", left, i * 100);
	fflush(stdout);
	return left || !kill_them;
}

static int lostclaim(int kill_them)
{
	int a[2], b[2], fd = open("/sys/module/um/parameters/stop_handoff", O_WRONLY), i, left = 2;
	char c = 'x';
	pid_t p[2];

	if (fd < 0 || pipe(a) || pipe(b) || pin(0))
		return 1;
	fflush(stdout);
	for (i = 0; i < 2; i++) {
		p[i] = fork();
		if (p[i] < 0)
			return 1;
		if (p[i])
			continue;
		pin(1);
		if (i == 0)
			for (long n = 0; write(a[1], &c, 1) == 1 && read(b[0], &c, 1) == 1; )
				if (++n == 1000 && write(fd, "3", 1) != 1)
					break;
		if (i == 1)
			while (read(a[0], &c, 1) == 1 && write(b[1], &c, 1) == 1)
				;
		_exit(1);
	}
	sleep(kill_them ? 5 : 100);
	for (i = 0; i < 2; i++)
		kill(p[i], SIGKILL);
	for (i = 0; i < 200 && left; i++) {
		while (left && waitpid(-1, NULL, WNOHANG) > 0)
			left--;
		usleep(100000);
	}
	printf("podos-boot: lostclaim: %d of 2 programs are left %d ms after the kill\n", left, i * 100);
	fflush(stdout);
	return left || !kill_them;
}

int stands_check(const char *line)
{
	char dev[32];
	int s, w;

	if (!strncmp(line, "standstill", 10))	// never comes back
		return write(open("/sys/module/um/parameters/stand_still", O_WRONLY), "1", 1) != 1;
	if (sscanf(line, "stophandoff %d %d", &s, &w) == 2)
		return stophandoff(s, w);
	if (sscanf(line, "lostclaim %d", &s) == 1)
		return lostclaim(s);
	if (sscanf(line, "lostclaim %d", &s) == 1)
		return lostclaim(s);
	if (sscanf(line, "diskerror %31s", dev) == 1)
		return diskerror(dev);
	if (sscanf(line, "diskfull %31s", dev) == 1)
		return diskfull(dev);
	if (sscanf(line, "batch %31s", dev) == 1)
		return batch(dev);
	if (sscanf(line, "helddisk %31s %d", dev, &s) == 2)
		return helddisk(dev, s);
	return turns_check(line);
}
