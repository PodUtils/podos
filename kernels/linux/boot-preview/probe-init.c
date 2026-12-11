// SPDX-License-Identifier: 0BSD
// Private init for the boot-metadata probe. Never call reboot outside the guest.
#define _GNU_SOURCE
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <unistd.h>

static int line(const char *file, char *s, size_t n)
{
	FILE *f = fopen(file, "r");
	if (!f)
		return -1;
	int ok = fgets(s, n, f) && strchr(s, '\n');
	fclose(f);
	if (!ok)
		return -1;
	s[strcspn(s, "\n")] = '\0';
	return 0;
}

int main(void)
{
	char token[64], cpus[4096];
	if (getpid() != 1)
		return 1;
	setvbuf(stdout, NULL, _IONBF, 0);
	if (mount("sysfs", "/sys", "sysfs", MS_RDONLY, NULL) ||
	    line("/challenge", token, sizeof(token)) ||
	    line("/sys/devices/system/cpu/online", cpus, sizeof(cpus))) {
		puts("PODOS-PREVIEW-FAIL: no guest CPU observation");
		return 1;
	}
	printf("PODOS-PREVIEW-OK %s online=%s\n", token, cpus);
	reboot(RB_POWER_OFF);
	return 1;
}
