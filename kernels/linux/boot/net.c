// SPDX-License-Identifier: 0BSD
// The network check of the boot check (init.c, check.sh): bring a network
// interface up with an IPv4 address, send ICMP echo requests to a peer,
// and wait for one echo reply. A UML guest runs it on each vector
// interface that check.sh gives (bess to a peer in uml-net.py, tap to
// the kernel of the host). One reply proves that the transport moves a
// frame in each direction.
#include <arpa/inet.h>
#include <errno.h>
#include <net/if.h>
#include <netinet/in.h>
#include <netinet/ip.h>
#include <netinet/ip_icmp.h>
#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

int net_check(const char *ifname, const char *cidr, const char *peer);

// set_addr: give IFNAME the address ADDR/PREFIX and set it up.
static int set_addr(const char *ifname, const char *addr, int prefix)
{
	struct ifreq r;
	struct sockaddr_in *sin = (struct sockaddr_in *)&r.ifr_addr;
	int s = socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0), rc = -1;

	if (s < 0)
		return -1;
	memset(&r, 0, sizeof(r));
	snprintf(r.ifr_name, IFNAMSIZ, "%s", ifname);
	sin->sin_family = AF_INET;
	if (inet_pton(AF_INET, addr, &sin->sin_addr) != 1 || ioctl(s, SIOCSIFADDR, &r) != 0)
		goto out;
	sin->sin_addr.s_addr = htonl(prefix ? ~0u << (32 - prefix) : 0);
	if (ioctl(s, SIOCSIFNETMASK, &r) != 0 || ioctl(s, SIOCGIFFLAGS, &r) != 0)
		goto out;
	r.ifr_flags |= IFF_UP | IFF_RUNNING;
	rc = ioctl(s, SIOCSIFFLAGS, &r);
out:
	close(s);
	return rc;
}

static unsigned short csum(const void *p, size_t n)
{
	const unsigned char *b = p;
	unsigned long sum = 0;

	for (; n > 1; n -= 2, b += 2)
		sum += (b[0] << 8) | b[1];
	if (n)
		sum += b[0] << 8;
	while (sum >> 16)
		sum = (sum & 0xffff) + (sum >> 16);
	return htons(~sum & 0xffff);
}

// net_check: 0 when PEER answers an ICMP echo request on IFNAME, which
// gets the address CIDR (A.B.C.D/N). Five requests, one each second.
int net_check(const char *ifname, const char *cidr, const char *peer)
{
	char addr[32], buf[1500];
	int prefix = 24, s, i, ok = 0;
	struct sockaddr_in to = {.sin_family = AF_INET};
	struct icmphdr req;
	const char *slash = strchr(cidr, '/');

	snprintf(addr, sizeof(addr), "%.*s", slash ? (int)(slash - cidr) : (int)strlen(cidr), cidr);
	if (slash)
		sscanf(slash + 1, "%d", &prefix);
	if (prefix < 0 || prefix > 32 || inet_pton(AF_INET, peer, &to.sin_addr) != 1) {
		printf("podos-boot: net %s: bad address %s or peer %s\n", ifname, cidr, peer);
		return 1;
	}
	if (set_addr(ifname, addr, prefix) != 0) {
		printf("podos-boot: net %s: cannot set %s up: %s\n", ifname, cidr, strerror(errno));
		return 1;
	}
	s = socket(AF_INET, SOCK_RAW | SOCK_CLOEXEC, IPPROTO_ICMP);
	if (s < 0 || setsockopt(s, SOL_SOCKET, SO_BINDTODEVICE, ifname, strlen(ifname) + 1) != 0) {
		printf("podos-boot: net %s: no ICMP socket: %s\n", ifname, strerror(errno));
		if (s >= 0)
			close(s);
		return 1;
	}
	for (i = 0; i < 5 && !ok; i++) {
		struct pollfd p = {.fd = s, .events = POLLIN};
		time_t end = time(NULL) + 1;

		memset(&req, 0, sizeof(req));
		req.type = ICMP_ECHO;
		req.un.echo.id = htons(0x5053);
		req.un.echo.sequence = htons(i);
		req.checksum = csum(&req, sizeof(req));
		if (sendto(s, &req, sizeof(req), 0, (struct sockaddr *)&to, sizeof(to)) < 0)
			printf("podos-boot: net %s: send: %s\n", ifname, strerror(errno));
		while (!ok && time(NULL) <= end && poll(&p, 1, 1000) > 0) {
			struct sockaddr_in from;
			socklen_t fl = sizeof(from);
			ssize_t n = recvfrom(s, buf, sizeof(buf), 0, (struct sockaddr *)&from, &fl);
			struct iphdr *ip = (struct iphdr *)buf;
			struct icmphdr *ic;

			if (n < (ssize_t)sizeof(*ip) || n < ip->ihl * 4 + (ssize_t)sizeof(*ic))
				continue;
			ic = (struct icmphdr *)(buf + ip->ihl * 4);
			ok = ic->type == ICMP_ECHOREPLY && ic->un.echo.id == req.un.echo.id &&
			     from.sin_addr.s_addr == to.sin_addr.s_addr;
		}
	}
	close(s);
	if (ok)
		printf("podos-boot: net %s: %s got an echo reply from %s\n", ifname, cidr, peer);
	else
		printf("podos-boot: net %s: no echo reply from %s\n", ifname, peer);
	return !ok;
}
