// SPDX-License-Identifier: 0BSD
// Programs that fork, for guard.c.
//
//   shell NAME N MB ADJ     a shell with 6 MiB that takes a page now and then. After "go" it starts N programs of MB MiB
//   server NAME N MB ADJ    a server with 100 MiB and N workers (no exec) that take MB MiB each, long before the test
//   herd NAME N MB          MB of memory and N children, which write to all of it in the same 5 s, 10 s after the start
//   reader NAME MB RATE     a child fills pipes of 1 MiB at RATE, and its parent holds the ends to read, and is slow
#define _GNU_SOURCE
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <unistd.h>
#include "guard.h"

// A shell: a session of its own, 6 MiB, that starts N programs (fork and exec), waits for them, and takes a page now and then
static void shell(const char *name, int me, long n, double mb)
{
	char w[2][32], nm[16];
	int st, i, k = 0;
	char *p = some(64);

	touch(p, 6, 0, 1);
	sh->done[me] = 1;
	while (!sh->kid[0])
		nap(0.05), p[(6 << 20) + (k++ << 12)] = 1;
	for (i = 0; i < n; i++) {
		if (fork())
			continue;
		snprintf(nm, sizeof(nm), "cc%d", i);
		snprintf(w[0], sizeof(w[0]), "%d", MOST - 1);
		snprintf(w[1], sizeof(w[1]), "%ld", (long)mb);
		execl("/init", "init", "take", nm, w[0], w[1], "20", NULL);
		_exit(1);
	}
	for (;; nap(0.05)) {
		if (k < 14000)
			p[(6 << 20) + (k++ << 12)] = 1;
		while ((i = waitpid(-1, &st, WNOHANG)) > 0)
			printf("guard: %s: a program of it has ended (%d)\n", name, st), fflush(stdout);
	}
}

// A server with N workers (no exec) that have MB MiB each of their own, taken slowly long before the host is short
static void server(const char *name, int me, long n, double mb)
{
	char *p = some(100);
	int st;

	touch(p, 100, 0, 1);
	if (!fork())
		for (;;)
			pause();
	nap(8);			// a mark with two of them
	for (long i = 0; i < n; i++)
		if (!fork()) {
			touch(some((long)mb), (long)mb, 100, 1);
			for (;;)
				pause();
		}
	nap(mb / 100 + 12);	// marks again
	sh->done[me] = 1;
	while (waitpid(-1, &st, 0) > 0)
		printf("guard: ended worker of %s (%d) at %.1f\n", name, st, now()), fflush(stdout);
	for (;;)
		pause();
}

// More children than the guard can ask in one look, and no single one of them takes much
static void herd(long n, long mb)
{
	double begin = now() + 10;
	char *p = some(mb);
	long made = 0;

	touch(p, mb, 0, 1);
	for (long i = 0; i < n; i++) {
		pid_t k = fork();

		if (!k) {
			nap(begin - now());
			nap((double)i / (double)n * 5.0 / (double)(mb * 16));	// not all at the same moment
			for (long j = 0; j < mb * 16; j++) {	// 64 KiB at a time
				memset(p + (j << 16), 2, 1 << 16);
				nap(5.0 / (double)(mb * 16));
			}
			for (;;)
				pause();
		}
		made += k > 0;
	}
	printf("guard: herd: %ld of %ld children, %.1f s before they write\n", made, n, begin - now());
	fflush(stdout);
}

// A daemon that reads what its child writes, but slowly: 1 MiB in each pipe. The child is WRITER
static void reader(long mb, double rate)
{
	static char buf[1 << 16];
	static int fds[8192][2];
	struct rlimit most = { 65536, 65536 };
	double t = now();
	int n;

	setrlimit(RLIMIT_NOFILE, &most);
	for (n = 0; n < mb; n++)
		if (pipe2(fds[n], O_NONBLOCK) || fcntl(fds[n][0], F_SETPIPE_SZ, 1 << 20) < 0)
			break;
	if (!fork()) {
		for (int i = 0; i < n; i++)
			close(fds[i][0]);
		signal(SIGPIPE, SIG_IGN);
		for (int i = 0; i < n; i++) {
			for (int k = 0; k < 16; k++)
				if (write(fds[i][1], buf, sizeof(buf)) < 0) {}
			nap(t + (double)(i + 1) / rate - now());
		}
		printf("guard: the writer has written all\n"), fflush(stdout);
		for (;;)
			pause();
	}
	for (int i = 0; i < n; i++)
		close(fds[i][1]);
}

// The two that have run an exec: they never return
void programs(char **argv)
{
	if (!strcmp(argv[1], "shell"))
		shell(argv[2], atoi(argv[3]), atol(argv[4]), atof(argv[5]));
	if (!strcmp(argv[1], "server"))
		server(argv[2], atoi(argv[3]), atol(argv[4]), atof(argv[5]));
}

int is_forks(const char *how)
{
	return !strcmp(how, "herd") || !strcmp(how, "reader");
}

void forks_of(const char *how, long x, double y)
{
	if (*how == 'h')
		herd(x, (long)y);
	else
		reader(x, y);
}
