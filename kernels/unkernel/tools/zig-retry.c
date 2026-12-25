// SPDX-License-Identifier: 0BSD
/*
 * Zig with a second try after one known fault of Zig 0.16.0 (T-219).
 *
 *   zig ARGUMENT...        (this program; ZIG_REAL is the path of zig, set at its build)
 *
 * Zig builds compiler_rt and the parts of a libc in threads of one process. Each
 * thread fills the target list of LLVM, and nothing locks it (initializeLLVMTarget in
 * codegen/llvm.zig and link/Lld.zig). Rarely, a thread that stops in the middle takes
 * the target of another one out of the list. Then the process finds no target and ends
 * with a fault, so the same command again is safe. A line on stderr says that it
 * happened. Each other fault ends at once. A command with "-" as an argument reads its
 * stdin, which is gone then: it gets no second try.
 *
 * It is a program because setup.sh of unkernel takes no script as $ZIG.
 * Exit codes: those of zig, 128 + N for a signal N, 127 when it does not start.
 */
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

#define NEEDLE "No available targets are compatible with triple"
#define KEEP (sizeof(NEEDLE) - 2)

static void put(const char *p, size_t n)
{
	while (n) {
		ssize_t w = write(2, p, n);

		if (w < 0 && errno == EINTR)
			continue;
		if (w <= 0)
			return;
		p += w;
		n -= w;
	}
}

/* Run zig and pass its stderr on; *lost says that the text of the fault was in it. */
static int run(char **argv, int *lost)
{
	char buf[KEEP + 4096 + 1];
	size_t have = 0;
	int fd[2], status;
	pid_t pid;

	if (pipe(fd) || (pid = fork()) < 0) {
		perror("zig-retry");
		return 127;
	}
	if (!pid) {
		dup2(fd[1], 2);
		close(fd[0]);
		if (fd[1] != 2)
			close(fd[1]);
		execv(ZIG_REAL, argv);
		perror(ZIG_REAL);
		_exit(127);
	}
	close(fd[1]);
	for (;;) {
		ssize_t n = read(fd[0], buf + have, 4096);

		if (n < 0 && errno == EINTR)
			continue;
		if (n <= 0)
			break;
		put(buf + have, n);
		have += n;
		/* The text can lie across two reads: keep the end. */
		if (memmem(buf, have, NEEDLE, sizeof(NEEDLE) - 1))
			*lost = 1;
		if (have > KEEP) {
			memmove(buf, buf + have - KEEP, KEEP);
			have = KEEP;
		}
	}
	close(fd[0]);
	while (waitpid(pid, &status, 0) < 0)
		if (errno != EINTR)
			return 127;
	return WIFSIGNALED(status) ? 128 + WTERMSIG(status) : WEXITSTATUS(status);
}

int main(int argc, char **argv)
{
	static char real[] = ZIG_REAL;
	int lost = 0, rc, i;

	argv[0] = real;
	rc = run(argv, &lost);
	if (!rc || !lost)
		return rc;
	for (i = 1; i < argc; i++)
		if (!strcmp(argv[i], "-"))
			return rc;
	fprintf(stderr, "zig-retry: Zig lost a target of LLVM (T-219), the second try of: zig");
	for (i = 1; i < argc; i++)
		fprintf(stderr, " %s", argv[i]);
	fputc('\n', stderr);
	return run(argv, &lost);
}
