// SPDX-License-Identifier: 0BSD
// Load through a pointer whose top byte is 0x2a (TBI0 on arm64 EL0).
#include <stdint.h>
#include <stdio.h>
int main(void)
{
	volatile int x = 42;
	volatile int *p = (volatile int *)((uintptr_t)&x | (0x2aUL << 56));
	printf("tbi-ok %d\n", *p);
	return 0;
}
