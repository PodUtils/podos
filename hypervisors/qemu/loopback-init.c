// SPDX-License-Identifier: 0BSD
// The /init of the host-loopback check (loopback-check.sh): it configures
// eth0 (10.0.2.15/24, gateway 10.0.2.2), connects to 10.0.2.2:PORT (the
// listener of the host on 127.0.0.1:PORT), then accepts connections on
// port 8080 (the hostfwd rule of the check: a control that the network
// works). It prints one result line for each step and powers off.
// The kernel gives podos_port=PORT of the command line as an environment
// variable. Built static.
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <net/if.h>
#include <net/route.h>
#include <netinet/in.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/reboot.h>
#include <sys/socket.h>
#include <unistd.h>

static void sin_of(struct sockaddr *sa, const char *ip, int port)
{
	struct sockaddr_in *s = (struct sockaddr_in *)sa;

	memset(s, 0, sizeof(*s));
	s->sin_family = AF_INET;
	s->sin_port = htons(port);
	inet_pton(AF_INET, ip, &s->sin_addr);
}

// eth0 up with 10.0.2.15/24 and the default route through 10.0.2.2.
static int net_up(void)
{
	struct ifreq ifr;
	struct rtentry rt;
	int fd = socket(AF_INET, SOCK_DGRAM, 0);

	if (fd < 0)
		return -1;
	memset(&ifr, 0, sizeof(ifr));
	strcpy(ifr.ifr_name, "eth0");
	sin_of(&ifr.ifr_addr, "10.0.2.15", 0);
	if (ioctl(fd, SIOCSIFADDR, &ifr) < 0)
		return -1;
	sin_of(&ifr.ifr_netmask, "255.255.255.0", 0);
	if (ioctl(fd, SIOCSIFNETMASK, &ifr) < 0)
		return -1;
	if (ioctl(fd, SIOCGIFFLAGS, &ifr) < 0)
		return -1;
	ifr.ifr_flags |= IFF_UP | IFF_RUNNING;
	if (ioctl(fd, SIOCSIFFLAGS, &ifr) < 0)
		return -1;
	memset(&rt, 0, sizeof(rt));
	sin_of(&rt.rt_dst, "0.0.0.0", 0);
	sin_of(&rt.rt_genmask, "0.0.0.0", 0);
	sin_of(&rt.rt_gateway, "10.0.2.2", 0);
	rt.rt_flags = RTF_UP | RTF_GATEWAY;
	rt.rt_dev = "eth0";
	if (ioctl(fd, SIOCADDRT, &rt) < 0)
		return -1;
	close(fd);
	return 0;
}

// Wait for EVENTS on FD for at most MS milliseconds: 0 when ready.
static int wait_fd(int fd, short events, int ms)
{
	struct pollfd p = {.fd = fd, .events = events};
	int r = poll(&p, 1, ms);

	if (r == 0)
		errno = ETIMEDOUT;
	return r == 1 ? 0 : -1;
}

// Connect to 10.0.2.2:PORT in 20 s at most and read the greeting of the
// host: 0 when the greeting comes.
static int try_connect(int port)
{
	struct sockaddr sa;
	char buf[64] = {0};
	int fd, err = 0;
	socklen_t len = sizeof(err);

	fd = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK, 0);
	if (fd < 0)
		return -1;
	sin_of(&sa, "10.0.2.2", port);
	if (connect(fd, &sa, sizeof(struct sockaddr_in)) < 0 && errno != EINPROGRESS)
		return -1;
	if (wait_fd(fd, POLLOUT, 20000) < 0)
		return -1;
	getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len);
	if (err) {
		errno = err;
		return -1;
	}
	if (wait_fd(fd, POLLIN, 10000) < 0 || read(fd, buf, sizeof(buf) - 1) <= 0)
		return -1;
	close(fd);
	if (strncmp(buf, "podos-host", 10)) {
		errno = EPROTO;
		return -1;
	}
	return 0;
}

// Accept connections on port 8080 for 120 s at most: send the greeting of
// the guest to each, until one answers "ack" (the host read the greeting).
// An earlier connection of the host can time out before the guest
// listens. 0 when a connection answers.
static int try_accept(void)
{
	struct sockaddr sa;
	char buf[16];
	int one = 1, fd, c, i, n;

	fd = socket(AF_INET, SOCK_STREAM, 0);
	if (fd < 0)
		return -1;
	setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
	sin_of(&sa, "0.0.0.0", 8080);
	if (bind(fd, &sa, sizeof(struct sockaddr_in)) < 0 || listen(fd, 4) < 0)
		return -1;
	for (i = 0; i < 24; i++) {
		if (wait_fd(fd, POLLIN, 5000) < 0)
			continue;
		c = accept(fd, NULL, NULL);
		if (c < 0)
			continue;
		n = -1;
		if (write(c, "podos-guest\n", 12) == 12 && wait_fd(c, POLLIN, 5000) == 0)
			n = read(c, buf, sizeof(buf));
		close(c);
		if (n >= 3 && !strncmp(buf, "ack", 3)) {
			close(fd);
			return 0;
		}
	}
	errno = ETIMEDOUT;
	return -1;
}

int main(void)
{
	const char *p = getenv("podos_port");
	int port = p ? atoi(p) : 0;

	if (port <= 0 || port > 65535)
		printf("podos-loopback: no podos_port= on the kernel command line\n");
	else if (net_up() < 0)
		printf("podos-loopback: eth0 setup fail: %s\n", strerror(errno));
	else {
		if (try_connect(port) == 0)
			printf("podos-loopback: connect 10.0.2.2:%d ok\n", port);
		else
			printf("podos-loopback: connect 10.0.2.2:%d fail: %s\n", port, strerror(errno));
		fflush(stdout);
		if (try_accept() == 0)
			printf("podos-loopback: accept 8080 ok\n");
		else
			printf("podos-loopback: accept 8080 fail: %s\n", strerror(errno));
	}
	printf("PODOS-LOOPBACK-DONE\n");
	fflush(stdout);
	sync();
	reboot(RB_POWER_OFF);
	return 1;
}
