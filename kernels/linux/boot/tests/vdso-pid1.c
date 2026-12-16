// SPDX-License-Identifier: 0BSD
// The init of the clock-only UML check. Do not run it as a host program.
#include <stdio.h>
#include <sys/reboot.h>
#include <unistd.h>

int vdso_check(void);

int main(void)
{
	if (getpid() != 1)
		return 2;
	setvbuf(stdout, NULL, _IONBF, 0);
	int bad = vdso_check();
	puts(bad ? "PODOS-CLOCK-FAIL" : "PODOS-CLOCK-PASS");
	reboot(RB_POWER_OFF);
	return 1;
}
