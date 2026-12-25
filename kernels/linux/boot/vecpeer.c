// SPDX-License-Identifier: 0BSD
// The second part of "vecnet IF PEER" (vecnet.c, T-233): the program at the other
// end of the network socket of a UML guest goes and comes back. Patch
// linux-7.4/0127 connects again; before it the guest had no network until
// somebody set the interface down and up.
//
// An echo request with the id 0x5443 tells the peer (uml-net.py) what to do; the
// sequence number is KIND * 256 + SECONDS:
//  0  the peer ends. After SECONDS another one listens at the same path, with a
//     new inode. The guest sends nothing meanwhile: it finds the end by itself.
//  1  the peer closes the connection and still listens.
//  2  the peer reads nothing for a second while the guest sends, so the send queue
//     is full. Then as 0.
//  3  as 0, and then for SECONDS the peer closes each connection at once.
//  4  the peer reads nothing for SECONDS while the guest sends, and then goes on
//     (T-234, patch 0128). The driver set the bytes in flight to 0 with packets in
//     the queue, and the guest panicked in dql_completed() when they went out. The
//     kernel log has one line for the pause. The driver polled all the time, and
//     a guest with one CPU stood still until the peer read again: so a process
//     looks at the clock meanwhile (T-237, patch 0129). After it four processes send more than
//     the queue takes: the driver counted each packet that it dropped with no lock,
//     and bytes stayed in flight for ever. Meanwhile the peer sends echo requests
//     and a process reads the statistics: the reply to a request, for a full
//     queue, and the reader waited for the lock of each other. And no packet is
//     dropped: the driver stops its queue before it is full (T-235, patch 0129).
//  5  as 4, and the guest sets the interface down and up while the queue is full:
//     the packets that are thrown away do not stay in flight.
// In 0 to 3 the carrier goes and comes back, an echo request gets its reply, and
// the kernel log has one line for the end and one for the return.
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <linux/ethtool.h>
#include <linux/sockios.h>
#include <net/if.h>
#include <netinet/ip.h>
#include <netinet/ip_icmp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/klog.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

int vecnet_set_up(int s, const char *ifname, int up);
int vecnet_echo(const char *peer, int id, int seq, int max);
int vecnet_stats(int s, const char *ifname);

static const struct {
	int kind, seconds;
	const char *what;
} cases[] = {
	{4, 2, "reads nothing for 2 s"},
	{5, 2, "reads nothing while the interface goes down and up"},
	{0, 0, "ends and starts again"},
	{0, 3, "is away for 3 s"},
	{1, 0, "closes the connection"},
	{2, 2, "ends with a full send queue"},
	{3, 3, "closes each new connection for 3 s"},
};

#define SENDERS 4
#define LONG 3	// the case that VECAWAY=SECONDS on the command line of the kernel makes longer

static double now(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec + t.tv_nsec / 1e9;
}

static int carrier(const char *ifname)
{
	struct ethtool_value v = {.cmd = ETHTOOL_GLINK};
	struct ifreq r = {.ifr_data = (void *)&v};
	int s = socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0), e;

	snprintf(r.ifr_name, IFNAMSIZ, "%s", ifname);
	e = ioctl(s, SIOCETHTOOL, &r);
	close(s);
	return e == 0 ? (int)v.data : -1;
}

// The lines of the driver for IF in the kernel log: gone, back, a peer that does
// not read, all others.
static void lines(const char *ifname, int n[4])
{
	static char log[1 << 20];
	char mark[IFNAMSIZ + 24];
	int len = klogctl(3, log, sizeof(log) - 1);

	n[0] = n[1] = n[2] = n[3] = 0;
	log[len > 0 ? len : 0] = 0;
	snprintf(mark, sizeof(mark), " %s: ", ifname);
	for (char *l = strtok(log, "\n"); l; l = strtok(NULL, "\n"))
		if (strstr(l, "bess open") || (strstr(l, "uml-vector") && strstr(l, mark)))
			n[strstr(l, "the peer has gone") ? 0 : strstr(l, "the peer is back") ? 1 : strstr(l, "takes no packets") ? 2 : 3]++;
}

// Fill the send queue for a while: the peer does not read.
static void flood(const char *peer, double seconds, size_t size)
{
	int s = socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0), big = 8 << 20;
	struct sockaddr_in to = {.sin_family = AF_INET, .sin_port = htons(9)};
	static char b[1400];

	inet_pton(AF_INET, peer, &to.sin_addr);
	setsockopt(s, SOL_SOCKET, SO_SNDBUFFORCE, &big, sizeof(big));
	for (double end = now() + seconds; now() < end;)
		if (sendto(s, b, size, 0, (struct sockaddr *)&to, sizeof(to)) < 0)
			usleep(100);
	close(s);
}

// A value of the byte limits of the send queue; set it if v is not NULL. -1: an error.
static long limits(const char *ifname, const char *file, const char *v)
{
	char p[128], b[32] = "";
	int fd, n;

	snprintf(p, sizeof(p), "/sys/class/net/%s/queues/tx-0/byte_queue_limits/%s", ifname, file);
	fd = open(p, v ? O_RDWR | O_CLOEXEC : O_RDONLY | O_CLOEXEC);
	n = fd < 0 ? -1 : (int)pread(fd, b, sizeof(b) - 1, 0);
	if (v && n > 0 && write(fd, v, strlen(v)) < 0)
		n = -1;
	if (fd >= 0)
		close(fd);
	return n > 0 ? atol(b) : -1;
}

// The bytes that stay in flight after four processes have sent too much, or -1.
static long left_in_flight(const char *ifname, const char *peer)
{
	long old = limits(ifname, "limit_min", "100000000"), left = -1;
	char v[32];
	pid_t p[SENDERS], reader;
	int s = socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0);

	for (int i = 0; i < SENDERS; i++)
		if ((p[i] = fork()) == 0) {
			flood(peer, 4, i ? 60 : 1400);
			_exit(0);
		}
	if ((reader = fork()) == 0)
		while (vecnet_stats(s, ifname) > 0)
			;
	for (double end = now() + 4; now() < end; usleep(50000))
		vecnet_echo(peer, 0x5444, 0, 0);
	if (reader > 0) {
		kill(reader, SIGKILL);
		waitpid(reader, NULL, 0);
	}
	close(s);
	for (int i = 0; i < SENDERS; i++)
		if (p[i] > 0)
			waitpid(p[i], NULL, 0);
	for (int i = 0; i < 30 && left != 0; i++, usleep(100000))
		left = limits(ifname, "inflight", NULL);
	snprintf(v, sizeof(v), "%ld", old);
	return old < 0 || limits(ifname, "limit_min", v) < 0 ? -1 : left;
}

// A process that wakes each 10 ms: the longest time that it did not run comes
// through the pipe when that is closed at the other end.
static pid_t watch_clock(int *fd)
{
	int in[2], out[2];
	pid_t p;

	if (pipe2(in, O_CLOEXEC | O_NONBLOCK) != 0 || pipe2(out, O_CLOEXEC) != 0 || (p = fork()) < 0)
		return -1;
	if (p == 0) {
		double last = now(), most = 0, t;
		char c;

		close(in[1]);
		while (read(in[0], &c, 1) != 0) {
			usleep(10000);
			t = now();
			most = t - last > most ? t - last : most;
			last = t;
		}
		_exit(write(out[1], &most, sizeof(most)) != sizeof(most));
	}
	close(in[0]);
	close(out[1]);
	fd[0] = out[0];
	fd[1] = in[1];
	return p;
}

static long dropped(const char *ifname)
{
	char p[96], b[32] = "";
	int fd;

	snprintf(p, sizeof(p), "/sys/class/net/%s/statistics/tx_dropped", ifname);
	fd = open(p, O_RDONLY | O_CLOEXEC);
	if (fd < 0 || read(fd, b, sizeof(b) - 1) < 1)
		return -1;
	close(fd);
	return atol(b);
}

int vecpeer_check(const char *ifname, const char *peer, int away)
{
	int bad = 0;

	for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
		int kind = cases[i].kind, secs = away && i == LONG ? away : cases[i].seconds;
		int a[4], b[4], off = 0, reply = 0, on;
		int must = secs && (kind == 0 || kind == 2), n = kind < 4;
		double t, end, took;
		long left;

		long lost = dropped(ifname);
		double still = 0;
		int fd[2];
		pid_t w = kind == 4 ? watch_clock(fd) : 0;

		lines(ifname, a);
		vecnet_echo(peer, 0x5443, kind << 8 | secs, 0);
		t = now();
		if (kind == 2 || kind == 4)
			flood(peer, 2, 1400);
		if (kind == 5) {
			int s = socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0);

			flood(peer, 1, 1400);
			if (vecnet_set_up(s, ifname, 0) != 0 || vecnet_set_up(s, ifname, 1) != 0)
				printf("podos-boot: vecnet %s: down and up: %s\n", ifname, strerror(errno));
			close(s);
		}
		// It connects again at once when the peer listens: too fast to see
		for (end = now() + 2; must && now() < end && !off; usleep(2000))
			off = carrier(ifname) == 0;
		for (end = now() + secs + 6; now() < end && !reply;)
			reply = vecnet_echo(peer, 0x5441, 0, 1) == 1;
		took = now() - t;
		if (w > 0) {
			close(fd[1]);
			if (read(fd[0], &still, sizeof(still)) != sizeof(still))
				still = 99;
			close(fd[0]);
			waitpid(w, NULL, 0);
		}
		left = kind == 4 ? left_in_flight(ifname, peer) : kind == 5 ? limits(ifname, "inflight", NULL) : 0;
		if (left != 0) {
			printf("podos-boot: vecnet %s: %ld bytes stay in flight\n", ifname, left);
			bad = 1;
		}
		if (kind == 4) {
			lost = dropped(ifname) - lost;
			printf("podos-boot: vecnet %s: a process stood still for %.2f s at most, %ld packets dropped\n", ifname, still, lost);
			bad |= w < 0 || still > 1 || lost != 0;
		}
		sleep(2);
		on = carrier(ifname);
		lines(ifname, b);
		for (int k = 0; k < 4; k++)
			b[k] -= a[k];
		printf("podos-boot: vecnet %s: the peer %s: %s after %.1f s, carrier %s and %s, %d line gone, %d back, %d of a pause, %d other\n",
		       ifname, i == LONG && away ? "is away for long" : cases[i].what, reply ? "a reply" : "NO REPLY", took,
		       off ? "off" : must ? "NOT OFF" : "not seen off", on == 1 ? "on" : "NOT ON", b[0], b[1], b[2], b[3]);
		fflush(stdout);
		bad |= !reply || (must && !off) || on != 1 || b[0] != n || b[1] != n || (kind == 4 && b[2] != 1) || b[3] != 0;
		if (!reply)
			return 1;
	}
	return bad;
}
