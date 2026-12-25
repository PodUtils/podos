// SPDX-License-Identifier: 0BSD
// Checks of a UML guest for faults that reviews of the patches linux-7.4/0061
// to 0077 found (init.c reads each line from /checks):
//
//   anon MIB       a program touches MIB of memory and must live
//   batch S        S seconds of mprotect() over 2048 scattered pages: the stub
//                  makes one full batch of host mappings after the other. The
//                  host ends the stub meanwhile ("reap 30 batch 600")
//   flush S        12 threads that only change the rights of a page each: nearly
//                  always one of them waits for the others in a TLB flush
//   stackfork S N  one thread writes to its stack all the time, and N threads
//                  fork: each fork takes the right to write from each page
//   forkstorm S    forks for S seconds while the host ends new stubs: a child may
//                  die, a fork may fail, init goes on, and a fork works at the end
//   hostdevpin     memory that a device keeps (the form of an NVIDIA call, on
//                  /dev/zero of the host): a range that cannot be pinned makes the
//                  call fail, and memory that is only readable can be pinned
//   hostdevwait N  an ioctl() of the host that waits (waitdev.py): it takes no CPU, a
//                  signal ends it, with N = 2 another thread maps memory beside it
//   hostdevsig S   S seconds of short calls of the host beside a timer: none gives EINTR
//   hostdevfd      an ioctl() that makes a FD (TIOCGPTPEER of /dev/ptmx) fails
//   toggle MIB THP  a measurement: mprotect() of touched memory to read-only and
//                  back, then one write. THP 0 or 1: with huge pages
//   netdevs        no network device but lo and vec*
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/klog.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define PG 4096UL
#define SAY(...) (printf("podos-boot: " __VA_ARGS__), printf("\n"), fflush(stdout))

int umlreview_check(const char *line);

static int anon(long mib)
{
	int st;
	pid_t p;

	fflush(stdout);
	p = fork();
	if (p == 0) {
		char *m = mmap(NULL, mib << 20, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

		for (long i = 0; m != MAP_FAILED && i < mib << 20; i += PG)
			m[i] = 1;
		_exit(m == MAP_FAILED);
	}
	if (p < 0 || waitpid(p, &st, 0) != p)
		return 1;
	SAY("anon: a program that needs %ld MiB: %s", mib, WIFSIGNALED(st) ? "ended by a signal" : st ? "no memory" : "ok");
	return st != 0;
}

static int batch(int secs)
{
	time_t end = time(NULL) + secs;
	size_t n = 4096 * PG;
	char *m = mmap(NULL, n, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	long r = 0;

	if (m == MAP_FAILED || madvise(m, n, MADV_NOHUGEPAGE))
		return 1;
	for (size_t i = 0; i < n; i += 2 * PG)
		m[i] = 1;
	for (; time(NULL) < end; r++) {
		if (mprotect(m, n, PROT_READ) || m[0] != 1 || mprotect(m, n, PROT_READ | PROT_WRITE))
			return 1;
		m[0] = 1;
	}
	SAY("batch: %ld rounds", r);
	return 0;
}

static void *flusher(void *arg)
{
	time_t end = time(NULL) + (long)arg;
	volatile char *m = mmap(NULL, PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

	while (m != MAP_FAILED && time(NULL) < end) {
		*m = 1;
		mprotect((void *)m, PG, PROT_READ);
		mprotect((void *)m, PG, PROT_READ | PROT_WRITE);
	}
	return NULL;
}

static int flush(long secs)
{
	pthread_t t[12];

	for (int i = 0; i < 12; i++)
		if (pthread_create(&t[i], NULL, flusher, (void *)secs))
			return 1;
	for (int i = 0; i < 12; i++)
		pthread_join(t[i], NULL);
	return 0;
}

static volatile int stop_forks;
static volatile long nr_forks, bad_children;

static __attribute__((noinline)) long deep(int n, long x)
{
	volatile long room[128];	// 1 KiB: 16 calls write to 4 pages

	for (int i = 0; i < 128; i += 32)
		room[i] = x + n + i;
	if (n > 0 && deep(n - 1, x) != x + n - 1)
		return -1;
	for (int i = 0; i < 128; i += 32)
		if (room[i] != x + n + i)
			return -1;
	return x + n;
}

static void *forker(void *arg)
{
	long x = (long)arg << 32;
	int st;

	while (!stop_forks) {
		pid_t p = fork();

		if (p == 0)
			_exit(deep(4, x) != x + 4);
		if (p < 0 || waitpid(p, &st, 0) != p || st)
			__atomic_add_fetch(&bad_children, 1, __ATOMIC_SEQ_CST);
		__atomic_add_fetch(&nr_forks, 1, __ATOMIC_SEQ_CST);
		x++;
		if (deep(4, x) != x + 4)
			__atomic_add_fetch(&bad_children, 1, __ATOMIC_SEQ_CST);
	}
	return NULL;
}

static int stackfork(long secs, int n)
{
	time_t end = time(NULL) + secs;
	pthread_t t[32];
	long rounds = 0, wrong = 0;

	stop_forks = 0;
	n = n < 32 ? n : 32;
	for (int i = 0; i < n; i++)
		if (pthread_create(&t[i], NULL, forker, (void *)(long)(i + 1)))
			return 1;
	while (time(NULL) < end)
		for (int i = 0; i < 1000; i++, rounds++)
			wrong += deep(16, rounds) != rounds + 16;
	stop_forks = 1;
	for (int i = 0; i < n; i++)
		pthread_join(t[i], NULL);
	SAY("stackfork: %ld rounds on the stack beside %ld forks of %d threads: %ld wrong, %ld bad children", rounds, nr_forks, n, wrong, bad_children);
	return wrong || bad_children;
}

// 24 children live at the same time: more than the pool has stubs, so new ones start.
#define KIDS 24

static int forkstorm(int secs)
{
	time_t end = time(NULL) + secs;
	long ok = 0, dead = 0, refused = 0;
	int st, hold[2];
	char c;
	pid_t p;

	SAY("forkstorm: started");
	while (time(NULL) < end) {
		if (pipe(hold))
			return 1;
		for (int i = 0; i < KIDS; i++) {
			p = fork();
			if (p == 0) {
				close(hold[1]);
				_exit(read(hold[0], &c, 1) != 0);
			}
			refused += p < 0;
		}
		close(hold[1]);
		close(hold[0]);
		while ((p = waitpid(-1, &st, 0)) > 0)
			st ? dead++ : ok++;
	}
	usleep(500000);
	p = fork();
	if (p == 0)
		_exit(0);
	SAY("forkstorm: %ld children ended well, %ld by a signal, %ld forks refused", ok, dead, refused);
	return p < 0 || waitpid(p, &st, 0) != p || st || !ok;
}

static int toggle(long mib, int thp)
{
	size_t n = mib << 20;
	char *m = mmap(NULL, n + (2 << 20), PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	struct timespec a, b;
	long r, worst = 0, all = 0;

	if (m == MAP_FAILED)
		return 1;
	m = (char *)(((uintptr_t)m + (2 << 20) - 1) & ~((uintptr_t)(2 << 20) - 1));
	madvise(m, n, thp ? MADV_HUGEPAGE : MADV_NOHUGEPAGE);
	memset(m, 1, n);
	for (r = 0; r < 20; r++) {
		clock_gettime(CLOCK_MONOTONIC, &a);
		if (mprotect(m, n, PROT_READ) || m[n / 2] != 1 || mprotect(m, n, PROT_READ | PROT_WRITE))
			return 1;
		m[n / 2 + PG * r] = 1;
		clock_gettime(CLOCK_MONOTONIC, &b);
		long us = (b.tv_sec - a.tv_sec) * 1000000 + (b.tv_nsec - a.tv_nsec) / 1000;
		all += us;
		worst = us > worst ? us : worst;
	}
	SAY("toggle: %ld MiB, huge pages %d: mean %ld us, worst %ld us", mib, thp, all / r, worst);
	munmap(m, n);
	return 0;
}

static void mount_dev(void)
{
	struct stat st;

	if (stat("/dev/zero", &st))
		mount("dev", "/dev", "devtmpfs", 0, NULL);
}

// NV_ESC_RM_ALLOC_MEMORY with an "OS descriptor": the device keeps the memory. The
// errno of the call: ENOTTY is that of /dev/zero of the host, which got the call.
static int descriptor(int fd, void *mem, size_t len, int wrapped)
{
	static uint32_t w[12];
	uint64_t *q = (uint64_t *)w;
	struct { uint32_t cmd, size; uint64_t ptr; } x = {0x27, sizeof(w), (uintptr_t)w};

	memset(w, 0, sizeof(w));
	w[0] = 1, w[1] = 2, w[2] = 3, w[3] = 0x71;
	q[3] = (uintptr_t)mem;
	q[4] = len - 1;
	errno = 0;
	if ((wrapped ? ioctl(fd, _IOWR('F', 211, char[16]), &x) : ioctl(fd, _IOWR('F', 0x27, char[48]), w)) == 0)
		return 0;
	return errno;
}

static int hostdevpin(void)
{
	static char log[1 << 18];
	int z = (mount_dev(), open("/dev/podos-zero", O_RDWR | O_CLOEXEC)), f = open("/init", O_RDONLY | O_CLOEXEC), e[4], n;
	char *dev = mmap(NULL, 4 * PG, PROT_READ | PROT_WRITE, MAP_SHARED, z, 0);
	char *ro = mmap(NULL, 4 * PG, PROT_READ, MAP_PRIVATE, f, 0);
	char *rw = mmap(NULL, 4 * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

	if (dev == MAP_FAILED || ro == MAP_FAILED || rw == MAP_FAILED) {
		SAY("hostdevpin: no mapping: %s", strerror(errno));
		return 1;
	}
	e[0] = descriptor(z, rw, 4 * PG, 0);
	e[1] = descriptor(z, ro, 4 * PG, 0);
	n = klogctl(3, log, sizeof(log) - 1);	// SYSLOG_ACTION_READ_ALL
	log[n > 0 ? n : 0] = 0;
	// The mapping of a device has no pages that could stay where they are.
	e[2] = descriptor(z, dev, 4 * PG, 0);
	e[3] = descriptor(z, dev, 4 * PG, 1);
	SAY("hostdevpin: writable memory: %s; readable memory: %s%s; no pin possible: %s; the same in another call: %s",
	    strerror(e[0]), strerror(e[1]), strstr(log, "could not be pinned") ? " and not pinned" : "", strerror(e[2]), strerror(e[3]));
	return e[0] != ENOTTY || e[1] != ENOTTY || strstr(log, "could not be pinned") || e[2] == ENOTTY || !e[2] || e[3] == ENOTTY || !e[3];
}

static int fd_child(void)
{
	int p = (mount_dev(), open("/dev/podos-ptmx", O_RDWR | O_CLOEXEC | O_NOCTTY)), zero = 0, r;

	if (p < 0 || ioctl(p, _IOW('T', 0x31, int), &zero)) {	// TIOCSPTLCK
		SAY("hostdevfd: /dev/podos-ptmx: %s", strerror(errno));
		return 1;
	}
	for (int i = 0; i < 3; i++) {
		r = ioctl(p, _IO('T', 0x41), O_RDWR | O_NOCTTY);	// TIOCGPTPEER
		if (r >= 0 || errno != EOPNOTSUPP) {
			SAY("hostdevfd: a call that makes a FD gives %d (%s)", r, r < 0 ? strerror(errno) : "a number of another file");
			return 1;
		}
	}
	return 0;
}

// Children, one after the other: a later one gets the host process of an earlier one.
static int hostdevfd(void)
{
	int st, bad = 0;

	for (int i = 0; i < 6; i++) {
		pid_t p = fork();

		if (p == 0)
			_exit(fd_child());
		bad |= p < 0 || waitpid(p, &st, 0) != p || st;
	}
	if (!bad)
		SAY("hostdevfd: a call that makes a FD fails, in each of 6 programs");
	return bad;
}

static void on_usr1(int sig) { (void)sig; }

static long since(const struct timespec *t)
{
	struct timespec n;

	clock_gettime(CLOCK_MONOTONIC, &n);
	return (n.tv_sec - t->tv_sec) * 1000 + (n.tv_nsec - t->tv_nsec) / 1000000;
}

static _Atomic int call_ended;

// The longest time of a mapping, or -1 when the call had ended before: then nothing
// was beside it. The call is on its way again after each pause.
static void *map_beside(void *arg)
{
	long max = 0, ms;
	struct timespec t;

	usleep(200000);
	for (int i = 0; i < 20; i++) {
		char *p;

		usleep(12000);
		clock_gettime(CLOCK_MONOTONIC, &t);
		p = mmap(NULL, 1 << 20, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
		if (p == MAP_FAILED)
			break;
		p[0] = p[(1 << 20) - 1] = 1;
		munmap(p, 1 << 20);
		ms = since(&t);
		max = ms > max ? ms : max;
	}
	*(long *)arg = call_ended ? -1 : max;
	return NULL;
}

// The exit code: 0 the call ended well, 1 no device, 2 EINTR, 3 another error.
static int wait_child(int map)
{
	struct sigaction sa = { .sa_handler = on_usr1 };
	long ms = -1;
	pthread_t th;
	int fd = (mount_dev(), open("/dev/podos-waits", O_RDWR | O_NOCTTY)), r;

	sigaction(SIGUSR1, &sa, NULL);
	if (fd < 0 || (map && pthread_create(&th, NULL, map_beside, &ms)))
		return 1;
	r = ioctl(fd, _IO('T', 0x0A), 2);	// TCXONC, TCIOFF
	r = !r ? 0 : errno == EINTR ? 2 : 3;
	call_ended = 1;
	if (map) {
		pthread_join(th, NULL);
		SAY("hostdevwait: 20 mappings beside the call, the longest %ld ms", ms);
		if (ms < 0 || ms > 500)
			return 4;
	}
	return r;
}

// SIG: what ends the child after 1 s. MAX: the milliseconds that this may take.
static int wait_one(int sig, int map, int want, long max)
{
	struct timespec t;
	long beside, ms;
	int st = -1;
	pid_t p = fork();

	if (p == 0)
		_exit(wait_child(map));
	clock_gettime(CLOCK_MONOTONIC, &t);
	sleep(1);
	beside = since(&t) - 1000;
	if (waitpid(p, &st, WNOHANG)) {
		SAY("hostdevwait: the call did not wait (status %x)", st);
		return 1;
	}
	clock_gettime(CLOCK_MONOTONIC, &t);
	if (sig)
		kill(p, sig);
	else
		SAY("hostdevwait: let it end");
	waitpid(p, &st, 0);
	ms = since(&t);
	SAY("hostdevwait: a sleep beside it was %ld ms late; signal %d: status %x after %ld ms", beside, sig, st, ms);
	return st != want || ms > max || beside > 500;
}

static int hostdevwait(int threads)
{
	int bad = wait_one(SIGKILL, 0, SIGKILL, 1000) | wait_one(SIGUSR1, 0, 2 << 8, 1000);

	return bad | wait_one(0, threads > 1, 0, 5000);
}

// A signal that comes while the kernel prepares the call: the host has made nothing yet,
// so the program must not see EINTR from a call that never waits.
static int hostdevsig(int secs)
{
	struct sigaction sa = { .sa_handler = on_usr1 };	// no SA_RESTART
	struct itimerval on = { { 0, 1000 }, { 0, 1000 } }, off = { 0 };
	int fd = (mount_dev(), open("/dev/podos-random", O_RDWR)), bits;
	long calls = 0, eintr = 0, other = 0;
	struct timespec t;

	if (fd < 0)
		return 1;
	sigaction(SIGALRM, &sa, NULL);
	clock_gettime(CLOCK_MONOTONIC, &t);
	setitimer(ITIMER_REAL, &on, NULL);
	for (; since(&t) < secs * 1000L; calls++)
		if (ioctl(fd, _IOR('R', 0x00, int), &bits)) {	// RNDGETENTCNT
			eintr += errno == EINTR;
			other += errno != EINTR;
		}
	setitimer(ITIMER_REAL, &off, NULL);
	close(fd);
	SAY("hostdevsig: %ld short calls beside a timer of 1 ms: %ld times EINTR, %ld other errors", calls, eintr, other);
	return !calls || eintr || other;
}

static int netdevs(void)
{
	DIR *d = opendir("/sys/class/net");
	struct dirent *e;
	int bad = !d;

	while (d && (e = readdir(d)))
		if (e->d_name[0] != '.' && strcmp(e->d_name, "lo") && strncmp(e->d_name, "vec", 3) &&
		    strcmp(e->d_name, "bonding_masters")) {
			SAY("netdevs: a device that nobody asked for: %s", e->d_name);
			bad = 1;
		}
	if (d)
		closedir(d);
	return bad;
}

// 0 pass, 1 fail, -1 not a check of this file.
int umlreview_check(const char *line)
{
	long a;
	int b;

	if (sscanf(line, "anon %ld", &a) == 1)
		return anon(a);
	if (sscanf(line, "stackfork %ld %d", &a, &b) == 2)
		return stackfork(a, b);
	if (sscanf(line, "flush %ld", &a) == 1)
		return flush(a);
	if (sscanf(line, "batch %ld", &a) == 1)
		return batch(a);
	if (sscanf(line, "toggle %ld %d", &a, &b) == 2)
		return toggle(a, b);
	if (sscanf(line, "forkstorm %ld", &a) == 1)
		return forkstorm(a);
	if (strncmp(line, "hostdevpin", 10) == 0)
		return hostdevpin();
	if (sscanf(line, "hostdevwait %d", &b) == 1)
		return hostdevwait(b);
	if (sscanf(line, "hostdevsig %d", &b) == 1)
		return hostdevsig(b);
	if (strncmp(line, "hostdevfd", 9) == 0)
		return hostdevfd();
	if (strncmp(line, "netdevs", 7) == 0)
		return netdevs();
	return -1;
}
