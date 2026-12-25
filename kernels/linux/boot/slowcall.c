// SPDX-License-Identifier: 0BSD
// slowcall LOG RULE... -- PROGRAM ARG...: run a program of the host whose system
// calls take longer or fail (ubdsync.sh). Unlike strace it goes together with
// ptrace mode: the filter is seccomp, and threads of this process answer.
//   CALL:delay=MS       the call starts MS later
//   CALL:hold=MS@N      the N-th one (from 1) starts MS later, and no signal ends that
//                       wait: a host that holds a call up (Linux 5.19)
//   CALL:error=NAME@N   the N-th one (from 1) is not made and gives this error
//   CALL:log            nothing but the line in LOG
// CALL: fdatasync, sync_file_range, pwrite64, fallocate. LOG gets a line "go CALL A0 A1 A2 A3"
// when a call comes and "do CALL ..." when it goes on, in their true order.
// Exit code: that of the program (128 + signal), 77: the host cannot do this.
#include <errno.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <pthread.h>
#include <signal.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static struct rule {
	const char *name;
	int nr, used, delay, error, at, seen;
} rules[] = {
	{"fdatasync", SYS_fdatasync, 0, 0, 0, 0, 0},
	{"sync_file_range", SYS_sync_file_range, 0, 0, 0, 0, 0},
	{"pwrite64", SYS_pwrite64, 0, 0, 0, 0, 0},
	{"fallocate", SYS_fallocate, 0, 0, 0, 0, 0},
};
#define RULES (sizeof(rules) / sizeof(rules[0]))

static const struct {
	const char *name;
	int nr;
} errors[] = {{"EIO", EIO}, {"ENODATA", ENODATA}, {"ENOSPC", ENOSPC}, {"ENOSYS", ENOSYS}};

#ifndef SECCOMP_FILTER_FLAG_WAIT_KILLABLE_RECV
#define SECCOMP_FILTER_FLAG_WAIT_KILLABLE_RECV (1UL << 5)
#endif
static unsigned long hold;	// a flag of the filter

static int listener;
static FILE *log_file;

static void *serve(void *arg)
{
	(void)arg;
	for (;;) {
		struct seccomp_notif q = {0};
		struct seccomp_notif_resp a = {0};
		struct rule *r = rules;
		int now;
		unsigned long long *v = (unsigned long long *)q.data.args;

		if (ioctl(listener, SECCOMP_IOCTL_NOTIF_RECV, &q)) {
			if (errno == EINTR || errno == ENOENT)
				continue;
			return NULL;
		}
		while (r->nr != q.data.nr)
			r++;
		fprintf(log_file, "go %s %llu %llu %llu %llu\n", r->name, v[0], v[1], v[2], v[3]);
		a.id = q.id;
		now = !r->at || __atomic_add_fetch(&r->seen, 1, __ATOMIC_SEQ_CST) == r->at;
		if (r->error && now) {
			a.error = -r->error;
		} else {
			a.flags = SECCOMP_USER_NOTIF_FLAG_CONTINUE;
			if (r->delay && now)
				nanosleep(&(struct timespec){r->delay / 1000, r->delay % 1000 * 1000000L}, NULL);
			fprintf(log_file, "do %s %llu %llu %llu %llu\n", r->name, v[0], v[1], v[2], v[3]);
		}
		ioctl(listener, SECCOMP_IOCTL_NOTIF_SEND, &a);
	}
}

static int parse(char *s)
{
	char *what = strchr(s, ':'), *at;

	if (!what)
		return -1;
	*what++ = 0;
	for (struct rule *r = rules; r < rules + RULES; r++) {
		if (strcmp(r->name, s))
			continue;
		r->used = 1;
		if (!strcmp(what, "log"))
			return 0;
		if (sscanf(what, "delay=%d", &r->delay) == 1)
			return 0;
		if (sscanf(what, "hold=%d@%d", &r->delay, &r->at) == 2 && (hold = SECCOMP_FILTER_FLAG_WAIT_KILLABLE_RECV))
			return 0;
		at = strchr(what, '@');
		if (strncmp(what, "error=", 6) || !at)
			return -1;
		*at = 0;
		r->at = atoi(at + 1);
		for (size_t i = 0; i < sizeof(errors) / sizeof(errors[0]); i++)
			if (!strcmp(errors[i].name, what + 6))
				r->error = errors[i].nr;
		return r->error && r->at > 0 ? 0 : -1;
	}
	return -1;
}

// The filter: ask us for the calls of the rules. Its file goes to the parent.
static int start_filter(int sock)
{
	struct sock_filter f[4 + RULES * 2];
	struct sock_fprog prog = {0, f};
	int n = 0, fd;
	char c[CMSG_SPACE(sizeof(int))] = {0}, b = 0;
	struct iovec io = {&b, 1};
	struct msghdr m = {.msg_iov = &io, .msg_iovlen = 1, .msg_control = c, .msg_controllen = sizeof(c)};
	struct cmsghdr *h = CMSG_FIRSTHDR(&m);

	f[n++] = (struct sock_filter)BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, nr));
	for (struct rule *r = rules; r < rules + RULES; r++)
		if (r->used) {
			f[n++] = (struct sock_filter)BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, r->nr, 0, 1);
			f[n++] = (struct sock_filter)BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_USER_NOTIF);
		}
	f[n++] = (struct sock_filter)BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW);
	prog.len = n;
	if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0))
		return -1;
	fd = syscall(SYS_seccomp, SECCOMP_SET_MODE_FILTER, SECCOMP_FILTER_FLAG_NEW_LISTENER | hold, &prog);
	if (fd < 0)
		return -1;
	h->cmsg_level = SOL_SOCKET;
	h->cmsg_type = SCM_RIGHTS;
	h->cmsg_len = CMSG_LEN(sizeof(int));
	memcpy(CMSG_DATA(h), &fd, sizeof(int));
	if (sendmsg(sock, &m, 0) != 1)
		return -1;
	close(fd);
	return 0;
}

int main(int argc, char **argv)
{
	char c[CMSG_SPACE(sizeof(int))] = {0}, b;
	struct iovec io = {&b, 1};
	struct msghdr m = {.msg_iov = &io, .msg_iovlen = 1, .msg_control = c, .msg_controllen = sizeof(c)};
	int i, pair[2], status;
	pthread_t t;
	pid_t p;

	for (i = 2; i < argc && strcmp(argv[i], "--"); i++)
		if (parse(argv[i])) {
			fprintf(stderr, "slowcall: bad rule: %s\n", argv[i]);
			return 64;
		}
	if (argc < 5 || i + 1 >= argc) {
		fprintf(stderr, "usage: slowcall LOG RULE... -- PROGRAM ARG...\n");
		return 64;
	}
	log_file = fopen(argv[1], "we");
	if (!log_file || socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, pair)) {
		perror("slowcall");
		return 1;
	}
	setvbuf(log_file, NULL, _IOLBF, 0);
	p = fork();
	if (p == 0) {
		prctl(PR_SET_PDEATHSIG, SIGKILL);
		if (start_filter(pair[1])) {
			fprintf(stderr, "slowcall: no seccomp notifications on this host: %s\n", strerror(errno));
			_exit(77);
		}
		execvp(argv[i + 1], argv + i + 1);
		perror(argv[i + 1]);
		_exit(127);
	}
	close(pair[1]);
	if (p > 0 && recvmsg(pair[0], &m, MSG_CMSG_CLOEXEC) == 1 && CMSG_FIRSTHDR(&m)) {
		memcpy(&listener, CMSG_DATA(CMSG_FIRSTHDR(&m)), sizeof(int));
		// Each call that waits has a thread.
		for (i = 0; i < 16; i++)
			if (pthread_create(&t, NULL, serve, NULL))
				return 1;
	}
	while (waitpid(p, &status, 0) < 0)
		if (errno != EINTR)
			return 1;
	return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
}
