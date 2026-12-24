// SPDX-License-Identifier: 0BSD
// The checks of the kernel features that container tools use (init.c):
// "uffd": userfaultfd() resolves a missing page of a second thread
// (T-083); "xt6": nf_tables offers the xtables matches and targets of
// Docker, kube-proxy and Tailscale for IPv4 and for IPv6 (T-097).
// features_check() runs these two, a BPF program that calls a helper, and the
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
#include <time.h>
#include <unistd.h>
#include "kcheck.h"

#ifndef UFFD_USER_MODE_ONLY
#define UFFD_USER_MODE_ONLY 1
#endif

struct uffd {
	int fd;
	long page;
	int copied;	// the pages that UFFDIO_COPY filled
};

static void *uffd_serve(void *arg)
{
	struct uffd *u = arg;
	static char src[65536] __attribute__((aligned(65536)));

	memset(src, 0x5a, sizeof(src));
	while (u->copied < 2) {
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
		if (ioctl(u->fd, UFFDIO_COPY, &c) != 0)
			break;
		u->copied++;
	}
	// The faulting thread waits for ever for a page that nobody fills.
	if (u->copied < 2) {
		printf("podos-boot: uffd: %d of 2 faults resolved: %s\n", u->copied, strerror(errno));
		fflush(stdout);
		close(u->fd);
	}
	return NULL;
}

// 1 when a page fault does not reach the thread that serves it, or when
// the page does not have the bytes of UFFDIO_COPY.
int uffd_check(void)
{
	struct uffd u = {.page = sysconf(_SC_PAGESIZE)};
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
	ok = ok && u.copied == 2;
	close(u.fd);
	munmap((void *)m, 2 * u.page);
	printf("podos-boot: uffd: %s\n", ok ? "a read and a write fault resolved" : "wrong bytes");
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

int features_check(void)
{
	static const char *path[] = {
		"/dev/loop-control", "/proc/sys/fs/binfmt_misc/register", "/sys/fs/cgroup/cgroup.controllers",
		"/proc/self/timens_offsets", NULL,
	};
	int bad = uffd_check() | xt6_check() | bpf_run_check(), i, fd;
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
		printf("podos-boot: features: userfaultfd, a BPF program with a helper, inotify, kcmp, loop, binfmt_misc, timers of 1 ns\n");
	return bad;
}
