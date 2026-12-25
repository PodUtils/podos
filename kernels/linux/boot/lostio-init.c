// SPDX-License-Identifier: 0BSD
// The init of lostio.sh: requests over an interface that nothing else uses, while the
// peers of two more flood theirs, and a program writes to a hostfs share. The driver
// hears of a frame one time. When it does not, the reply lies in the socket of the host
// until the next frame comes. A host with no time for the guest can take seconds, too, but
// it comes back by itself. So after 15 s with no reply one more frame goes out, and a
// reply that comes at once with it had been there. The first such case ends the run.
// The run counts only when the share works and there were enough requests and writes.
#include <arpa/inet.h>
#include <fcntl.h>
#include <net/ethernet.h>
#include <net/if.h>
#include <netpacket/packet.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define TYPE 0x88b6	// lostio.py sends frames of this type back

static unsigned char mine[6];
static volatile long *writes;	// shared with the writer

static double now(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec + t.tv_nsec / 1e9;
}

static void ask(int s, unsigned n)
{
	unsigned char f[64] = {2, 0, 0, 0, 0, 1};

	memcpy(f + 6, mine, 6);
	f[12] = TYPE >> 8;
	f[13] = TYPE & 0xff;
	memcpy(f + 14, &n, sizeof(n));
	if (send(s, f, sizeof(f), 0) != sizeof(f))
		perror("lostio: send");
}

// 1 when the reply to N comes in MS ms.
static int reply(int s, unsigned n, int ms)
{
	double end = now() + ms / 1e3;
	unsigned char f[2048];
	unsigned got;

	for (;;) {
		struct pollfd p = {.fd = s, .events = POLLIN};
		int left = (int)((end - now()) * 1e3);

		if (left <= 0 || poll(&p, 1, left) <= 0)
			return 0;
		if (recv(s, f, sizeof(f), 0) < 18 || memcmp(f, mine, 6) != 0)
			continue;
		memcpy(&got, f + 14, sizeof(got));
		if (got == n)
			return 1;
	}
}

static void writer(void)
{
	static char b[4096];
	int f = open("/share/file", O_RDWR | O_CREAT, 0644);

	for (long n = 0; f >= 0; n++)
		if (pwrite(f, b, sizeof(b), n % 64 * 4096) != sizeof(b) || fsync(f) != 0)
			break;
		else
			*writes = n + 1;
	perror("lostio: the share");
	_exit(1);
}

int main(void)
{
	int s = socket(AF_INET, SOCK_DGRAM, 0), secs = atoi(getenv("lostio") ?: "25"), up = 0;
	struct sockaddr_ll a = {.sll_family = AF_PACKET, .sll_protocol = htons(TYPE)};
	long asked = 0;
	const char *end = "pass";
	unsigned n = 1;

	setvbuf(stdout, NULL, _IOLBF, 0);
	mkdir("/share", 0755);
	writes = mmap(NULL, sizeof(*writes), PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	if (writes == MAP_FAILED || mount("none", "/share", "hostfs", 0, "lostio") != 0) {
		perror("lostio: fail: the share");
		reboot(RB_POWER_OFF);
	}
	for (int i = 0; i < 3; i++) {
		struct ifreq r = {0};

		snprintf(r.ifr_name, sizeof(r.ifr_name), "vec%d", i);
		if (ioctl(s, SIOCGIFFLAGS, &r) == 0) {
			r.ifr_flags |= IFF_UP;
			up += ioctl(s, SIOCSIFFLAGS, &r) == 0;
		}
		if (i == 2 && ioctl(s, SIOCGIFHWADDR, &r) == 0)
			memcpy(mine, r.ifr_hwaddr.sa_data, 6);
	}
	a.sll_ifindex = if_nametoindex("vec2");
	s = socket(AF_PACKET, SOCK_RAW, htons(TYPE));
	if (up != 3 || s < 0 || bind(s, (void *)&a, sizeof(a)) != 0) {
		printf("lostio: fail: %d of 3 interfaces are up\n", up);
		reboot(RB_POWER_OFF);
	}
	signal(SIGCHLD, SIG_IGN);
	if (fork() == 0)
		writer();
	for (double stop = now() + secs; now() < stop; n += 2, asked++) {
		ask(s, n);
		if (reply(s, n, 15000))
			continue;
		ask(s, n + 1);
		end = reply(s, n, 1000) ? "fail: a reply was there for 15 s, and was seen with the next frame only"
					: "fail: a reply did not come in 16 s";
		break;
	}
	if (end[0] == 'p' && asked < 4L * secs)
		end = "fail: too few requests for a result";
	if (end[0] == 'p' && *writes < secs)
		end = "fail: too few writes to the share for a result";
	printf("lostio: %s (%ld requests, %ld writes)\n", end, asked, *writes);
	reboot(RB_POWER_OFF);
	return 1;
}
