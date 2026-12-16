// SPDX-License-Identifier: 0BSD
// A normal mmap read of a read-only FUSE file. The page fault must wait
// for the server to supply the page, then return its bytes to the reader.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/fuse.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/uio.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define MOUNT "/fusemap"
enum { FILE_NODE = 2, FILE_BYTES = 4096 };

static unsigned char pattern(size_t i)
{
	return (unsigned char)(1 + (i * 17) % 251);
}

static int read_mapping(void)
{
	int r = 0, f = open(MOUNT "/data", O_RDONLY | O_CLOEXEC);
	const unsigned char *p;

	if (f < 0)
		return 1;
	p = mmap(NULL, FILE_BYTES, PROT_READ, MAP_PRIVATE, f, 0);
	close(f);
	if (p == MAP_FAILED)
		return 1;
	for (size_t i = 0; i < FILE_BYTES; i++)
		if (p[i] != pattern(i)) {
			r = 1;
			break;
		}
	munmap((void *)p, FILE_BYTES);
	return r;
}

static struct fuse_attr attrs(uint64_t node)
{
	return (struct fuse_attr){.ino = node, .mode = node == FUSE_ROOT_ID ? S_IFDIR | 0555 : S_IFREG | 0444,
				  .nlink = node == FUSE_ROOT_ID ? 2 : 1, .size = node == FILE_NODE ? FILE_BYTES : 0};
}

static int answer(int fd, const struct fuse_in_header *in, int err, const void *data, size_t size)
{
	struct fuse_out_header h = {.len = sizeof(h) + size, .error = -err, .unique = in->unique};
	struct iovec v[] = {{&h, sizeof(h)}, {(void *)data, size}};
	return writev(fd, v, size ? 2 : 1) == (ssize_t)h.len ? 0 : -1;
}

static int serve(int fd, unsigned *reads)
{
	union { struct fuse_in_header in; unsigned char bytes[16384]; } b;
	ssize_t n = read(fd, &b, sizeof(b));
	struct fuse_in_header *in = &b.in;
	const unsigned char *args = b.bytes + sizeof(*in);
	size_t body;

	if (n < 0 && (errno == EINTR || errno == EAGAIN))
		return 0;
	if (n < (ssize_t)sizeof(*in) || in->len != n)
		return -1;
	body = in->len - sizeof(*in);
	switch (in->opcode) {
	case FUSE_INIT: {
		// 7.31 supports the operations of this small read-only server.
		struct fuse_init_out o = {.major = 7, .minor = 31, .max_write = FILE_BYTES, .time_gran = 1};
		return answer(fd, in, 0, &o, sizeof(o));
	}
	case FUSE_GETATTR: {
		struct fuse_attr_out o = {.attr_valid = 1, .attr = attrs(in->nodeid)};
		return answer(fd, in, 0, &o, sizeof(o));
	}
	case FUSE_LOOKUP: {
		struct fuse_entry_out o = {.nodeid = FILE_NODE, .generation = 1, .entry_valid = 1,
					   .attr_valid = 1, .attr = attrs(FILE_NODE)};
		if (in->nodeid != FUSE_ROOT_ID || body != sizeof("data") || memcmp(args, "data", body) != 0)
			return answer(fd, in, ENOENT, NULL, 0);
		return answer(fd, in, 0, &o, sizeof(o));
	}
	case FUSE_OPEN: {
		struct fuse_open_out o = {.fh = 1};
		return answer(fd, in, 0, &o, sizeof(o));
	}
	case FUSE_READ: {
		struct fuse_read_in r;
		unsigned char data[FILE_BYTES];
		size_t len = 0;

		if (body < sizeof(r) || in->nodeid != FILE_NODE)
			return -1;
		memcpy(&r, args, sizeof(r));
		if (r.offset < FILE_BYTES) {
			len = FILE_BYTES - r.offset;
			if (len > r.size)
				len = r.size;
			for (size_t i = 0; i < len; i++)
				data[i] = pattern(r.offset + i);
			// Let the fault sleep on the FUSE request before the reply.
			struct timespec delay = {.tv_nsec = 20000000};
			while (nanosleep(&delay, &delay) != 0 && errno == EINTR) {}
			(*reads)++;
		}
		return answer(fd, in, 0, data, len);
	}
	case FUSE_RELEASE:
	case FUSE_FLUSH:
		return answer(fd, in, 0, NULL, 0);
	case FUSE_FORGET:
	case FUSE_BATCH_FORGET:
		return 0;
	default:
		return answer(fd, in, ENOSYS, NULL, 0);
	}
}

static long long now_ms(void)
{
	struct timespec ts;
	return clock_gettime(CLOCK_MONOTONIC, &ts) == 0 ? ts.tv_sec * 1000LL + ts.tv_nsec / 1000000 : -1;
}

int fusemap_check(void)
{
	char opts[96];
	unsigned reads = 0;
	int fd, st, bad = 1;
	pid_t reader;
	long long start, now;
	struct pollfd pollfd;

	mkdir("/dev", 0755);
	mount("devtmpfs", "/dev", "devtmpfs", 0, NULL);
	mkdir(MOUNT, 0755);
	fd = open("/dev/fuse", O_RDWR | O_NONBLOCK | O_CLOEXEC);
	if (fd < 0) {
		perror("podos-boot: fusemap: /dev/fuse");
		return 1;
	}
	snprintf(opts, sizeof(opts), "fd=%d,rootmode=40000,user_id=0,group_id=0", fd);
	if (mount("podos-fusemap", MOUNT, "fuse", MS_RDONLY | MS_NODEV | MS_NOSUID, opts) != 0) {
		perror("podos-boot: fusemap: mount");
		close(fd);
		return 1;
	}
	reader = fork();
	if (reader == 0) {
		close(fd);
		_exit(read_mapping());
	}
	start = now_ms();
	pollfd = (struct pollfd){.fd = fd, .events = POLLIN};
	while (reader > 0 && start >= 0 && (now = now_ms()) >= start && now - start < 10000) {
		pid_t done = waitpid(reader, &st, WNOHANG);
		if (done == reader) {
			reader = -1;
			bad = !WIFEXITED(st) || WEXITSTATUS(st) != 0 || reads == 0;
			break;
		}
		if (done < 0 && errno != EINTR) {
			if (errno == ECHILD)
				reader = -1;
			break;
		}
		int p = poll(&pollfd, 1, 25);
		if ((p < 0 && errno != EINTR) || (p > 0 && (!(pollfd.revents & POLLIN) || serve(fd, &reads) != 0)))
			break;
	}
	// Closing the server FD aborts an outstanding request on an error.
	close(fd);
	if (reader > 0) {
		kill(reader, SIGKILL);
		while (waitpid(reader, NULL, 0) < 0 && errno == EINTR) {}
	}
	if (umount2(MOUNT, MNT_DETACH) != 0)
		bad = 1;
	printf("podos-boot: fusemap: delayed READ requests: %u; %d mapped bytes %s\n", reads, FILE_BYTES,
	       bad ? "not verified" : "verified");
	return bad;
}
