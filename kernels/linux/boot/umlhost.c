// SPDX-License-Identifier: 0BSD
// What a UML guest has of its host (init.c reads each line from /checks):
//
//   hostdev N        the kernel has hostdev=/dev/zero:podos-zero,
//                    /dev/urandom:podos-random (umlmodes.sh): mmap(), user
//                    copies, ioctl() with a pointer, N threads at once, fork
//                    and exec
//   nohostdev        a kernel without hostdev= has no such device
//   hostfree MIB DEV DIR S  read MIB MiB of the block device DEV into the page
//                    cache, make DIR/cached (DIR is a share of hostfs), and wait up to S
//                    seconds for DIR/end
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define PG 4096UL
#define ZERO "/dev/podos-zero"
#define RANDOM "/dev/podos-random"
#define GET_ENTROPY _IOR('R', 0x00, int)	// RNDGETENTCNT: the host writes an int

int umlhost_check(const char *line);
int benchthreads_check(const char *line);	// benchthreads.c
int umltrace_check(const char *line);	// umltrace.c
int umlreview_check(const char *line);	// umlreview.c

#define FAIL(...) do { \
	printf("podos-boot: hostdev: "); \
	printf(__VA_ARGS__); \
	printf("\n"); \
	return 1; \
} while (0)

// The int is in a page that nobody has touched: the kernel has to fault it in
// before the host writes to it.
static int entropy(int fd)
{
	int *p = mmap(NULL, 2 * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	int ret, got;

	if (p == MAP_FAILED)
		return -1;
	ret = ioctl(fd, GET_ENTROPY, p + PG / 4);
	got = p[PG / 4];
	munmap(p, 2 * PG);
	return ret == 0 && got > 0 ? got : -1;
}

static atomic_int wrong;

// Device mappings and calls of several threads, with other mappings beside them.
static void *user(void *arg)
{
	long id = (long)arg;
	int z = open(ZERO, O_RDWR | O_CLOEXEC), r = open(RANDOM, O_RDONLY | O_CLOEXEC);

	for (long i = 0; i < 200 && z >= 0 && r >= 0; i++) {
		size_t n = (1 + i % 16) * PG;
		long *d = mmap(NULL, n, PROT_READ | PROT_WRITE, MAP_SHARED, z, 0);
		long *m = mmap(NULL, n, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

		if (d == MAP_FAILED || m == MAP_FAILED) {
			wrong++;
			break;
		}
		for (size_t k = 0; k < n / 8; k += 128) {
			wrong += d[k] != 0 || m[k] != 0;
			d[k] = id << 32 | i;
			m[k] = ~d[k];
		}
		wrong += entropy(r) < 0;
		for (size_t k = 0; k < n / 8; k += 128)
			wrong += d[k] != (id << 32 | i) || m[k] != ~d[k];
		munmap(m, n);
		munmap(d, n);
	}
	wrong += z < 0 || r < 0;
	close(z);
	close(r);
	return NULL;
}

// An initramfs has no devtmpfs on /dev.
static void mount_dev(void)
{
	struct stat st;

	if (stat("/dev/zero", &st))
		mount("dev", "/dev", "devtmpfs", 0, NULL);
}

static int hostdev(int threads)
{
	static char buf[3 * PG], back[3 * PG];
	int z = (mount_dev(), open(ZERO, O_RDWR | O_CLOEXEC)), r = open(RANDOM, O_RDONLY | O_CLOEXEC);
	struct pollfd pf = { .events = POLLIN };
	struct timespec t0, t1;
	pthread_t t[32];
	struct stat st;
	int p[2], s;
	char *d;
	pid_t c;

	if (z < 0 || r < 0)
		FAIL("no " ZERO " or " RANDOM ": %s", strerror(errno));
	if (stat("/dev/zero", &st) || st.st_rdev != 0x105)
		FAIL("/dev/zero of the guest is no longer its own");
	d = mmap(NULL, 4 * PG, PROT_READ | PROT_WRITE, MAP_SHARED, z, 0);
	if (d == MAP_FAILED)
		FAIL("mmap: %s", strerror(errno));
	memset(d, 0x5a, 4 * PG);
	// User copies from and to the mapping, not at the start of a page.
	if (pipe(p) || write(p[1], d + 100, 2 * PG) != 2 * (long)PG || read(p[0], buf, 2 * PG) != 2 * (long)PG)
		FAIL("write() from the mapping: %s", strerror(errno));
	for (size_t i = 0; i < 2 * PG; i++)
		if (buf[i] != 0x5a)
			FAIL("write() from the mapping gave %x at %zu", buf[i], i);
	for (size_t i = 0; i < sizeof(buf); i++)
		buf[i] = i * 7;
	if (write(p[1], buf, 2 * PG) != 2 * (long)PG || read(p[0], d + 50, 2 * PG) != 2 * (long)PG)
		FAIL("read() into the mapping: %s", strerror(errno));
	memcpy(back, d + 50, 2 * PG);
	if (memcmp(back, buf, 2 * PG) || d[49] != 0x5a || d[50 + 2 * PG] != 0x5a)
		FAIL("read() into the mapping gave other bytes");
	if (entropy(r) < 0)
		FAIL("ioctl(): %s", strerror(errno));
	if (ioctl(r, _IO('F', 0xee), 0) == 0 || (errno != ENOTTY && errno != EINVAL))
		FAIL("an unknown ioctl() gives %s", strerror(errno));
	pf.fd = r;
	if (poll(&pf, 1, 1000) != 1)
		FAIL("poll() of a device that is ready");
	// A part of the mapping goes; the rest keeps its bytes.
	munmap(d + PG, PG);
	if (d[2 * PG + 10] != buf[2 * PG - 40] || d[2 * PG + 60] != 0x5a || d[3 * PG] != 0x5a)
		FAIL("munmap() of a part took more");
	fflush(stdout);
	c = fork();
	if (c == 0) {
		// The child has the FDs, in a host process of its own.
		char *e = mmap(NULL, PG, PROT_READ | PROT_WRITE, MAP_SHARED, z, 0);

		if (e == MAP_FAILED || e[0] || entropy(r) < 0)
			_exit(1);
		e[0] = 1;
		close(r);
		_exit(ioctl(r, GET_ENTROPY, e) == 0);
	}
	if (c < 0 || waitpid(c, &s, 0) != c || s)
		FAIL("a forked child: status %#x", s);
	clock_gettime(CLOCK_MONOTONIC, &t0);
	if (threads > 32)
		threads = 32;
	for (long i = 0; i < threads; i++)
		if (pthread_create(&t[i], NULL, user, (void *)(i + 1)))
			FAIL("pthread_create: %s", strerror(errno));
	for (int i = 0; i < threads; i++)
		pthread_join(t[i], NULL);
	if (wrong)
		FAIL("%d wrong values in %d threads", wrong, threads);
	clock_gettime(CLOCK_MONOTONIC, &t1);
	printf("podos-boot: hostdev: mmap, copies, ioctl, poll, fork and %d threads (%ld ms): ok\n", threads,
	       (t1.tv_sec - t0.tv_sec) * 1000 + (t1.tv_nsec - t0.tv_nsec) / 1000000);
	return 0;
}

static int hostfree(int mib, const char *dev, const char *dir, int secs)
{
	static char buf[1 << 20];
	int fd = (mount_dev(), open(dev, O_RDONLY | O_CLOEXEC)), i;

	mkdir("/hf", 0755);
	if (fd < 0 || mount("none", "/hf", "hostfs", 0, dir)) {
		printf("podos-boot: hostfree: %s or hostfs %s: %s\n", dev, dir, strerror(errno));
		return 1;
	}
	for (i = 0; i < mib; i++)
		if (read(fd, buf, sizeof(buf)) != sizeof(buf))
			break;
	printf("podos-boot: hostfree: %d MiB of %s in the page cache\n", i, dev);
	fflush(stdout);
	close(open("/hf/cached", O_CREAT | O_WRONLY | O_CLOEXEC, 0644));
	for (i = 0; i < secs * 10 && access("/hf/end", F_OK); i++)
		usleep(100000);
	umount("/hf");
	close(fd);
	return i >= secs * 10;
}

// 0 pass, 1 fail, -1 not a check of this file.
int umlhost_check(const char *line)
{
	char dev[64], dir[256];
	int a, b;

	if (sscanf(line, "hostdev %d", &a) == 1)
		return hostdev(a);
	if (strncmp(line, "nohostdev", 9) == 0) {
		// Also /dev/mem of the host, which hostdev= refuses (umlmodes.sh).
		mount_dev();
		return access("/dev/zero", F_OK) || access(ZERO, F_OK) == 0 || access("/dev/podos-mem", F_OK) == 0 ||
		       access("/dev/podos-block", F_OK) == 0;
	}
	if (sscanf(line, "hostfree %d %63s %255s %d", &a, dev, dir, &b) == 4)
		return hostfree(a, dev, dir, b);
	a = umltrace_check(line);
	if (a < 0)
		a = umlreview_check(line);
	return a >= 0 ? a : benchthreads_check(line);
}
