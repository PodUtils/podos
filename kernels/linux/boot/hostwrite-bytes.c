// SPDX-License-Identifier: 0BSD
// The parts of hostwrite-init.c in which programs write until something happens on the
// host: a kill, a program that writes too, or one that reads (T-230).
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include "hostwrite.h"

enum { SLOT = 64, SLOTS = 8192 };
// Record n: "R%08d", then n * 7919 % 300 letters and a line end. hostwrite-user.py has the same.
static int record(char *b, int n)
{
	int len = sprintf(b, "R%08d", n), more = (long)n * 7919 % 300;

	memset(b + len, 'a' + n % 26, more);
	b[len + more] = '\n';
	return len + more + 1;
}

int log_until_killed(int through)
{
	char b[400];
	long size = 0;
	int fd, n, k;

	mkdir("/h/f", 0755);
	printf("hostwrite: begins\n");
	if (fork() == 0) {
		for (n = 0;; n++) {
			char tmp[32], name[32];

			sprintf(tmp, "/h/f/%d.new", n);
			sprintf(name, "/h/f/%d", n);
			fd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, 0644);
			for (k = n; k < n + n % 40 + 1; k++)
				if (write(fd, b, record(b, k)) < 0)
					_exit(1);
			if (rename(tmp, name) || close(fd))
				_exit(1);
			printf("ack file %d\n", n);
			usleep(2000);
		}
	}
	fd = open("/h/log", O_WRONLY | O_CREAT | O_APPEND, 0644);
	for (n = 0;; n++) {
		k = record(b, n);
		if (write(fd, b, k) != k)
			return 1;
		size += k;
		if (through) {
			printf("ack log %ld\n", size);
		} else if (n % 97 == 0) {
			if (n % 2) {
				if (fsync(fd))
					return 1;
			} else {
				if (close(fd))
					return 1;
				fd = open("/h/log", O_WRONLY | O_APPEND);
			}
			printf("ack log %ld\n", size);
		}
		if (n % 13 == 0)
			usleep(300);
	}
}

int held_until_killed(void)
{
	int fd = open("/h/held", O_WRONLY), n = 0;
	long next = 0, now;

	if (dprintf(fd, "%015d\n", n++) != 16)
		return 1;
	printf("hostwrite: begins\n");
	for (;;) {
		if (dprintf(fd, "%015d\n", n++) != 16)
			return 1;
		now = now_ms(CLOCK_MONOTONIC);
		if (now >= next) {
			printf("ack held %d %ld\n", n, now);
			next = now + 50;
		}
		usleep(1000);
	}
}

int both_sides(void)
{
	static uint64_t mine[SLOTS], b[SLOT / 8];
	long end = now_ms(CLOCK_MONOTONIC) + 6000, n = 0;
	int fd = open("/h/both", O_RDWR), i, k;

	if (fd < 0)
		return 1;
	srandom(230);
	printf("hostwrite: begins\n");
	while (now_ms(CLOCK_MONOTONIC) < end) {
		i = random() % (SLOTS / 2) * 2;
		if (random() % 8 == 0) {	// what this side wrote last, whatever the host does
			if (pread(fd, b, SLOT, (long)i * SLOT) != SLOT || b[0] != mine[i] || b[7] != mine[i]) {
				printf("hostwrite: both: slot %d has %lu, and this program wrote %lu\n", i, (long)b[0], (long)mine[i]);
				return 1;
			}
			continue;
		}
		mine[i] = ++n;
		for (k = 0; k < SLOT / 8; k++)
			b[k] = n;
		if (pwrite(fd, b, SLOT, (long)i * SLOT) != SLOT)
			return 1;
		if (n % 5000 == 0 && fsync(fd))
			return 1;
		if (n % 64 == 0)
			usleep(200);
	}
	if (close(fd))
		return 1;
	fd = open("/h/want", O_WRONLY | O_CREAT, 0644);
	if (write(fd, mine, sizeof(mine)) != sizeof(mine) || close(fd))
		return 1;
	printf("hostwrite: both: %ld writes\n", n);
	return 0;
}

int seen(void)
{
	int fd = open("/h/seen", O_WRONLY | O_CREAT | O_APPEND, 0644);

	for (int i = 0; i < 100; i++) {
		if (dprintf(fd, "%013ld\n", now_ms(CLOCK_REALTIME)) != 14)
			return 1;
		usleep(30000);
	}
	return 0;
}

int order(void)
{
	static char b[20000];
	long end = now_ms(CLOCK_MONOTONIC) + 4000, size = 0;
	int fd = open("/h/order", O_WRONLY | O_CREAT | O_APPEND, 0644), i, r;
	pid_t p[3];

	memset(b, 'x', sizeof(b));
	for (i = 0; i < 3; i++) {
		p[i] = fork();
		if (p[i] == 0)
			for (;;)
				if (fsync(fd))
					_exit(1);
	}
	while (now_ms(CLOCK_MONOTONIC) < end && size < 1L << 30) {
		r = write(fd, b, sizeof(b));
		if (r != sizeof(b))
			return 1;
		size += r;
	}
	for (i = 0; i < 3; i++) {
		kill(p[i], SIGKILL);
		waitpid(p[i], NULL, 0);
	}
	if (write(fd, "\n", 1) != 1)
		return 1;
	printf("hostwrite: order: %ld bytes\n", size);
	return close(fd);
}
