// SPDX-License-Identifier: 0BSD
// 9p negative-dentry lag: look up a missing name, ask the host to make it
// (the file "ready"), then poll for the name; print the time in ms.
#include <fcntl.h>
#include <stdio.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e3 + t.tv_nsec / 1e6; }
int main(int argc, char **argv)
{
	const char *dir = argc > 1 ? argv[1] : "/mnt/share";
	char x[256], r[256];
	struct stat st;
	snprintf(x, sizeof x, "%s/x", dir);
	snprintf(r, sizeof r, "%s/ready", dir);
	stat(x, &st); // caches a negative dentry
	close(open(r, O_CREAT | O_WRONLY, 0644));
	double t0 = now();
	while (stat(x, &st) != 0) {
		if (now() - t0 > 5000) { printf("lag-timeout\n"); return 1; }
	}
	printf("lag-ms %.1f\n", now() - t0);
	return 0;
}
