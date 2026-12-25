// SPDX-License-Identifier: 0BSD
// sigorder ORDER N: does a host put an event into the epoll FD before it sends
// SIGIO? UML needs that (patch linux-7.4/0126): the handler of the signal asks the
// epoll FD once, and no second signal comes. A thread writes N times to a socket.
// ORDER signal asks for the signal first and then for the epoll FD, epoll the other
// way round. Linux loses nothing in both. gVisor tells its listeners in the order in
// which they came: "signal" loses some of a million, "epoll" none.
// Exit codes: 0 nothing lost, 1 lost, 64 usage.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

static int ep, sock[2];
static long rings, lost;
static volatile long seen;
static volatile int done;

static void handler(int sig)
{
	struct epoll_event e[4];
	int old = errno;
	char b[16];

	(void)sig;
	while (epoll_wait(ep, e, 4, 0) > 0) {
		while (read(sock[0], b, sizeof(b)) > 0)
			;
		__atomic_add_fetch(&seen, 1, __ATOMIC_SEQ_CST);
	}
	errno = old;
}

static double now(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec + t.tv_nsec / 1e9;
}

static void *writer(void *arg)
{
	sigset_t all;

	(void)arg;
	sigfillset(&all);
	pthread_sigmask(SIG_BLOCK, &all, NULL);
	for (long i = 0; i < rings; i++) {
		long before = seen;
		double t = now();

		if (write(sock[1], "", 1) != 1)
			exit(2);
		while (seen == before)
			if (now() - t > 0.2) {
				lost++;
				kill(getpid(), SIGIO);	// another signal shows the event
				while (seen == before)
					;
				break;
			}
		for (volatile int k = 0; k < i * 7919 % 3000; k++)
			;
	}
	done = 1;
	return NULL;
}

int main(int argc, char **argv)
{
	struct sigaction s = {.sa_handler = handler, .sa_flags = SA_RESTART};
	struct epoll_event e = {.events = EPOLLIN | EPOLLET};
	int first;
	pthread_t t;

	if (argc != 3 || (strcmp(argv[1], "signal") && strcmp(argv[1], "epoll")) || (rings = atol(argv[2])) < 1) {
		fprintf(stderr, "usage: sigorder signal|epoll N\n");
		return 64;
	}
	first = !strcmp(argv[1], "signal");
	sigaction(SIGIO, &s, NULL);
	ep = epoll_create1(EPOLL_CLOEXEC);
	if (ep < 0 || socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, sock))
		return 2;
	for (int i = 0; i < 2; i++)
		if ((i == 0) == first) {
			fcntl(sock[0], F_SETFL, O_ASYNC | O_NONBLOCK);
			fcntl(sock[0], F_SETSIG, SIGIO);
			fcntl(sock[0], F_SETOWN, getpid());
		} else {
			epoll_ctl(ep, EPOLL_CTL_ADD, sock[0], &e);
		}
	if (pthread_create(&t, NULL, writer, NULL))
		return 2;
	while (!done)
		;
	printf("sigorder: %s first: %ld of %ld events had no signal after them\n", argv[1], lost, rings);
	return lost != 0;
}
