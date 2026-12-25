// SPDX-License-Identifier: 0BSD
// The checks of the kernel features that container tools use (init.c):
// "uffd": userfaultfd() resolves a missing page of a second thread
// (T-083); "xt6": nf_tables offers the xtables matches and targets of
// Docker, kube-proxy and Tailscale for IPv4 and for IPv6 (T-097).
// features_check() runs these two, "netns" (a new network namespace has no device but
// lo, T-191), nat.c, segbase.c, a BPF program that calls a helper, and the
// system calls of systemd and CRIU.
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/bpf.h>
#include <linux/netfilter/nf_tables.h>
#include <linux/netfilter/nf_tables_compat.h>
#include <linux/netfilter/nfnetlink.h>
#include <linux/netlink.h>
#include <linux/userfaultfd.h>
#include <poll.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include "kcheck.h"

#ifndef UFFD_USER_MODE_ONLY
#define UFFD_USER_MODE_ONLY 1
#endif

struct uffd {
	int fd;
	long page;
	int want;	// the faults to resolve
	int copied;	// the faults that UFFDIO_COPY resolved
	unsigned long huge;	// from this address on, a copy fills 2 MiB
};

#define HUGE (2UL << 20)

static void *uffd_serve(void *arg)
{
	struct uffd *u = arg;
	static char src[HUGE] __attribute__((aligned(65536)));

	memset(src, 0x5a, sizeof(src));
	while (u->copied < u->want) {
		struct pollfd p = {.fd = u->fd, .events = POLLIN};
		struct uffdio_copy c;
		struct uffd_msg m;

		if (poll(&p, 1, 10000) != 1 || read(u->fd, &m, sizeof(m)) != sizeof(m) ||
		    m.event != UFFD_EVENT_PAGEFAULT)
			break;
		memset(&c, 0, sizeof(c));
		c.dst = m.arg.pagefault.address & ~(__u64)(u->page - 1);
		c.src = (unsigned long)src;
		c.len = u->page;
		if (u->huge && c.dst >= u->huge) {
			c.dst &= ~(__u64)(HUGE - 1);
			c.len = HUGE;
		}
		if (ioctl(u->fd, UFFDIO_COPY, &c) != 0)
			break;
		u->copied++;
	}
	// The faulting thread waits for ever for a page that nobody fills.
	if (u->copied < u->want) {
		printf("podos-boot: uffd: %d of %d faults resolved: %s\n", u->copied, u->want, strerror(errno));
		fflush(stdout);
		close(u->fd);
	}
	return NULL;
}

// A region of 4 MiB that asks for huge pages: a fault must not fill 2 MiB
// with zeros behind the back of the server. Two faults of the first 2 MiB get
// one page each; one fault of the second 2 MiB gets all of it in one copy. A
// change of the protection then makes the kernel map the pages again.
static int uffd_huge(int fd)
{
	struct uffd u = {.fd = fd, .page = sysconf(_SC_PAGESIZE), .want = 3};
	char *all = mmap(NULL, 3 * HUGE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	volatile char *m = (char *)(((unsigned long)all + HUGE - 1) & ~(HUGE - 1));
	struct uffdio_register r = {.range = {.start = (unsigned long)m, .len = 2 * HUGE},
				    .mode = UFFDIO_REGISTER_MODE_MISSING};
	long bad = 0;
	pthread_t t;

	u.huge = (unsigned long)m + HUGE;
	if (all == MAP_FAILED)
		return 1;
	madvise((void *)m, 2 * HUGE, MADV_HUGEPAGE);	// no THP: EINVAL
	if (ioctl(fd, UFFDIO_REGISTER, &r) != 0 || pthread_create(&t, NULL, uffd_serve, &u) != 0) {
		printf("podos-boot: uffd: huge pages: setup: %s\n", strerror(errno));
		return 1;
	}
	bad += m[5 * u.page] != 0x5a;
	m[6 * u.page + 1] = 1;
	bad += m[6 * u.page] != 0x5a || m[6 * u.page + 1] != 1;
	bad += m[HUGE + 9 * u.page] != 0x5a;
	pthread_join(t, NULL);
	mprotect((void *)(m + HUGE), HUGE, PROT_READ);
	mprotect((void *)(m + HUGE), HUGE, PROT_READ | PROT_WRITE);
	for (unsigned long i = HUGE; i < 2 * HUGE; i += u.page) {
		bad += m[i] != 0x5a;
		m[i] = 2;
		bad += m[i] != 2 || m[i + 1] != 0x5a;
	}
	if (bad || u.copied != 3)
		printf("podos-boot: uffd: huge pages: %ld wrong bytes, %d of 3 faults\n", bad, u.copied);
	munmap(all, 3 * HUGE);
	return bad || u.copied != 3;
}

// 1 when a page fault does not reach the thread that serves it, or when
// the page does not have the bytes of UFFDIO_COPY.
int uffd_check(void)
{
	struct uffd u = {.page = sysconf(_SC_PAGESIZE), .want = 2};
	struct uffdio_api api = {.api = UFFD_API};
	struct uffdio_register r;
	volatile char *m;
	pthread_t t;
	int ok;

	u.fd = syscall(SYS_userfaultfd, O_CLOEXEC | UFFD_USER_MODE_ONLY);
	if (u.fd < 0) {
		printf("podos-boot: uffd: userfaultfd: %s (USERFAULTFD)\n", strerror(errno));
		return 1;
	}
	m = mmap(NULL, 2 * u.page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	memset(&r, 0, sizeof(r));
	r.range.start = (unsigned long)m;
	r.range.len = 2 * u.page;
	r.mode = UFFDIO_REGISTER_MODE_MISSING;
	if (m == MAP_FAILED || ioctl(u.fd, UFFDIO_API, &api) != 0 ||
	    ioctl(u.fd, UFFDIO_REGISTER, &r) != 0 || pthread_create(&t, NULL, uffd_serve, &u) != 0) {
		printf("podos-boot: uffd: setup: %s\n", strerror(errno));
		close(u.fd);
		return 1;
	}
	ok = m[7] == 0x5a;	// a read fault, then a write fault
	m[u.page + 7] = 1;
	ok = ok && m[u.page + 7] == 1 && m[u.page + 8] == 0x5a;
	pthread_join(t, NULL);
	ok = ok && u.copied == 2 && !uffd_huge(u.fd);
	close(u.fd);
	munmap((void *)m, 2 * u.page);
	printf("podos-boot: uffd: %s\n", ok ? "faults of small and of huge pages resolved" : "wrong bytes");
	return !ok;
}

// The extensions, with a revision that iptables 1.8 uses.
static const struct xt {
	const char *name;
	int rev, target;
} xt[] = {
	{"addrtype", 1, 0}, {"conntrack", 3, 0}, {"comment", 0, 0}, {"multiport", 1, 0},
	{"mark", 1, 0}, {"connmark", 1, 0}, {"limit", 0, 0}, {"owner", 1, 0},
	{"recent", 1, 0}, {"statistic", 0, 0}, {"set", 4, 0},
	{"MASQUERADE", 0, 1}, {"DNAT", 2, 1}, {"SNAT", 1, 1}, {"REDIRECT", 0, 1},
	{"REJECT", 0, 1}, {"LOG", 0, 1}, {"MARK", 2, 1}, {"CONNMARK", 1, 1},
	{"TCPMSS", 0, 1}, {NULL, 0, 0},
};

static void *put_attr(char *p, int type, const void *data, int len)
{
	struct nlattr *a = (void *)p;

	a->nla_type = type;
	a->nla_len = NLA_HDRLEN + len;
	memcpy(p + NLA_HDRLEN, data, len);
	return p + NLA_ALIGN(a->nla_len);
}

// 0, or the error of the kernel for one extension of one family.
static int xt_ask(int fd, int family, const struct xt *x)
{
	struct sockaddr_nl to = {.nl_family = AF_NETLINK};
	union {
		struct nlmsghdr h;
		char b[4096];
	} u;
	struct nfgenmsg *g = NLMSG_DATA(&u.h);
	__be32 rev = htonl(x->rev), target = htonl(x->target);
	char *p = (char *)g + NLMSG_ALIGN(sizeof(*g));
	ssize_t n;

	memset(&u, 0, sizeof(u));
	g->nfgen_family = family;
	p = put_attr(p, NFTA_COMPAT_NAME, x->name, strlen(x->name) + 1);
	p = put_attr(p, NFTA_COMPAT_REV, &rev, sizeof(rev));
	p = put_attr(p, NFTA_COMPAT_TYPE, &target, sizeof(target));
	u.h.nlmsg_type = NFNL_SUBSYS_NFT_COMPAT << 8 | NFNL_MSG_COMPAT_GET;
	u.h.nlmsg_flags = NLM_F_REQUEST;
	u.h.nlmsg_len = p - u.b;
	if (sendto(fd, &u, u.h.nlmsg_len, 0, (void *)&to, sizeof(to)) < 0)
		return errno;
	n = recv(fd, &u, sizeof(u), 0);
	if (n < (ssize_t)sizeof(u.h))
		return n < 0 ? errno : EBADMSG;
	if (u.h.nlmsg_type == NLMSG_ERROR)
		return -((struct nlmsgerr *)NLMSG_DATA(&u.h))->error;
	return 0;
}

int xt6_check(void)
{
	struct timeval tv = {.tv_sec = 5};
	int fd = socket(AF_NETLINK, SOCK_RAW | SOCK_CLOEXEC, NETLINK_NETFILTER);
	int bad = 0, i, k, e, n = 0;

	if (fd < 0) {
		printf("podos-boot: xt6: no nfnetlink: %s\n", strerror(errno));
		return 1;
	}
	setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
	for (i = 0; xt[i].name; i++)
		for (k = 0; k < 2; k++) {
			e = xt_ask(fd, k ? AF_INET6 : AF_INET, &xt[i]);
			n++;
			if (!e)
				continue;
			printf("podos-boot: xt6: IPv%d %s revision %d: %s\n", k ? 6 : 4, xt[i].name,
			       xt[i].rev, strerror(e));
			bad = 1;
		}
	close(fd);
	if (!bad)
		printf("podos-boot: xt6: %d matches and targets of xtables for IPv4 and IPv6\n", n);
	return bad;
}

// 1 when a JITed program does not run to its end: it calls the helper
// bpf_ktime_get_ns() two times and returns 42 when the time did not go
// back. The JIT writes a call from the module range to the kernel text: a
// PIE kernel (pvm-guest) needs its own code for that.
static int bpf_run_check(void)
{
	static const struct bpf_insn prog[] = {
		{.code = BPF_JMP | BPF_CALL, .imm = BPF_FUNC_ktime_get_ns},
		{.code = BPF_ALU64 | BPF_MOV | BPF_X, .dst_reg = BPF_REG_6, .src_reg = BPF_REG_0},
		{.code = BPF_JMP | BPF_CALL, .imm = BPF_FUNC_ktime_get_ns},
		{.code = BPF_ALU64 | BPF_MOV | BPF_X, .dst_reg = BPF_REG_7, .src_reg = BPF_REG_0},
		{.code = BPF_ALU64 | BPF_MOV | BPF_K, .dst_reg = BPF_REG_0, .imm = 42},
		{.code = BPF_JMP | BPF_JGE | BPF_X, .dst_reg = BPF_REG_7, .src_reg = BPF_REG_6, .off = 1},
		{.code = BPF_ALU64 | BPF_MOV | BPF_K, .dst_reg = BPF_REG_0, .imm = 1},
		{.code = BPF_JMP | BPF_EXIT},
	};
	static char vlog[4096];
	char data[64] = {0};
	union bpf_attr a;
	int fd, r;

	memset(&a, 0, sizeof(a));
	a.prog_type = BPF_PROG_TYPE_SOCKET_FILTER;
	a.insns = (uintptr_t)prog;
	a.insn_cnt = sizeof(prog) / sizeof(prog[0]);
	a.license = (uintptr_t)"GPL";
	a.log_buf = (uintptr_t)vlog;
	a.log_size = sizeof(vlog);
	a.log_level = 1;
	fd = syscall(SYS_bpf, BPF_PROG_LOAD, &a, sizeof(a));
	if (fd < 0) {
		printf("podos-boot: bpf: load: %s: %s\n", strerror(errno), vlog);
		return 1;
	}
	memset(&a, 0, sizeof(a));
	a.test.prog_fd = fd;
	a.test.data_in = (uintptr_t)data;
	a.test.data_size_in = sizeof(data);
	a.test.repeat = 1000;
	r = syscall(SYS_bpf, BPF_PROG_TEST_RUN, &a, sizeof(a));
	close(fd);
	if (r != 0 || a.test.retval != 42) {
		printf("podos-boot: bpf: run: %s, result %u, not 42\n", r ? strerror(errno) : "done", a.test.retval);
		return 1;
	}
	return 0;
}

// 1 when a JITed program does not reach the per-CPU memory of its own CPU:
// it writes 0x5a00 + the CPU number to a per-CPU array, and user space reads
// the array. The JIT makes the address from the per-CPU offset of the kernel,
// which it cut to 32 bits in a PIE kernel (pvm-guest, T-116).
static int bpf_percpu_check(void)
{
	static uint64_t val[4096];
	struct bpf_insn prog[] = {
		{.code = BPF_ST | BPF_MEM | BPF_W, .dst_reg = BPF_REG_10, .off = -4, .imm = 0},
		{.code = BPF_ALU64 | BPF_MOV | BPF_X, .dst_reg = BPF_REG_2, .src_reg = BPF_REG_10},
		{.code = BPF_ALU64 | BPF_ADD | BPF_K, .dst_reg = BPF_REG_2, .imm = -4},
		{.code = BPF_LD | BPF_DW | BPF_IMM, .dst_reg = BPF_REG_1, .src_reg = BPF_PSEUDO_MAP_FD},
		{0},
		{.code = BPF_JMP | BPF_CALL, .imm = BPF_FUNC_map_lookup_elem},
		{.code = BPF_JMP | BPF_JNE | BPF_K, .dst_reg = BPF_REG_0, .off = 2, .imm = 0},
		{.code = BPF_ALU64 | BPF_MOV | BPF_K, .dst_reg = BPF_REG_0, .imm = 1},
		{.code = BPF_JMP | BPF_EXIT},
		{.code = BPF_ALU64 | BPF_MOV | BPF_X, .dst_reg = BPF_REG_6, .src_reg = BPF_REG_0},
		{.code = BPF_JMP | BPF_CALL, .imm = BPF_FUNC_get_smp_processor_id},
		{.code = BPF_ALU64 | BPF_ADD | BPF_K, .dst_reg = BPF_REG_0, .imm = 0x5a00},
		{.code = BPF_STX | BPF_MEM | BPF_DW, .dst_reg = BPF_REG_6, .src_reg = BPF_REG_0},
		{.code = BPF_ALU64 | BPF_MOV | BPF_K, .dst_reg = BPF_REG_0, .imm = 42},
		{.code = BPF_JMP | BPF_EXIT},
	};
	static char vlog[4096];
	unsigned long mask, one;
	char data[64] = {0};
	union bpf_attr a;
	unsigned int cpu, zero = 0;
	int map, fd, r, bad = 0;

	// Stay on one CPU, the last one that is allowed.
	if (syscall(SYS_sched_getaffinity, 0, sizeof(mask), &mask) <= 0)
		return 1;
	for (cpu = 63; cpu > 0 && !(mask >> cpu & 1); cpu--)
		;
	one = 1UL << cpu;
	syscall(SYS_sched_setaffinity, 0, sizeof(one), &one);
	memset(&a, 0, sizeof(a));
	a.map_type = BPF_MAP_TYPE_PERCPU_ARRAY;
	a.key_size = 4;
	a.value_size = 8;
	a.max_entries = 1;
	map = syscall(SYS_bpf, BPF_MAP_CREATE, &a, sizeof(a));
	prog[3].imm = map;
	memset(&a, 0, sizeof(a));
	a.prog_type = BPF_PROG_TYPE_SOCKET_FILTER;
	a.insns = (uintptr_t)prog;
	a.insn_cnt = sizeof(prog) / sizeof(prog[0]);
	a.license = (uintptr_t)"GPL";
	a.log_buf = (uintptr_t)vlog;
	a.log_size = sizeof(vlog);
	a.log_level = 1;
	fd = map < 0 ? -1 : syscall(SYS_bpf, BPF_PROG_LOAD, &a, sizeof(a));
	if (fd < 0) {
		printf("podos-boot: bpf: per-CPU load: %s: %s\n", strerror(errno), vlog);
		return 1;
	}
	memset(&a, 0, sizeof(a));
	a.test.prog_fd = fd;
	a.test.data_in = (uintptr_t)data;
	a.test.data_size_in = sizeof(data);
	r = syscall(SYS_bpf, BPF_PROG_TEST_RUN, &a, sizeof(a));
	if (r != 0 || a.test.retval != 42)
		bad = 1;
	memset(&a, 0, sizeof(a));
	a.map_fd = map;
	a.key = (uintptr_t)&zero;
	a.value = (uintptr_t)val;
	if (syscall(SYS_bpf, BPF_MAP_LOOKUP_ELEM, &a, sizeof(a)) != 0 || val[cpu] != 0x5a00 + cpu)
		bad = 1;
	if (bad)
		printf("podos-boot: bpf: per-CPU array on CPU %u: run %d, value %#llx\n", cpu, r,
		       (unsigned long long)val[cpu]);
	close(fd);
	close(map);
	syscall(SYS_sched_setaffinity, 0, sizeof(mask), &mask);
	return bad;
}

// vmalloc_check: the vmalloc area has one of the sizes of the kernel, also
// after KASLR moved its start (pvm-74/0043). 32 TiB and 12800 TiB are those of
// x86_64, 5 TiB and 3 PiB those of a PVM guest.
int vmalloc_check(void)
{
#ifdef __x86_64__
	static const unsigned long long tib[] = {32, 12800, 5, 3072};
	unsigned long long kb = 0;
	char line[128];
	unsigned int i;
	FILE *f = fopen("/proc/meminfo", "r");

	while (f && fgets(line, sizeof(line), f) && sscanf(line, "VmallocTotal: %llu", &kb) != 1)
		;
	if (f)
		fclose(f);
	for (i = 0; i < sizeof(tib) / sizeof(tib[0]); i++)
		if (kb == (tib[i] << 30) - 1)
			return 0;
	printf("podos-boot: vmalloc: a wrong size of %llu kB\n", kb);
	return 1;
#else
	return 0;
#endif
}

// netns_check: each container gets a new network namespace. A tunnel driver that is
// built in must not put its fallback device there (linux-7.4/0190, 0071).
int netns_check(void)
{
	char line[256];
	int st = 1, n = 0;
	pid_t pid;
	FILE *f;

	fflush(stdout);
	pid = fork();
	if (pid == 0) {
		if (syscall(SYS_unshare, 0x40000000) != 0) {	// CLONE_NEWNET
			printf("podos-boot: netns: unshare: %s\n", strerror(errno));
			fflush(stdout);
			_exit(1);
		}
		f = fopen("/proc/self/net/dev", "r");
		while (f && fgets(line, sizeof(line), f)) {
			if (!strchr(line, ':'))
				continue;	// the two lines of the head
			n++;
			if (!strstr(line, " lo:"))
				printf("podos-boot: netns: a new network namespace has %s", line);
		}
		fflush(stdout);
		_exit(n != 1);
	}
	if (pid < 0 || waitpid(pid, &st, 0) != pid || st != 0) {
		printf("podos-boot: netns: a new network namespace has not only lo\n");
		return 1;
	}
	return 0;
}

int features_check(void)
{
	static const char *path[] = {
		"/dev/loop-control", "/proc/sys/fs/binfmt_misc/register", "/sys/fs/cgroup/cgroup.controllers",
		"/proc/self/timens_offsets", NULL,
	};
	int bad = uffd_check() | xt6_check() | netns_check() | fentry_check() | nat_check() | segbase_check() | bpf_run_check() | bpf_percpu_check() | vmalloc_check(), i, fd;
	struct timespec ts;

	mkdir("/dev", 0755);
	mount("devtmpfs", "/dev", "devtmpfs", 0, NULL);	// EBUSY when mounted
	mount("binfmt_misc", "/proc/sys/fs/binfmt_misc", "binfmt_misc", 0, NULL);
	for (i = 0; path[i]; i++)
		if (!exists(path[i])) {
			printf("podos-boot: no %s\n", path[i]);
			bad = 1;
		}
	fd = inotify_init1(IN_CLOEXEC);
	if (fd < 0) {
		printf("podos-boot: inotify: %s\n", strerror(errno));
		bad = 1;
	}
	close(fd);
	// KCMP_FILE of descriptor 1 with itself gives 0 (CRIU).
	if (syscall(SYS_kcmp, getpid(), getpid(), 0, 1, 1) != 0) {
		printf("podos-boot: kcmp: %s\n", strerror(errno));
		bad = 1;
	}
	if (clock_getres(CLOCK_MONOTONIC, &ts) != 0 || ts.tv_sec || ts.tv_nsec != 1) {
		printf("podos-boot: no high-resolution timers: %ld ns\n", (long)ts.tv_nsec);
		bad = 1;
	}
	if (!bad)
		printf("podos-boot: features: userfaultfd, BPF programs with a helper and a per-CPU array, inotify, kcmp, loop, binfmt_misc, timers of 1 ns\n");
	return bad;
}
