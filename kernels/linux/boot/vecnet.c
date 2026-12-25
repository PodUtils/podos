// SPDX-License-Identifier: 0BSD
// "vecnet IF PEER" of the UML boot check (init.c, T-110): the faults of the
// vector network driver that patch linux-7.4/0011 fixes. IF is up and has
// its address (the "net" check before this one).
//  - The statistics of an interface that is down (ETHTOOL_GSTATS): the
//    driver took a lock in a queue that it had freed.
//  - After two times down and up the peer still answers.
//  - A burst: the peer (uml-net.py) sends 400 replies for one request with
//    the id 0x5442, more than the driver takes in one poll. The kernel log
//    must have no "Budget exhausted" (check.sh).
//  - The statistics while such bursts come (patch 0123): the driver took a lock
//    that the interrupt of a packet wants too, and the CPU waited for itself.
//  - The peer goes and comes back (patch 0127): vecpeer.c.
#include <arpa/inet.h>
#include <errno.h>
#include <linux/ethtool.h>
#include <linux/sockios.h>
#include <net/if.h>
#include <netinet/ip.h>
#include <netinet/ip_icmp.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define BURST 400

static int ifreq_do(int s, const char *ifname, unsigned long op, struct ifreq *r)
{
	snprintf(r->ifr_name, IFNAMSIZ, "%s", ifname);
	return ioctl(s, op, r);
}

int vecnet_set_up(int s, const char *ifname, int up)
{
	struct ifreq r = {0};

	if (ifreq_do(s, ifname, SIOCGIFFLAGS, &r) != 0)
		return -1;
	r.ifr_flags = up ? r.ifr_flags | IFF_UP : r.ifr_flags & ~IFF_UP;
	return ifreq_do(s, ifname, SIOCSIFFLAGS, &r);
}

// The number of statistics that the driver gives, or -1.
int vecnet_stats(int s, const char *ifname)
{
	struct ethtool_drvinfo info = {.cmd = ETHTOOL_GDRVINFO};
	struct ethtool_stats *st;
	struct ifreq r = {0};
	int n;

	r.ifr_data = (void *)&info;
	if (ifreq_do(s, ifname, SIOCETHTOOL, &r) != 0 || !(st = calloc(1, sizeof(*st) + info.n_stats * 8)))
		return -1;
	st->cmd = ETHTOOL_GSTATS;
	st->n_stats = info.n_stats;
	r.ifr_data = (void *)st;
	n = ifreq_do(s, ifname, SIOCETHTOOL, &r) == 0 ? (int)st->n_stats : -1;
	free(st);
	return n;
}

static unsigned short csum(const void *p, size_t n)
{
	const unsigned char *b = p;
	unsigned long sum = 0;

	for (; n > 1; n -= 2, b += 2)
		sum += b[0] << 8 | b[1];
	while (sum >> 16)
		sum = (sum & 0xffff) + (sum >> 16);
	return htons(~sum & 0xffff);
}

// Send one echo request with this id; the number of replies in 2 s, at most max.
// max 0: send it one time and wait for nothing.
int vecnet_echo(const char *peer, int id, int seq, int max)
{
	int s = socket(AF_INET, SOCK_RAW | SOCK_CLOEXEC, IPPROTO_ICMP), got = 0, big = 4 << 20;
	struct sockaddr_in to = {.sin_family = AF_INET};
	struct icmphdr h = {.type = ICMP_ECHO};
	struct pollfd p = {.fd = s, .events = POLLIN};
	char b[1600];

	if (s < 0 || inet_pton(AF_INET, peer, &to.sin_addr) != 1)
		return -1;
	setsockopt(s, SOL_SOCKET, SO_RCVBUFFORCE, &big, sizeof(big));
	h.un.echo.id = htons(id);
	h.un.echo.sequence = htons(seq);
	h.checksum = csum(&h, sizeof(h));
	for (int t = 0; t < (max ? 5 : 1) && !got; t++) {
		if (sendto(s, &h, sizeof(h), 0, (struct sockaddr *)&to, sizeof(to)) < 0)
			usleep(200000);
		while (got < max && poll(&p, 1, got ? 1000 : 400) > 0) {
			struct icmphdr *r = (struct icmphdr *)(b + 20);

			if (recv(s, b, sizeof(b), 0) >= 28 && r->type == ICMP_ECHOREPLY && ntohs(r->un.echo.id) == id)
				got++;
		}
	}
	close(s);
	return got;
}

int vecpeer_check(const char *ifname, const char *peer, int away);

int vecnet_check(const char *ifname, const char *peer)
{
	int s = socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0), n = 0, one, many, bursts = 0;
	time_t end;
	pid_t p;

	for (int i = 0; i < 2; i++) {
		if (vecnet_set_up(s, ifname, 0) != 0 || (n = vecnet_stats(s, ifname)) <= 0 || vecnet_set_up(s, ifname, 1) != 0) {
			printf("podos-boot: vecnet %s: down, statistics (%d), up: %s\n", ifname, n, strerror(errno));
			return 1;
		}
	}
	one = vecnet_echo(peer, 0x5441, 0, 1);
	many = vecnet_echo(peer, 0x5442, 0, BURST);
	p = fork();
	if (p == 0)
		while (vecnet_stats(s, ifname) == n)
			;
	for (end = time(NULL) + 4; p > 0 && time(NULL) < end; bursts++)
		if (vecnet_echo(peer, 0x5442, 0, BURST) < 1)
			break;
	n = p > 0 && waitpid(p, NULL, WNOHANG) == 0 ? n : -1;
	if (p > 0) {
		kill(p, SIGKILL);
		waitpid(p, NULL, 0);
	}
	printf("podos-boot: vecnet %s: %d statistics while down, %d reply after two times down and up, %d of %d in a burst, "
	       "%d bursts beside a reader of the statistics\n", ifname, n, one, many, BURST, bursts);
	close(s);
	if (one != 1 || many < BURST / 2 || n < 1 || bursts < 2)
		return 1;
	return vecpeer_check(ifname, peer, getenv("VECAWAY") ? atoi(getenv("VECAWAY")) : 0);
}
