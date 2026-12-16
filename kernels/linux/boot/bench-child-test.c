// SPDX-License-Identifier: 0BSD
// Native fixture for the child operation used in the guest benchmarks.
#include "bench.c"
#include <stdlib.h>
int main(int argc, char **argv)
{
	if (argc == 2 && strcmp(argv[1], "-exit") == 0)
		return getenv("PODOS_TEST_CHILD_FAIL") ? 1 : 0;
	unsetenv("PODOS_TEST_CHILD_FAIL");
	if (bench_child(NULL) || bench_child("/proc/self/exe"))
		return 1;
	// The child cannot exec this path, or exits with a nonzero status.
	if (bench_child("/dev/null/not-a-file") == 0)
		return 1;
	if (setenv("PODOS_TEST_CHILD_FAIL", "1", 1) || bench_child("/proc/self/exe") == 0)
		return 1;
	return 0;
}
