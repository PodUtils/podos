// SPDX-License-Identifier: 0BSD
// What fills files, shared memory and the process table, for guard.c.
//
//   keep NAME MB 0          as "take", but as a child of init that has not run a program of its own (no exec)
//   herd NAME N MB          MB of memory and N children, which write to all of it in the same 5 s, 10 s after the start
//   twice NAME MB 0         shared memory that is mapped two times, to write and to execute, as a JIT has it
//   sparse NAME MB LIMIT    in a cgroup with LIMIT MiB: one byte in each 2 MiB of MB MiB
//   monitor NAME N 0        reads /proc/meminfo N times in a second
//   pipes NAME MB RATE      fills pipes that nobody reads, 1 MiB in each: only the kernel of the guest has this memory
//   socks NAME MB RATE      the same in sockets
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/resource.h>
#include <sys/socket.h>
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

// Pipes or sockets, 1 MiB in each, that nobody reads. No program and no file has this memory
static void kernel_memory(const char *name, int socks, long mb, double rate)
{
	static char buf[1 << 16];
	struct rlimit most = { 65536, 65536 };
	double t = now();
	long kb = 0;

	if (setrlimit(RLIMIT_NOFILE, &most))
		printf("guard: %s: no more than the usual number of files\n", name);
	for (; kb < mb << 10; nap(t + (double)kb / 1024 / rate - now())) {
		int fd[2], size = 4 << 20, n = 0;

		if (socks ? socketpair(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK, 0, fd) : pipe2(fd, O_NONBLOCK))
			break;
		if (socks ? setsockopt(fd[0], SOL_SOCKET, SO_SNDBUFFORCE, &size, sizeof(size)) : fcntl(fd[0], F_SETPIPE_SZ, 1 << 20) < 0)
			break;
		while (n < 16 && write(fd[!socks], buf, sizeof(buf)) == sizeof(buf))
			n++;
		if (!n)
			break;
		kb += n * 64;
	}
	printf("guard: %s got %ld of %ld MiB in %s\n", name, kb >> 10, mb, socks ? "sockets" : "pipes");
	fflush(stdout);
}

// A file in a tmpfs, or shared memory. No room is an answer (ENOSPC, SIGBUS), and the program says how much it had.
static void shared_memory(const char *name, int mapped, long mb, double rate)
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
static void small_files(const char *name, long mb, double rate)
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

// More children than the guard can ask in one look, and no single one of them takes much
static void herd(long n, long mb)
{
	double begin = now() + 10;
	char *p = some(mb);
	long made = 0;

	touch(p, mb, 0, 1);
	for (long i = 0; i < n; i++) {
		pid_t k = fork();

		if (!k) {
			nap(begin - now());
			nap((double)i / (double)n * 5.0 / (double)(mb * 16));	// not all at the same moment
			for (long j = 0; j < mb * 16; j++) {	// 64 KiB at a time
				memset(p + (j << 16), 2, 1 << 16);
				nap(5.0 / (double)(mb * 16));
			}
			for (;;)
				pause();
		}
		made += k > 0;
	}
	printf("guard: herd: %ld of %ld children, %.1f s before they write\n", made, n, begin - now());
	fflush(stdout);
}

// A JIT writes its code at one address and runs it at another. The memory is there once
static void mapped_twice(const char *name, long mb)
{
	size_t n = (size_t)mb << 20, sum = 0;
	int fd = memfd_create("code", MFD_CLOEXEC);
	char *w, *x;

	if (fd < 0 || ftruncate(fd, (off_t)n))
		return (void)printf("guard: %s: no memfd\n", name);
	w = mmap(0, n, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	x = mmap(0, n, PROT_READ | PROT_EXEC, MAP_SHARED, fd, 0);
	if (w == MAP_FAILED || x == MAP_FAILED)
		return (void)printf("guard: %s: no two mappings\n", name);
	touch(w, mb, 0, 1);
	for (size_t i = 0; i < n; i += 4096)
		sum += (size_t)x[i];
	printf("guard: %s has %ld MiB at two addresses, %zu of %zu pages are right\n", name, mb, sum, n >> 12);
}

static void put_in(const char *path, const char *text)
{
	int fd = open(path, O_WRONLY | O_CLOEXEC);

	if (fd < 0 || write(fd, text, strlen(text)) < 0)
		printf("guard: cannot write %s: %s\n", path, strerror(errno));
	close(fd);
}

// A heap with many arenas: little is used, and it lies far apart
static void sparse(const char *name, long mb, long limit)
{
	char text[32];

	mkdir("/cg", 0755);
	mount("cg", "/cg", "cgroup2", 0, 0);
	put_in("/cg/cgroup.subtree_control", "+memory");
	mkdir("/cg/small", 0755);
	snprintf(text, sizeof(text), "%ldM", limit);
	put_in("/cg/small/memory.max", text);
	put_in("/cg/small/cgroup.procs", "0");
	snprintf(text, sizeof(text), "%ld", mb);
	execl("/init", "init", "once", name, "0", text, "0", NULL);	// the guest has the memory from the next exec on
}

// What a program does that has just been started, and then it ends
void once(const char *name, long mb)
{
	char *p = some(mb), text[32] = "";
	int fd;

	if (strcmp(name, "sparse"))
		return touch(p, mb, 0, 1);
	for (long i = 0; i < mb; i += 2)
		p[i << 20] = 1;
	fd = open("/cg/small/memory.peak", O_RDONLY | O_CLOEXEC);
	if (fd < 0 || read(fd, text, sizeof(text) - 1) < 0)
		printf("guard: sparse: no memory.peak\n");
	printf("guard: sparse has written %ld places in %ld MiB, and had %ld MiB at most\n", mb / 2, mb, atol(text) >> 20);
	fflush(stdout);
}

static void monitor(long hz)
{
	static char text[8192];

	for (;; nap(1.0 / (double)hz)) {
		int fd = open("/proc/meminfo", O_RDONLY | O_CLOEXEC);

		if (fd < 0 || read(fd, text, sizeof(text)) <= 0)
			printf("guard: monitor: no /proc/meminfo\n");
		close(fd);
	}
}

// A thread of the kernel that waits for work must not count as load, nor as hung after two minutes
void stuck_threads(void)
{
	for (int pid = 2; pid < 400; pid++) {
		char path[32], text[128];
		int look = 0;

		for (; look < 200; look++) {	// 4 s: page_reporting.hold_ms= of a test sleeps for 2.5
			int fd, n;

			snprintf(path, sizeof(path), "/proc/%d/stat", pid);
			fd = open(path, O_RDONLY | O_CLOEXEC);
			n = fd < 0 ? 0 : (int)read(fd, text, sizeof(text) - 1);
			close(fd);
			text[n > 0 ? n : 0] = 0;
			if (n <= 0 || !strstr(text, ") D "))
				break;
			nap(0.02);
		}
		if (look == 200)
			printf("guard: stuck: %s\n", text);
	}
}

int is_fill(const char *how)
{
	return !strcmp(how, "shm") || !strcmp(how, "map") || !strcmp(how, "small") || !strcmp(how, "keep") || !strcmp(how, "monitor") || !strcmp(how, "herd") || !strcmp(how, "twice") || !strcmp(how, "sparse") || !strcmp(how, "pipes") || !strcmp(how, "socks");
}

void fill(const char *how, const char *name, long mb, double rate)
{
	if (!strcmp(how, "small"))
		small_files(name, mb, rate);
	else if (!strcmp(how, "keep"))
		touch(some(mb), mb, rate, 1);
	else if (!strcmp(how, "monitor"))
		monitor(mb);
	else if (!strcmp(how, "herd"))
		herd(mb, (long)rate);
	else if (!strcmp(how, "twice"))
		mapped_twice(name, mb);
	else if (!strcmp(how, "sparse"))
		sparse(name, mb, (long)rate);
	else if (!strcmp(how, "pipes") || !strcmp(how, "socks"))
		kernel_memory(name, *how == 's', mb, rate);
	else
		shared_memory(name, *how == 'm', mb, rate);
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
