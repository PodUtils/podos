// SPDX-License-Identifier: 0BSD
// Print the user instructions that the CPU has retired since the boot: the
// virtual counter of kwemu counts them (upstream .agents/kernel.md).
#include <stdio.h>
int main(void)
{
	unsigned long n;
	__asm__ volatile("mrs %0, cntvct_el0" : "=r"(n));
	printf("%lu\n", n);
	return 0;
}
