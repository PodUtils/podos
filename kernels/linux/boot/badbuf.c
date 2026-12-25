// SPDX-License-Identifier: 0BSD
// "badbuf" (T-272): system calls with a buffer that ends at a page with no access.
//
// Of a buffer of N bytes the first K can be used, and the byte behind them
// cannot. The kernel copies as far as it can and says so. uml-inproc copied 8 bytes at a time, and
// told of nothing when these 8 crossed the border. A write() to a file then tried for ever:
// the first byte is there, and no byte came.
//
// Each call runs for each K from 0 to 17 and for some sizes N. It must end,
// and give what Linux gives on x86: a file, a pipe and a socket take the K
// bytes or give EFAULT, and the bytes behind the K are not touched. Each way
// runs in a program of its own; one that does not end in 10 s is killed, and
// that must work too.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/io_uring.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/random.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/uio.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

int badbuf_check(const char *dir);

#define PG 4096
static const int sizes[] = { 1, 7, 8, 9, 15, 16, 24, 64, 100, 127, 128, 129, 500, 4096 };
static char *edge;	// the first byte of the page with no access
static const char *where;
static int file = -1;

static int files(void)
{
	char path[128];

	snprintf(path, sizeof(path), "%s/badbuf.%d", where, getpid());
	file = open(path, O_RDWR | O_CREAT | O_TRUNC, 0600);
	unlink(path);
	return file < 0;
}

// Where did the K bytes go? 0: right. The bytes of the buffer are 1, 2, 3 ...
static int bytes_ok(const char *b, long n)
{
	for (long i = 0; i < n; i++)
		if (b[i] != (char)(i + 1))
			return 0;
	return 1;
}

// A call that reads the buffer: what it took, and the bytes that arrived, in got.
static long w_file(char *b, int n, char *got)
{
	long r;

	if (ftruncate(file, 0))
		return -1000;
	r = pwrite(file, b, n, 0);
	return r > 0 && pread(file, got, PG, 0) != r ? -1001 : r;
}
static long w_middle(char *b, int n, char *got)	// into a page that is there, not at its start
{
	static const char zero[2 * PG];
	long r;

	if (pwrite(file, zero, sizeof(zero), 0) != sizeof(zero))
		return -1000;
	r = pwrite(file, b, n, 1001);
	return r > 0 && pread(file, got, r, 1001) != r ? -1001 : r;
}
static long w_vec(char *b, int n, char *got)
{
	struct iovec v[2] = { { b, n / 2 }, { b + n / 2, n - n / 2 } };
	long r;

	if (ftruncate(file, 0))
		return -1000;
	r = pwritev(file, v, 2, 0);
	return r > 0 && pread(file, got, PG, 0) != r ? -1001 : r;
}
static long w_pipe(char *b, int n, char *got)
{
	int p[2];
	long r;

	if (pipe(p))
		return -1000;
	r = write(p[1], b, n);
	if (r > 0 && read(p[0], got, PG) != r)
		r = -1001;
	close(p[0]), close(p[1]);
	return r;
}
static long sock(int type, char *b, int n, char *got)
{
	struct iovec v = { b, n };
	struct msghdr m = { .msg_iov = &v, .msg_iovlen = 1 };
	int p[2];
	long r;

	if (socketpair(AF_UNIX, type, 0, p))
		return -1000;
	r = sendmsg(p[1], &m, MSG_DONTWAIT);
	if (r > 0 && read(p[0], got, PG) != r)
		r = -1001;
	close(p[0]), close(p[1]);
	return r;
}
static long w_stream(char *b, int n, char *got) { return sock(SOCK_STREAM, b, n, got); }
static long w_dgram(char *b, int n, char *got) { return sock(SOCK_DGRAM, b, n, got); }

// One request of io_uring: op on the file at offset 0.
static long ring(int op, char *b, int n)
{
	struct io_uring_params p = { 0 };
	int fd = (int)syscall(SYS_io_uring_setup, 2, &p);
	unsigned char *sq, *cq;
	struct io_uring_sqe *e;
	long r;

	if (fd < 0)
		return -1002;		// a kernel without it, or a host that forbids it
	sq = mmap(NULL, p.sq_off.array + p.sq_entries * 4, PROT_READ | PROT_WRITE, MAP_SHARED, fd, IORING_OFF_SQ_RING);
	cq = mmap(NULL, p.cq_off.cqes + p.cq_entries * sizeof(struct io_uring_cqe), PROT_READ | PROT_WRITE, MAP_SHARED, fd, IORING_OFF_CQ_RING);
	e = mmap(NULL, p.sq_entries * sizeof(*e), PROT_READ | PROT_WRITE, MAP_SHARED, fd, IORING_OFF_SQES);
	if (sq == MAP_FAILED || cq == MAP_FAILED || e == MAP_FAILED)
		return -1000;
	memset(e, 0, sizeof(*e));
	e->opcode = op, e->fd = file, e->addr = (unsigned long)b, e->len = n;
	*(unsigned *)(sq + p.sq_off.array) = 0;
	__atomic_store_n((unsigned *)(sq + p.sq_off.tail), 1, __ATOMIC_RELEASE);
	if (syscall(SYS_io_uring_enter, fd, 1, 1, IORING_ENTER_GETEVENTS, NULL, 0) != 1)
		return -1000;
	r = ((struct io_uring_cqe *)(cq + p.cq_off.cqes))->res;
	munmap(sq, p.sq_off.array + p.sq_entries * 4), munmap(cq, p.cq_off.cqes + p.cq_entries * sizeof(struct io_uring_cqe));
	munmap(e, p.sq_entries * sizeof(*e)), close(fd);
	if (r < 0)
		errno = (int)-r, r = -1;
	return r;
}
static long w_ring(char *b, int n, char *got)
{
	long r;

	if (ftruncate(file, 0))
		return -1000;
	r = ring(IORING_OP_WRITE, b, n);
	return r > 0 && pread(file, got, PG, 0) != r ? -1001 : r;
}

// Calls that write to the buffer. The source holds 1, 2, 3 ...
static char source[PG];
static int fill(void)
{
	return pwrite(file, source, PG, 0) != PG;
}
static long r_file(char *b, int n, char *got) { (void)got; return fill() ? -1000 : pread(file, b, n, 0); }
static long r_ring(char *b, int n, char *got) { (void)got; return fill() ? -1000 : ring(IORING_OP_READ, b, n); }
static long r_pipe(char *b, int n, char *got)
{
	int p[2];
	long r;

	(void)got;
	if (pipe(p) || write(p[1], source, n) != n)
		return -1000;
	r = read(p[0], b, n);
	close(p[0]), close(p[1]);
	return r;
}
static long r_stream(char *b, int n, char *got)
{
	int p[2];
	long r;

	(void)got;
	if (socketpair(AF_UNIX, SOCK_STREAM, 0, p) || write(p[1], source, n) != n)
		return -1000;
	r = recv(p[0], b, n, MSG_DONTWAIT);
	close(p[0]), close(p[1]);
	return r;
}

// Structures: all of it, or EFAULT.
static long s_random(char *b, int n, char *got) { (void)got; return getrandom(b, n, 0); }
static long s_ioctl(char *b, int n, char *got)
{
	int p[2];
	long r;

	(void)got, (void)n;
	if (pipe(p))
		return -1000;
	r = ioctl(p[0], FIONREAD, b);	// 4 bytes
	close(p[0]), close(p[1]);
	return r;
}
static long s_sockopt(char *b, int n, char *got)
{
	int s = socket(AF_UNIX, SOCK_STREAM, 0);
	long r = syscall(SYS_setsockopt, s, SOL_SOCKET, SO_RCVTIMEO, b, 16);	// 16 bytes, that are read

	(void)got, (void)n;
	close(s);
	return r;
}
#ifndef SYS_fstat	// loongarch64 has none; the check runs on uml-inproc only
#define SYS_fstat (-1)
#endif
static long s_stat(char *b, int n, char *got) { (void)got, (void)n; return syscall(SYS_fstat, file, b); }	// not that of the C library, which writes to b itself
static long s_sleep(char *b, int n, char *got) { (void)got, (void)n; return syscall(SYS_nanosleep, b, NULL); }
static long s_cwd(char *b, int n, char *got) { (void)got; return syscall(SYS_getcwd, b, n); }

enum { TAKES, GIVES, WHOLE };
static const struct {
	const char *name;
	long (*call)(char *b, int n, char *got);
	int kind, need;	// WHOLE: the bytes that the call needs, 0: any answer
} calls[] = {
	{ "write", w_file, TAKES, 0 }, { "write in a page", w_middle, TAKES, 0 }, { "writev", w_vec, TAKES, 0 }, { "write to a pipe", w_pipe, TAKES, 0 },
	{ "sendmsg stream", w_stream, TAKES, 0 }, { "sendmsg datagram", w_dgram, TAKES, 0 }, { "io_uring write", w_ring, TAKES, 0 },
	{ "read", r_file, GIVES, 0 }, { "io_uring read", r_ring, GIVES, 0 }, { "read a pipe", r_pipe, GIVES, 0 }, { "recv", r_stream, GIVES, 0 },
	{ "getrandom", s_random, WHOLE, 0 }, { "ioctl", s_ioctl, WHOLE, 4 }, { "setsockopt", s_sockopt, WHOLE, 16 },
	{ "fstat", s_stat, WHOLE, sizeof(struct stat) }, { "nanosleep", s_sleep, WHOLE, 16 }, { "getcwd", s_cwd, WHOLE, 0 },
};
#define CALLS (int)(sizeof(calls) / sizeof(*calls))

static volatile int *at;	// K and N of the call that runs, for who kills it

static int one(int c)
{
	static char got[PG];
	int bad = 0, left = 0;

	for (int k = 0; k <= 17; k++)
		for (unsigned s = 0; s < sizeof(sizes) / sizeof(*sizes); s++) {
			int n = sizes[s], can = n < k ? n : k;
			char *b = edge - k;
			long r;

			at[0] = k, at[1] = n;
			memset(edge - 64, 0x77, 64), memset(got, 0, sizeof(got));
			for (int i = 0; i < k; i++)
				b[i] = calls[c].kind == TAKES ? (char)(i + 1) : 0;
			errno = 0;
			r = calls[c].call(b, n, got);
			if (r == -1002) {
				printf("podos-boot: badbuf: %s: not here\n", calls[c].name);
				return 0;
			}
			if (calls[c].kind == WHOLE) {
				if (calls[c].need && (k >= calls[c].need ? r < 0 : r != -1 || errno != EFAULT) && !bad++)
					printf("podos-boot: badbuf: %s: %d bytes can be used: the call gives %ld (%s)\n", calls[c].name, k, r, r < 0 ? strerror(errno) : "ok");
				continue;
			}
			if (n <= k ? r != n : !(r == -1 && errno == EFAULT) && !(r > 0 && r <= can))
				bad++;
			else if (r > 0 && !bytes_ok(calls[c].kind == TAKES ? got : b, r))
				bad++;
			for (int i = 1; i <= 64 - k; i++)
				bad += b[-i] != 0x77;
			left += n > k && r > 0 && r < can;	// allowed, but Linux on x86 takes all
			if (bad == 1)
				printf("podos-boot: badbuf: %s: of %d bytes %d can be used: the call gives %ld (%s)\n", calls[c].name, n, k, r, r < 0 ? strerror(errno) : "ok");
		}
	if (left)
		printf("podos-boot: badbuf: %s: %d calls took less than they could\n", calls[c].name, left);
	return bad != 0;
}

int badbuf_check(const char *dir)
{
	char *p = mmap(NULL, 3 * PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	int failed = 0, st;

	where = dir;
	at = mmap(NULL, PG, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	if (p == MAP_FAILED || at == MAP_FAILED || mprotect(p + PG, 2 * PG, PROT_NONE))
		return 1;
	edge = p + PG;
	for (int i = 0; i < PG; i++)
		source[i] = (char)(i + 1);
	for (int c = 0; c < CALLS; c++) {
		int ms = 0, killed = 0;
		pid_t k;

		fflush(stdout);
		k = fork();
		if (k == 0) {
			st = files() ? 2 : one(c);
			fflush(stdout);
			_exit(st);
		}
		while (waitpid(k, &st, WNOHANG) == 0) {
			usleep(10000);
			ms += 10;
			if (ms == 10000) {
				printf("podos-boot: badbuf: %s: does not return: %d bytes, of which %d can be used\n", calls[c].name, at[1], at[0]);
				fflush(stdout);
				kill(k, SIGKILL);
				killed = 1;
			}
			if (ms == 20000) {
				printf("podos-boot: badbuf: %s: SIGKILL does not end it\n", calls[c].name);
				fflush(stdout);
				st = 1;
				break;
			}
		}
		if (killed && ms < 20000)
			printf("podos-boot: badbuf: %s: SIGKILL ends it after %d ms\n", calls[c].name, ms - 10000);
		if (WIFSIGNALED(st) && !killed)
			printf("podos-boot: badbuf: %s: ended by signal %d\n", calls[c].name, WTERMSIG(st));
		failed += st != 0;
	}
	printf("podos-boot: badbuf: %d of %d calls failed\n", failed, CALLS);
	munmap(p, 3 * PG);
	return failed != 0;
}

#ifdef ALONE	// the reference: zig cc -DALONE badbuf.c, on Linux itself
int main(int argc, char **argv) { return badbuf_check(argc > 1 ? argv[1] : "/tmp"); }
#endif
