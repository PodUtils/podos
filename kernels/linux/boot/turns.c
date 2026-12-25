// SPDX-License-Identifier: 0BSD
// A check of uml-inproc on a host that makes no more threads (T-099, T-209).
//
// "turns P T S [blink]": P programs start with one thread each. Then this prints
// "podos-boot: turns: ready", and the host lowers its limit of processes within
// 3 s. After that each program starts T threads, which work for S seconds:
//
//   - one spins until its partner has counted on, and the partner does the same:
//     neither may keep the only host thread of the program for ever;
//   - one maps, writes, checks, protects and unmaps memory of the program;
//   - one reads pages of a file that all programs share, while the first process
//     takes these pages away again and again: that changes the mappings of all
//     programs from outside, with the lock of a page table held;
//   - two share a mutex with priority inheritance. Who waits for it spins in the kernel
//     while the owner is on a CPU, and the owner can be there and wait for the thread;
//   - the others lock, wait and wake each other.
//
// With T = 2 there are only the two with that mutex, for 2 guest CPUs, and the
// first process sleeps: each time that it wakes, a spin would end by itself. They
// may have 5 gaps of more than 50 ms in a second at most, both together (20 without
// the end of the spin, 2 with it).
//
// The guest goes on: each thread does a step at least each 10 s by its own clock, each page has
// what was written to it, and nobody is ended. The first process also forks and
// loads programs all the time. The host may refuse that, with an error and not
// with a standstill. The kernel must have made guest CPUs wait and give way: else
// the host refused nothing, and this shows nothing. With "blink" the limit goes and comes
// back each 20 ms, and a CPU can get its thread before another one has to give way. Afterwards each program ends, the host gives room again
// ("podos-boot: turns: over"), and a new program can start.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/falloc.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

int turns_check(const char *line);
int badbuf_check(const char *dir);	// badbuf.c

#define MAXP 64
#define MAXT 16
#define PG 4096UL
#define FILE_PAGES 64

static struct shared {
	atomic_long steps[MAXP][MAXT], longest[MAXP][MAXT];	// ms from one step to the next
	atomic_int stop, wrong, refused, gaps;
} *sh;
static int me, nthreads;
static unsigned char *filemap;
static atomic_long ball;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t cond = PTHREAD_COND_INITIALIZER;
static long turn;

static long now_ms(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000L + t.tv_nsec / 1000000;
}

// One step of thread nr is done. *t: when the last one was, 0 at the start.
static long step(int nr, long *t)
{
	long now = now_ms(), gap = *t ? now - *t : 0;

	*t = now;
	if (gap > atomic_load(&sh->longest[me][nr]))
		atomic_store(&sh->longest[me][nr], gap);
	if (gap > 50 && (nr == 4 || nr == 5))
		atomic_fetch_add(&sh->gaps, 1);
	return atomic_fetch_add(&sh->steps[me][nr], 1);
}

// Two threads that wait for each other with no call of the kernel.
static void spin(int nr)
{
	long t = 0;

	while (!atomic_load(&sh->stop)) {
		long b = atomic_load(&ball);

		if ((b & 1) == nr) {
			atomic_store(&ball, b + 1);
			step(nr, &t);
		}
	}
}

static void maps(int nr)
{
	long t = 0;

	while (!atomic_load(&sh->stop)) {
		long v = step(nr, &t), i;
		long *p = mmap(NULL, 32 * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

		if (p == MAP_FAILED)
			continue;
		for (i = 0; i < 32; i++)
			p[i * PG / 8] = v + i;
		mprotect(p, 16 * PG, PROT_READ);
		madvise(p + 24 * PG / 8, 4 * PG, MADV_DONTNEED);
		for (i = 0; i < 32; i++)
			if (p[i * PG / 8] != (i >= 24 && i < 28 ? 0 : v + i))
				atomic_fetch_add(&sh->wrong, 1);
		munmap(p, 32 * PG);
	}
}

// Each byte of the file is 0 or 0x5a, whoever has taken the page away.
static void reads(int nr)
{
	long t = 0;

	while (!atomic_load(&sh->stop)) {
		for (int i = 0; i < FILE_PAGES; i++) {
			unsigned char c = *(volatile unsigned char *)(filemap + i * PG);

			if (c != 0 && c != 0x5a)
				atomic_fetch_add(&sh->wrong, 1);
			if (i % 8 == me % 8)
				*(volatile unsigned char *)(filemap + i * PG) = 0x5a;
		}
		step(nr, &t);
	}
}

static pthread_mutex_t heir;	// PTHREAD_PRIO_INHERIT

static void burn(long us)
{
	struct timespec a, b;

	clock_gettime(CLOCK_MONOTONIC, &a);
	do
		clock_gettime(CLOCK_MONOTONIC, &b);
	while ((b.tv_sec - a.tv_sec) * 1000000L + (b.tv_nsec - a.tv_nsec) / 1000 < us);
}

static void inherits(int nr)
{
	long t = 0;

	while (!atomic_load(&sh->stop)) {
		pthread_mutex_lock(&heir);
		burn(2000);
		pthread_mutex_unlock(&heir);
		burn(500);
		step(nr, &t);
	}
}

static void pass(int nr)
{
	int n = nthreads - 6;
	long t = 0;

	pthread_mutex_lock(&lock);
	while (!atomic_load(&sh->stop)) {
		if (turn % n == nr - 6) {
			turn++;
			step(nr, &t);
			pthread_cond_broadcast(&cond);
		} else {
			pthread_cond_wait(&cond, &lock);
		}
	}
	pthread_cond_broadcast(&cond);
	pthread_mutex_unlock(&lock);
}

static void *work(void *arg)
{
	int nr = (int)(long)arg + (nthreads == 2 ? 4 : 0);

	if (nr < 2)
		spin(nr);
	else if (nr == 2)
		maps(nr);
	else if (nr == 3)
		reads(nr);
	else if (nr < 6)
		inherits(nr);
	else
		pass(nr);
	return NULL;
}

static void program(int go)
{
	pthread_mutexattr_t a;
	pthread_t t[MAXT];
	char c;

	if (read(go, &c, 1) != 0)	// the other end is closed: all start
		_exit(2);
	pthread_mutexattr_init(&a);
	pthread_mutexattr_setprotocol(&a, PTHREAD_PRIO_INHERIT);
	if (pthread_mutex_init(&heir, &a))
		_exit(4);
	for (long i = 0; i < nthreads; i++)
		if (pthread_create(&t[i], NULL, work, (void *)i))
			_exit(3);
	for (int i = 0; i < nthreads; i++)
		pthread_join(t[i], NULL);
	// A program that loads another one gives its process back first.
	execl("/proc/self/exe", "init", "-exit", NULL);
	atomic_fetch_add(&sh->refused, 1);
	_exit(0);
}

static int one_more(void)
{
	pid_t p = fork();
	int st = 0;

	if (p == 0) {
		execl("/proc/self/exe", "init", "-exit", NULL);
		_exit(errno == EAGAIN || errno == ENOMEM ? 7 : 8);
	}
	if (p < 0)
		return errno == EAGAIN || errno == ENOMEM ? 7 : 8;
	waitpid(p, &st, 0);
	return WIFEXITED(st) ? WEXITSTATUS(st) : 9;
}

// How often the kernel took the ways that this check is for: a line of /proc/inproc.
static int paths(int blink)
{
	unsigned long waits = 0, ways = 0, inside = 0;
	char line[256];
	FILE *f = fopen("/proc/inproc", "r");

	while (f && fgets(line, sizeof(line), f))
		sscanf(line, "no thread for a guest CPU: %lu waits for a turn, %lu times gave way, %lu calls", &waits, &ways, &inside);
	if (f)
		fclose(f);
	printf("podos-boot: turns: the kernel: %lu waits for a turn, %lu times gave way, %lu calls by the CPU inside\n", waits, ways, inside);
	return !waits || (!ways && !blink);
}

static int turns(int procs, int threads, int secs, int blink)
{
	long t0, now, longest = 0, least = -1;
	int fds[2], fd, st, bad = 0, ran = 0, refused = 0, late = 0, first = threads == 2 ? 4 : 0, i, k;
	pid_t pid[MAXP];

	if (procs < 1 || procs > MAXP || (threads < 8 && threads != 2) || threads > MAXT || pipe(fds))
		return 1;
	nthreads = threads;
	mkdir("/turns", 0755);
	mount("tmpfs", "/turns", "tmpfs", 0, NULL);
	fd = open("/turns/file", O_RDWR | O_CREAT, 0600);
	sh = mmap(NULL, sizeof(*sh), PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	if (fd < 0 || ftruncate(fd, FILE_PAGES * PG) || sh == MAP_FAILED)
		return 1;
	filemap = mmap(NULL, FILE_PAGES * PG, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	if (filemap == MAP_FAILED)
		return 1;
	fflush(stdout);
	for (me = 0; me < procs; me++) {
		pid[me] = fork();
		if (pid[me] < 0)
			return 1;
		if (pid[me] == 0) {
			close(fds[1]);
			program(fds[0]);
		}
	}
	printf("podos-boot: turns: ready\n");
	fflush(stdout);
	sleep(3);
	close(fds[0]);
	close(fds[1]);
	t0 = now_ms();
	if (threads == 2)
		sleep(secs);
	for (now = now_ms(); now - t0 < secs * 1000L; now = now_ms()) {
		int r = one_more();

		ran += r == 0;
		refused += r == 7;
		bad += r != 0 && r != 7;
		for (k = 0; k < 20; k++) {
			fallocate(fd, FALLOC_FL_PUNCH_HOLE | FALLOC_FL_KEEP_SIZE, (k * 7 % FILE_PAGES) * PG, PG);
			usleep(1000);
		}
	}
	atomic_store(&sh->stop, 1);
	for (i = 0; i < procs; i++) {
		st = -1;
		waitpid(pid[i], &st, 0);
		if (st != 0) {
			printf("podos-boot: turns: program %d ended with %#x\n", i, st);
			bad++;
		}
	}
	for (i = 0; i < procs; i++)
		for (k = first; k < first + threads; k++) {
			long n = atomic_load(&sh->steps[i][k]), gap = atomic_load(&sh->longest[i][k]);

			least = least < 0 || n < least ? n : least;
			longest = gap > longest ? gap : longest;
		}
	printf("podos-boot: turns: over\n");	// the host gives room again
	fflush(stdout);
	for (i = 0; i < 100 && (late = one_more()) == 7; i++)
		usleep(100000);
	printf("podos-boot: turns: %d programs of %d threads, %d s: the longest standstill of a thread %ld ms, at least %ld steps, "
	       "%d wrong pages, %d gaps of 50 ms at a mutex that inherits; %d programs started and %d were refused; %d of %d could not load another program; a program after it: %s\n",
	       procs, threads, secs, longest, least, atomic_load(&sh->wrong), atomic_load(&sh->gaps), ran, refused, atomic_load(&sh->refused), procs,
	       late ? "no" : "yes");
	return paths(blink) || bad || late || longest > 10000 || least < 1 || (threads == 2 && atomic_load(&sh->gaps) > 5 * secs) || atomic_load(&sh->wrong);
}

// 0 pass, 1 fail, -1 not a check of this file.
int turns_check(const char *line)
{
	int p, t, s;
	char dir[64];

	if (sscanf(line, "badbuf %63s", dir) == 1)
		return badbuf_check(dir);
	return sscanf(line, "turns %d %d %d", &p, &t, &s) == 3 ? turns(p, t, s, !!strstr(line, "blink")) : -1;
}
