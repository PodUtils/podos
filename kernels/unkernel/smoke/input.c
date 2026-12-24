// SPDX-License-Identifier: 0BSD
// What a program of the guest gets from input devices (sdk.mjs):
//   input wheel   open the pointer of the host that has small steps of the
//                 wheel, and print the events until none comes for 2 s
//   input touch   make a touch screen with two fingers through uhid, touch it
//                 at two points, and print the events
// Lines: "open NAME", then "TYPE CODE VALUE" for each event but SYN.
// Exit codes: 0 done, 1 no such device, 64 usage.
#include <dirent.h>
#include <fcntl.h>
#include <linux/input.h>
#include <linux/uhid.h>
#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

static int has(const unsigned char *bits, int n) { return bits[n / 8] >> (n % 8) & 1; }

// The event device with the relative axis `rel`, or with the name `name`.
static int find(int rel, const char *name)
{
	for (int i = 0; i < 32; i++) {
		unsigned char bits[REL_MAX / 8 + 1] = { 0 };
		char path[64], text[128] = "";
		snprintf(path, sizeof(path), "/dev/input/event%d", i);
		int fd = open(path, O_RDONLY | O_NONBLOCK);
		if (fd < 0)
			continue;
		ioctl(fd, EVIOCGBIT(EV_REL, sizeof(bits)), bits);
		ioctl(fd, EVIOCGNAME(sizeof(text)), text);
		if (name ? !strcmp(text, name) : has(bits, rel)) {
			printf("open %s\n", text);
			fflush(stdout);
			return fd;
		}
		close(fd);
	}
	return -1;
}

static void show(int fd, int first_ms)
{
	struct pollfd p = { .fd = fd, .events = POLLIN };
	struct input_event e;
	int wait = first_ms;

	while (poll(&p, 1, wait) > 0) {
		while (read(fd, &e, sizeof(e)) == sizeof(e))
			if (e.type != EV_SYN)
				printf("%d %d %d\n", e.type, e.code, e.value);
		fflush(stdout);
		wait = 2000;
	}
}

#define FINGER 0x09, 0x22, 0xa1, 0x02, 0x09, 0x42, 0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x01, 0x81, 0x02, 0x95, 0x07, 0x81, 0x03, \
	0x09, 0x51, 0x25, 0x7f, 0x75, 0x08, 0x95, 0x01, 0x81, 0x02, 0x05, 0x01, 0x26, 0xff, 0x0f, 0x75, 0x10, 0x09, 0x30, 0x81, 0x02, \
	0x09, 0x31, 0x81, 0x02, 0x05, 0x0d, 0xc0
static const unsigned char screen[] = { 0x05, 0x0d, 0x09, 0x04, 0xa1, 0x01, FINGER, FINGER, 0x09, 0x54, 0x25, 0x02, 0x75, 0x08, 0x95, 0x01, 0x81, 0x02, 0xc0 };

static int touch(void)
{
	static struct uhid_event ev;
	int u = open("/dev/uhid", O_RDWR | O_NONBLOCK), fd = -1;

	if (u < 0)
		return 1;
	ev.type = UHID_CREATE2;
	strcpy((char *)ev.u.create2.name, "podos touch");
	memcpy(ev.u.create2.rd_data, screen, sizeof(screen));
	ev.u.create2.rd_size = sizeof(screen);
	ev.u.create2.bus = BUS_USB;
	ev.u.create2.vendor = 0x1209;
	ev.u.create2.product = 0x0001;
	if (write(u, &ev, sizeof(ev)) < 0)
		return 1;
	for (int i = 0; i < 100 && fd < 0; i++) {
		usleep(50000);
		fd = find(0, "podos touch");
	}
	if (fd < 0)
		return 1;
	// Two fingers at (1000, 2000) and (3000, 500), then none.
	static const unsigned char down[] = { 1, 1, 1000 & 255, 1000 >> 8, 2000 & 255, 2000 >> 8, 1, 2, 3000 & 255, 3000 >> 8, 500 & 255, 500 >> 8, 2 };
	memset(&ev, 0, sizeof(ev));
	ev.type = UHID_INPUT2;
	ev.u.input2.size = sizeof(down);
	memcpy(ev.u.input2.data, down, sizeof(down));
	if (write(u, &ev, sizeof(ev)) < 0)
		return 1;
	show(fd, 5000);
	return 0;
}

int main(int argc, char **argv)
{
	if (argc == 2 && !strcmp(argv[1], "touch"))
		return touch();
	if (argc != 2 || strcmp(argv[1], "wheel"))
		return 64;
	int fd = find(REL_WHEEL_HI_RES, NULL);
	if (fd < 0)
		return 1;
	show(fd, 20000);
	return 0;
}
