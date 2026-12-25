// SPDX-License-Identifier: 0BSD
// More programs that a snapshot must not wait for (park.mjs):
//
//   park-events events DIR   a tracer that holds one child at each event: fork, vfork,
//                            the end of vfork, clone, exec, exit, a seccomp filter
//   park-events fuse DIR     a program that waits for a FUSE daemon all the time
//
// It makes DIR/ready, waits for DIR/go, and prints "NAME ok" or "NAME bad: DETAIL" for
// each, then "end". Exit codes: 0 done, 64 usage.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/audit.h>
#include <linux/filter.h>
#include <linux/fuse.h>
#include <linux/seccomp.h>
#include <signal.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/prctl.h>
#include <sys/ptrace.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/uio.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

struct regs { unsigned long long x[31], sp, pc, pstate; };
static char dir[128];

static void nap(int ms) { nanosleep(&(struct timespec){ ms / 1000, ms % 1000 * 1000000L }, NULL); }
static const char *in_dir(const char *name)
{
	static char p[160];
	snprintf(p, sizeof(p), "%s/%s", dir, name);
	return p;
}
static void ready(void) { close(open(in_dir("ready"), O_CREAT | O_WRONLY, 0644)); }
static int gone(void) { return access(in_dir("go"), F_OK) == 0; }

static long trace(int request, pid_t c, long addr, void *data) { return ptrace(request, c, (void *)addr, data); }
static struct regs get(pid_t c)
{
	struct regs r = { 0 };
	struct iovec v = { &r, sizeof(r) };
	trace(PTRACE_GETREGSET, c, 1, &v);
	return r;
}

// What the children do. Each ends with 40 when all was right.
static int child_of(pid_t k, int flags)
{
	int st;
	return k > 0 && waitpid(k, &st, flags) == k && st == 7 << 8 ? 40 : 1;
}
static int child_fork(void)
{
	pid_t k = fork();
	if (!k)
		_exit(7);
	return child_of(k, 0);
}
static int child_vfork(void)
{
	pid_t k = vfork();
	if (!k)
		_exit(7);
	return child_of(k, 0);
}
static int child_clone(void)
{
	pid_t k = syscall(SYS_clone, 0, 0, 0, 0, 0);
	if (!k)
		_exit(7);
	return child_of(k, __WALL);
}
static int child_exec(void)
{
	char *argv[] = { "park-events", "held", "x", NULL }, *envp[] = { "HELD=yes", NULL };
	execve("/proc/self/exe", argv, envp);
	return 2;
}
static int child_exit(void) { return 40; }
static int filter(void)
{
	struct sock_filter f[] = {
		BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, nr)),
		BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, SYS_getppid, 0, 1),
		BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_TRACE | 9),
		BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW),
	};
	struct sock_fprog p = { sizeof(f) / sizeof(f[0]), f };
	return prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) || prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &p);
}
static int child_filter(void)
{
	pid_t parent = getppid();
	return !filter() && syscall(SYS_getppid) == parent ? 40 : 3;
}
static int child_skip(void) { return !filter() && syscall(SYS_getppid) == 77 ? 40 : 4; }

enum { SKIP = 1 };
static const struct { const char *name; int (*run)(void); int event, what; } kinds[] = {
	{ "event of fork", child_fork, PTRACE_EVENT_FORK, 0 },
	{ "event of vfork", child_vfork, PTRACE_EVENT_VFORK, 0 },
	{ "event of the end of vfork", child_vfork, PTRACE_EVENT_VFORK_DONE, 0 },
	{ "event of clone", child_clone, PTRACE_EVENT_CLONE, 0 },
	{ "event of exec", child_exec, PTRACE_EVENT_EXEC, 0 },
	{ "event of exit", child_exit, PTRACE_EVENT_EXIT, 0 },
	{ "event of seccomp", child_filter, PTRACE_EVENT_SECCOMP, 0 },
	{ "event of seccomp, no call", child_skip, PTRACE_EVENT_SECCOMP, SKIP },
};
#define KINDS (int)(sizeof(kinds) / sizeof(kinds[0]))
#define OPTIONS (PTRACE_O_TRACEFORK | PTRACE_O_TRACEVFORK | PTRACE_O_TRACEVFORKDONE | PTRACE_O_TRACECLONE | \
		 PTRACE_O_TRACEEXEC | PTRACE_O_TRACEEXIT | PTRACE_O_TRACESECCOMP)

// Let the task that has stopped with `st` go on. A signal goes to it, an event is none.
static void go_on(pid_t c, int st) { trace(PTRACE_CONT, c, 0, (void *)(long)(st >> 16 ? 0 : WSTOPSIG(st))); }

static void events(void)
{
	pid_t c[KINDS];
	unsigned long message[KINDS], now_message;
	struct regs before[KINDS];

	for (int k = 0; k < KINDS; k++) {
		int p[2], st = 0;
		if (pipe(p))
			exit(1);
		c[k] = fork();
		if (!c[k]) {
			char b;
			close(p[1]);
			(void)!read(p[0], &b, 1); // until the tracer has it
			_exit(kinds[k].run());
		}
		close(p[0]);
		trace(PTRACE_SEIZE, c[k], 0, (void *)OPTIONS);
		close(p[1]);
		while (waitpid(c[k], &st, 0) == c[k] && WIFSTOPPED(st) && st >> 16 != kinds[k].event) {
			// The child of a vfork must end first: its parent waits for it.
			go_on(c[k], st);
			if (kinds[k].event == PTRACE_EVENT_VFORK_DONE)
				for (pid_t w; (w = waitpid(-1, &st, __WALL | WNOHANG)) != c[k] || st >> 16 != kinds[k].event; nap(5))
					if (w > 0 && WIFSTOPPED(st))
						go_on(w, st);
			if (st >> 16 == kinds[k].event)
				break;
		}
		message[k] = 0;
		trace(PTRACE_GETEVENTMSG, c[k], 0, &message[k]);
		before[k] = get(c[k]);
	}
	ready();
	while (!gone())
		nap(50);
	for (int k = 0; k < KINDS; k++) {
		struct regs now = get(c[k]);
		int st = 0, same;
		pid_t w;

		now_message = 0;
		trace(PTRACE_GETEVENTMSG, c[k], 0, &now_message);
		same = !memcmp(&now, &before[k], sizeof(now)) && now_message == message[k];
		if (kinds[k].what == SKIP) {
			int none = -1;
			struct iovec v = { &none, sizeof(none) }, all = { &now, sizeof(now) };
			now.x[0] = 77;
			trace(PTRACE_SETREGSET, c[k], 1, &all);
			trace(PTRACE_SETREGSET, c[k], 0x404, &v); // NT_ARM_SYSTEM_CALL
		}
		trace(PTRACE_CONT, c[k], 0, 0);
		while ((w = waitpid(-1, &st, __WALL)) > 0 && !(w == c[k] && !WIFSTOPPED(st)))
			if (WIFSTOPPED(st))
				go_on(w, st);
		if (same && w == c[k] && WIFEXITED(st) && WEXITSTATUS(st) == 40)
			printf("%s ok\n", kinds[k].name);
		else
			printf("%s bad: the same %d, message %lx then %lx, status %x\n", kinds[k].name, same, message[k], now_message, st);
	}
}

// A file system with the one file "f", where each byte is the low byte of its
// place. Each read takes 100 ms, and a program that the kernel interrupts shows.
static void answer(int fd, struct fuse_in_header *in, int error, void *data, size_t n)
{
	struct fuse_out_header h = { sizeof(h) + (error ? 0 : n), error, in->unique };
	struct iovec v[2] = { { &h, sizeof(h) }, { data, error ? 0 : n } };
	(void)!writev(fd, v, 2);
}
static void daemon_of(int fd, int *interrupts)
{
	static char buf[70000];
	for (;;) {
		ssize_t n = read(fd, buf, sizeof(buf));
		struct fuse_in_header *in = (void *)buf;
		void *arg = in + 1;
		struct fuse_attr a = { .ino = in->nodeid, .mode = in->nodeid == 1 ? S_IFDIR | 0755 : S_IFREG | 0644, .nlink = 1, .size = 1 << 20 };

		if (n < 0 && (errno == EINTR || errno == EAGAIN || errno == ENOENT))
			continue;
		if (n <= 0)
			_exit(0);
		switch (in->opcode) {
		case FUSE_INIT: {
			struct fuse_init_out o = { .major = 7, .minor = 31, .max_readahead = 0, .max_write = 65536 };
			answer(fd, in, 0, &o, sizeof(o));
			break;
		}
		case FUSE_GETATTR: {
			struct fuse_attr_out o = { .attr = a };
			answer(fd, in, 0, &o, sizeof(o));
			break;
		}
		case FUSE_LOOKUP: {
			struct fuse_entry_out o = { .nodeid = 2, .attr = a };
			o.attr.ino = 2;
			o.attr.mode = S_IFREG | 0644;
			answer(fd, in, strcmp(arg, "f") ? -ENOENT : 0, &o, sizeof(o));
			break;
		}
		case FUSE_OPEN: {
			struct fuse_open_out o = { .fh = 1, .open_flags = FOPEN_DIRECT_IO };
			answer(fd, in, 0, &o, sizeof(o));
			break;
		}
		case FUSE_READ: {
			struct fuse_read_in *r = arg;
			static unsigned char data[65536];
			unsigned size = r->size < sizeof(data) ? r->size : sizeof(data);
			for (unsigned i = 0; i < size; i++)
				data[i] = r->offset + i;
			struct fuse_in_header h = *in;
			nap(100);
			answer(fd, &h, 0, data, size);
			break;
		}
		case FUSE_INTERRUPT:
			++*interrupts;
			break;
		case FUSE_FORGET:
		case FUSE_BATCH_FORGET:
			break;
		default:
			answer(fd, in, -ENOSYS, NULL, 0);
		}
	}
}
static void fuse(void)
{
	int fd = open("/dev/fuse", O_RDWR), f, reads = 0, more = 0;
	int *interrupts = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	char options[80];

	mkdir(in_dir("fs"), 0755);
	snprintf(options, sizeof(options), "fd=%d,rootmode=40000,user_id=0,group_id=0", fd);
	if (fd < 0 || mount("test", in_dir("fs"), "fuse", 0, options)) {
		printf("fuse bad: no mount: %s\n", strerror(errno));
		return;
	}
	pid_t d = fork();
	if (!d)
		daemon_of(fd, interrupts);
	close(fd);
	f = open(in_dir("fs/f"), O_RDONLY);
	while (more < 10) {
		unsigned char b[100];
		long at = reads * 100L;
		ssize_t n = pread(f, b, sizeof(b), at);
		int bad = n != sizeof(b);
		for (int i = 0; !bad && i < n; i++)
			bad = b[i] != (unsigned char)(at + i);
		if (bad) {
			printf("fuse bad: read %d gave %zd: %s\n", reads, n, strerror(errno));
			break;
		}
		if (++reads == 3)
			ready();
		reads %= 10000;
		if (gone())
			more++;
	}
	if (more == 10)
		printf(*interrupts ? "fuse bad: %d requests were interrupted\n" : "fuse ok\n", *interrupts);
	close(f);
	umount2(in_dir("fs"), MNT_DETACH);
	kill(d, SIGKILL);
	waitpid(d, NULL, 0);
}

int main(int argc, char **argv)
{
	if (argc == 3 && !strcmp(argv[1], "held"))
		return getenv("HELD") && !strcmp(getenv("HELD"), "yes") ? 40 : 5;
	if (argc != 3 || (strcmp(argv[1], "events") && strcmp(argv[1], "fuse"))) {
		fprintf(stderr, "usage: park-events events|fuse DIR\n");
		return 64;
	}
	setvbuf(stdout, NULL, _IOLBF, 0);
	snprintf(dir, sizeof(dir), "%s", argv[2]);
	if (!strcmp(argv[1], "events"))
		events();
	else
		fuse();
	puts("end");
	return 0;
}
