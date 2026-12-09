// SPDX-License-Identifier: 0BSD
// Two memory checks of the UML boot check (init.c reads them from /checks):
//
//   "maplimit PAGES S": a child process writes to PAGES anonymous pages
//   with a free page between each two, then reads and writes each page
//   again. Each page is then a host mapping of its own in the stub
//   process, and huge pages are off for the range (MADV_NOHUGEPAGE).
//   check.sh sets PAGES above the vm.max_map_count of the host: the host
//   refuses a mapping, and the kernel must evict the host mappings of the
//   process and map the pages again (patch linux-7.3.7/0027, T-064). The
//   check fails when the child does not end in S seconds (a fault loop),
//   ends on a signal (SIGSEGV) or reads a wrong value.
//
//   "ext4rw DEV N": mount the ext4 file system on DEV (check.sh makes it
//   with mkfs.ext4 and metadata_csum), write N files, remove each second
//   file, and unmount. The mount reads the checksums of e2fsprogs; then
//   check.sh runs e2fsck on the image, which reads the checksums of the
//   kernel. The crc32c of the kernel (SIMD with patch 0032) and the
//   generic crc32c of e2fsprogs must agree.
//
//   "freerep MIB DIR S": free page reporting (patch linux-7.3.7/0040,
//   T-069). The guest touches MIB MiB of anonymous memory, then frees
//   it. check.sh reads the allocated size of the memory file of the UML
//   process on the host after each step; the hostfs directory DIR holds
//   the marks of the hand-off ("touched", "go", "freed", "done"). S
//   bounds each wait of the host in seconds (the guest waits 15 s more).
//   The host decides pass or fail.
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static long long mono_ms(void)
{
	struct timespec t;

	syscall(SYS_clock_gettime, CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000LL + t.tv_nsec / 1000000;
}

// The child: two passes over the scattered pages; done[0] counts the
// page writes for the report of a parent that times out.
static int maplimit_child(long pages, volatile long *done)
{
	long pg = sysconf(_SC_PAGESIZE), i, pass;
	size_t len = 2 * pages * pg;
	char *p = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);

	if (p == MAP_FAILED)
		return 2;
	// EINVAL without THP in the kernel: then no huge pages anyway.
	madvise(p, len, MADV_NOHUGEPAGE);
	for (pass = 0; pass < 2; pass++)
		for (i = 0; i < pages; i++) {
			volatile long *w = (volatile long *)(p + 2 * i * pg);

			if (pass && *w != i)
				return 3;
			*w = i;
			done[0]++;
		}
	return 0;
}

// 0 when the child writes each page twice within secs seconds.
int maplimit_check(long pages, int secs)
{
	volatile long *done = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	long long t0 = mono_ms();
	int st = 0;
	pid_t c, r;

	if (done == MAP_FAILED || pages <= 0 || secs <= 0) {
		printf("podos-boot: maplimit: cannot start: %s\n", strerror(errno));
		return 1;
	}
	fflush(stdout);
	c = fork();
	if (c == 0)
		_exit(maplimit_child(pages, done));
	if (c < 0) {
		printf("podos-boot: maplimit: fork: %s\n", strerror(errno));
		return 1;
	}
	while ((r = waitpid(c, &st, WNOHANG)) == 0) {
		if (mono_ms() - t0 > secs * 1000LL) {
			kill(c, SIGKILL);
			waitpid(c, &st, 0);
			printf("podos-boot: maplimit: fail: %ld of %ld page writes in %d s (a fault loop?)\n",
			       done[0], 2 * pages, secs);
			return 1;
		}
		usleep(50000);
	}
	if (r != c || !WIFEXITED(st) || WEXITSTATUS(st) != 0) {
		printf("podos-boot: maplimit: fail: the child ended with %s %d after %ld of %ld page writes\n",
		       WIFSIGNALED(st) ? "signal" : "status", WIFSIGNALED(st) ? WTERMSIG(st) : WEXITSTATUS(st),
		       done[0], 2 * pages);
		return 1;
	}
	printf("podos-boot: maplimit: %ld scattered pages, 2 passes in %lld ms\n", pages, mono_ms() - t0);
	return 0;
}

// 0 when the ext4 file system on dev mounts, takes n files and unmounts.
int ext4_check(const char *dev, int n)
{
	char path[64], data[512];
	int i, fd, bad = 0;

	mkdir("/dev", 0755);
	mount("devtmpfs", "/dev", "devtmpfs", 0, NULL);	// EBUSY when mounted
	mkdir("/mnt", 0755);
	if (mount(dev, "/mnt", "ext4", 0, NULL) != 0) {
		printf("podos-boot: ext4rw: mount %s: %s\n", dev, strerror(errno));
		return 1;
	}
	mkdir("/mnt/d", 0755);
	for (i = 0; i < n && !bad; i++) {
		snprintf(path, sizeof(path), "/mnt/d/f%d", i);
		memset(data, 'a' + i % 26, sizeof(data));
		fd = open(path, O_CREAT | O_WRONLY | O_TRUNC, 0644);
		bad = fd < 0 || write(fd, data, sizeof(data)) != (ssize_t)sizeof(data);
		if (fd >= 0)
			close(fd);
	}
	for (i = 1; i < n && !bad; i += 2) {
		snprintf(path, sizeof(path), "/mnt/d/f%d", i);
		bad = unlink(path) != 0;
	}
	if (bad)
		printf("podos-boot: ext4rw: %s: %s\n", path, strerror(errno));
	sync();
	if (umount("/mnt") != 0) {
		printf("podos-boot: ext4rw: umount: %s\n", strerror(errno));
		return 1;
	}
	if (!bad)
		printf("podos-boot: ext4rw: %d files written, %d removed, unmounted\n", n, n / 2);
	return bad;
}

// Wait at most secs seconds for the file path; 0 when it is there.
static int wait_mark(const char *path, int secs)
{
	long long t0 = mono_ms();

	while (access(path, F_OK) != 0) {
		if (mono_ms() - t0 > secs * 1000LL)
			return 1;
		usleep(50000);
	}
	return 0;
}

static void put_mark(const char *path)
{
	int fd = open(path, O_CREAT | O_WRONLY | O_CLOEXEC, 0644);

	if (fd >= 0)
		close(fd);
}

// Touch len bytes at a new mapping, one write per page; the time in ms,
// or -1. The data is not zero, so that no page stays the zero page.
static long long touch_ms(size_t len, char **out)
{
	long long t0 = mono_ms();
	char *p = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	size_t i;

	if (p == MAP_FAILED)
		return -1;
	for (i = 0; i < len; i += 4096)
		p[i] = (char)(i >> 12 | 1);
	*out = p;
	return mono_ms() - t0;
}

// 1 only when a step fails in the guest; the host compares the sizes.
// The touch after the free shows the cost of the host faults again.
int freerep_check(long mib, const char *dir, int secs)
{
	size_t len = (size_t)mib << 20;
	long long t0, ms1, ms2;
	char *p;
	int bad = 0;

	mkdir("/fr", 0755);
	if (mib <= 0 || secs <= 0 || mount("none", "/fr", "hostfs", 0, dir) != 0) {
		printf("podos-boot: freerep: cannot mount hostfs %s: %s\n", dir, strerror(errno));
		return 1;
	}
	if ((ms1 = touch_ms(len, &p)) < 0) {
		printf("podos-boot: freerep: mmap %ld MiB: %s\n", mib, strerror(errno));
		umount("/fr");
		return 1;
	}
	printf("podos-boot: freerep: %ld MiB touched in %lld ms\n", mib, ms1);
	fflush(stdout);
	put_mark("/fr/touched");
	if (wait_mark("/fr/go", secs)) {
		printf("podos-boot: freerep: fail: no mark \"go\" from the host in %d s\n", secs);
		bad = 1;
	}
	munmap(p, len);
	t0 = mono_ms();
	put_mark("/fr/freed");
	// The host waits up to secs seconds for the drop, then writes "done".
	if (!bad && wait_mark("/fr/done", secs + 15)) {
		printf("podos-boot: freerep: fail: no mark \"done\" from the host in %d s\n", secs + 15);
		bad = 1;
	}
	umount("/fr");
	if (bad)
		return 1;
	t0 = mono_ms() - t0;
	ms2 = touch_ms(len, &p);
	if (ms2 >= 0)
		munmap(p, len);
	printf("podos-boot: freerep: %ld MiB freed; the host saw the result after %lld ms; touched again in %lld ms\n",
	       mib, t0, ms2);
	return 0;
}
