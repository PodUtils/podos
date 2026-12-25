// SPDX-License-Identifier: 0BSD
// What fills files, shared memory and the process table, for guard.c.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/sysinfo.h>
#include <sys/wait.h>
#include <unistd.h>
#include "guard.h"

// What builds leave: inodes, a cache in small pieces, dirty pages.
void files(int n, int kb, double secs)
{
	static char buf[1 << 16];
	double end = now() + secs;
	char path[64];
	int fd, i, round;

	mkdir("/mnt", 0755);
	if (mount("/dev/ubdb", "/mnt", "ext4", 0, 0))
		printf("guard: files: no ext4 on /dev/ubdb\n");
	for (round = 0; now() < end; round++)
		for (i = 0; i < n && now() < end; i++) {
			snprintf(path, sizeof(path), "/mnt/%d", i / 1000);
			if (!round && i % 1000 == 0)
				mkdir(path, 0755);
			snprintf(path, sizeof(path), "/mnt/%d/%d", i / 1000, i);
			if (round & 1 && i & 1) {
				unlink(path);
				continue;
			}
			fd = open(path, (round & 1 ? O_RDONLY : O_RDWR | O_CREAT) | O_CLOEXEC, 0644);
			for (int k = 0; k < kb; k += 64)
				if ((round & 1 ? read(fd, buf, sizeof(buf)) : write(fd, buf, (size_t)(kb - k < 64 ? kb - k : 64) << 10)) < 0)
					printf("guard: files: %s has a fault\n", path);
			close(fd);
		}
	printf("guard: files: %d rounds of %d\n", round, n);
}

// A file in a tmpfs takes all that is free but "keep" MiB. Then its last 110 MiB go and come again, n times: they fit each time,
// also while free memory is on its way to the host (T-098). That is 2 s after a large free, up to 128 MiB at a time.
static int refill_to(int fd, long mb)
{
	static char buf[1 << 20];
	int st;
	pid_t p = fork();	// the OOM killer ends it, and the next round goes on

	for (; !p && mb > 0; mb--)
		if (write(fd, buf, sizeof(buf)) != sizeof(buf))
			_exit(1);
	if (!p)
		_exit(0);
	waitpid(p, &st, 0);
	return st != 0;
}

void refill(int n, long keep)
{
	struct sysinfo si;
	int fd, bad;
	off_t end;

	mkdir("/fill", 0755);
	if (mount("fill", "/fill", "tmpfs", 0, "size=100%") || (fd = open("/fill/f", O_RDWR | O_CREAT, 0600)) < 0 || sysinfo(&si))
		return (void)printf("guard: refill: no tmpfs\n");
	bad = refill_to(fd, (long)(si.freeram >> 20) - keep);
	end = lseek(fd, 0, SEEK_CUR);
	for (int i = 0; i < n; i++) {
		if (ftruncate(fd, end - (110 << 20)) || lseek(fd, 0, SEEK_END) < 0)
			bad++;
		nap(1.9 + i % 10 * 0.02);
		bad += refill_to(fd, 110);
	}
	printf("guard: refill: %d of %d rounds had no memory\n", bad, n);
}

static char *shared;
static volatile long shared_mb;
static const char *shared_name;

static void no_room(int sig)
{
	char line[96];
	int n = snprintf(line, sizeof(line), "guard: %s got %ld MiB, then signal %d\n", shared_name, shared_mb, sig);

	if (write(1, line, (size_t)n) < 0) {}
	_exit(0);
}

// A file in a tmpfs, or shared memory. No room is an answer (ENOSPC, SIGBUS), and the program says how much it had.
void shared_memory(const char *name, int mapped, long mb, double rate)
{
	static char buf[1 << 20];
	double t = now();
	int fd = -1;

	mkdir("/shm", 0755);
	if (mount("shm", "/shm", "tmpfs", 0, "size=100%"))
		printf("guard: shm: no tmpfs\n");
	shared_name = name;
	signal(SIGBUS, no_room);
	if (mapped)
		shared = mmap(0, (size_t)mb << 20, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	else
		fd = open("/shm/f", O_RDWR | O_CREAT | O_CLOEXEC, 0600);
	for (; shared_mb < mb; shared_mb++) {
		if (mapped)
			for (long j = 0; j < 1 << 20; j += 4096)
				shared[(shared_mb << 20) + j] = 1;
		else if (write(fd, buf, sizeof(buf)) != sizeof(buf)) {
			errno = 0;
			if (write(fd, buf, sizeof(buf)) >= 0)	// the first one was cut short: this one says why
				errno = 0;
			break;
		}
		nap(t + (double)(shared_mb + 1) / rate - now());
	}
	printf("guard: %s got %ld of %ld MiB%s%s\n", name, shared_mb, mb, shared_mb < mb ? ": " : "", shared_mb < mb ? strerror(errno) : "");
	fflush(stdout);
}

// The buffers of a database: shared memory of 512 MiB of which 100 are in use, and new pages at RATE MiB a second.
void buffers(const char *name, volatile int *ready, double rate)
{
	shared_name = name;
	signal(SIGBUS, no_room);
	shared = mmap(0, 512 << 20, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	madvise(shared, 512 << 20, MADV_NOHUGEPAGE);	// each new page is asked for
	for (long i = 0; i < 512 << 8; i++) {
		shared[i << 12] = 1;
		shared_mb = i >> 8;
		if (i == 100 << 8)
			*ready = 1;
		if (i >= 100 << 8 && !(i & 15))
			nap(1 / rate / 16);
	}
}

void remove_shared(void)
{
	mkdir("/shm", 0755);
	unlink("/shm/f");
}

// A crowd of small files in a tmpfs, as a build makes them
void small_files(const char *name, long mb, double rate)
{
	static char buf[1 << 18];
	double t = now();
	char path[32];
	long n = 0;

	mkdir("/shm", 0755);
	if (mount("shm", "/shm", "tmpfs", 0, "size=100%"))
		printf("guard: shm: no tmpfs\n");
	for (; n < mb * 4; n++) {
		int fd;

		snprintf(path, sizeof(path), "/shm/%ld", n);
		fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0600);
		if (fd < 0 || write(fd, buf, sizeof(buf)) != sizeof(buf))
			break;
		close(fd);
		nap(t + (double)(n + 1) / 4 / rate - now());
	}
	printf("guard: %s got %ld of %ld MiB in small files\n", name, n / 4, mb);
	fflush(stdout);
}

// Each child makes two more and takes 1 MiB. The first one ends them all after a while: they are a group.
void copies(long n, long mb)
{
	char *p = some(mb);

	touch(p, mb, 0, 1);
	nap(3);
	for (long i = 0; i < n; i++) {
		if (!fork()) {
			touch(p, mb, 0, 2);
			for (;;)
				pause();
		}
		nap(0.05);
	}
	for (;;)
		pause();
}

void bomb(double secs)
{
	pid_t first;

	fflush(stdout);
	first = fork();
	if (!first) {
		setpgid(0, 0);
		for (;;) {
			pid_t p = fork();

			if (p < 0) {
				nap(0.1);
				continue;
			}
			if (!p)
				touch(some(1), 1, 0, 1);
			else if (fork() > 0)
				for (;;)
					pause();
			else
				touch(some(1), 1, 0, 1);
		}
	}
	nap(secs);
	for (int i = 0; i < 20; i++) {
		kill(-first, SIGKILL);
		nap(0.1);
	}
	while (waitpid(-1, NULL, WNOHANG) > 0) {}
	printf("guard: the bomb is over\n");
	fflush(stdout);
	_exit(0);
}
