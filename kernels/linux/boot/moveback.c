// SPDX-License-Identifier: 0BSD
// "moveback" (T-167): mremap() moves 1 GiB of private memory, and the kernel
// finds no memory for a page table on the way. The call fails then, and the
// program has all of its memory at the old address, as before the call.
//
// In uml-inproc the host has the private memory, and the kernel moves it first.
// It must come back. Of each 2 MiB, one page is a page of the guest here
// (FUTEX_WAKE of a shared futex takes it over), so that the move needs a page
// table for it. A cgroup with little room lets that fail: the program is not to
// be ended for it (oom_score_adj -1000).
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/futex.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

int moveback_check(void);

#define CG "/sys/fs/cgroup"
#define PART (2UL << 20)
#define PARTS 512
#define PG 4096UL

static int put(const char *path, const char *text)
{
	int fd = open(path, O_WRONLY), r = fd < 0 || write(fd, text, strlen(text)) < 0;

	if (fd >= 0)
		close(fd);
	return r;
}

static int mover(void)
{
	const int rw = PROT_READ | PROT_WRITE, priv = MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE;
	char *p = mmap(NULL, PARTS * PART, rw, priv, -1, 0), *to = mmap(NULL, (PARTS + 1) * PART, PROT_NONE, priv, -1, 0), text[64], *r;
	long lost = 0, guest = 0;
	int err;

	if (p == MAP_FAILED || to == MAP_FAILED)
		return 2;
	// A new place inside a part: else the kernel moves whole page tables and needs no new one.
	if (((p - to) & (PART - 1)) == 0)
		to += 16 * PG;
	for (long i = 0; i < PARTS; i++) {
		*(volatile long *)(p + i * PART) = i + 1;
		*(volatile long *)(p + i * PART + 9 * PG) = ~i;
		syscall(SYS_futex, p + i * PART, FUTEX_WAKE, 1, NULL, NULL, 0);
	}
	snprintf(text, sizeof(text), "%d", getpid());
	if (put("/proc/self/oom_score_adj", "-1000") || put(CG "/moveback/cgroup.procs", text))
		return 3;
	// The page tables that the move needs take 2 MiB. What the program had before is not charged here.
	if (put(CG "/moveback/memory.max", "1M"))
		return 4;
	r = mremap(p, PARTS * PART, PARTS * PART, MREMAP_MAYMOVE | MREMAP_FIXED, to);
	err = errno;
	put(CG "/moveback/memory.max", "max");
	if (r != MAP_FAILED) {
		printf("podos-boot: moveback: fail: the call found memory for all page tables: this shows nothing\n");
		return 5;
	}
	for (long i = 0; i < PARTS; i++) {
		guest += *(volatile long *)(p + i * PART) != i + 1;
		lost += *(volatile long *)(p + i * PART + 9 * PG) != ~i;
	}
	printf("podos-boot: moveback: mremap() of 1 GiB failed (%s); of %d pages of each kind %ld of the guest and %ld of the host are lost\n",
	       strerror(err), PARTS, guest, lost);
	return guest || lost;
}

int moveback_check(void)
{
	int st = -1;
	pid_t p;

	mkdir(CG, 0755);
	mount("cgroup2", CG, "cgroup2", 0, NULL);
	put(CG "/cgroup.subtree_control", "+memory");
	mkdir(CG "/moveback", 0755);
	fflush(stdout);
	p = fork();
	if (p == 0) {
		st = mover();
		fflush(stdout);
		_exit(st);
	}
	waitpid(p, &st, 0);
	rmdir(CG "/moveback");
	if (st)
		printf("podos-boot: moveback: fail: status %#x\n", st);
	return st != 0;
}
