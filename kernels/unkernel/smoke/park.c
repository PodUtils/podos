// SPDX-License-Identifier: 0BSD
// Programs that a snapshot must not wait for (park.mjs): each stands still in
// its way, and after the word of the host it must go on as if nothing was.
//
//   park traced DIR   a tracer that holds one child at each kind of stop
//   park vfork DIR    a child of vfork() that has stopped before its end
//
// It makes DIR/ready when all stand still, waits for DIR/go, and prints
// "NAME ok" or "NAME bad: DETAIL" for each, then "end".
// Exit codes: 0 done, 64 usage.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/ptrace.h>
#include <sys/syscall.h>
#include <sys/uio.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define SYSTRAP (SIGTRAP | 0x80)
struct regs { unsigned long long x[31], sp, pc, pstate; };

static char dir[128];
static int feed[2]; // a pipe that the reading children wait for
static volatile sig_atomic_t handled;
static void on_signal(int s) { handled = s; }

static void nap(int ms) { nanosleep(&(struct timespec){ ms / 1000, ms % 1000 * 1000000L }, NULL); }

static long now_ms(void)
{
	struct timespec t;
	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static void meet(void)
{
	char p[160];
	snprintf(p, sizeof(p), "%s/ready", dir);
	close(open(p, O_CREAT | O_WRONLY, 0644));
	snprintf(p, sizeof(p), "%s/go", dir);
	while (access(p, F_OK))
		nap(50);
}

// ptrace() of a C library takes its last words as pointers.
static long trace(int request, pid_t c, long addr, void *data) { return ptrace(request, c, (void *)addr, data); }

static struct regs get(pid_t c)
{
	struct regs r = { 0 };
	struct iovec v = { &r, sizeof(r) };
	trace(PTRACE_GETREGSET, c, 1, &v);
	return r;
}
static void set(pid_t c, struct regs r)
{
	struct iovec v = { &r, sizeof(r) };
	trace(PTRACE_SETREGSET, c, 1, &v);
}

static void action(int s, int flags)
{
	struct sigaction a = { .sa_handler = on_signal, .sa_flags = flags };
	sigaction(s, &a, NULL);
}

// What the children do. Each ends with 40 when all was right.
static int child_write(void) { return syscall(SYS_getppid) == getppid() && syscall(SYS_write, feed[1], "", 0) == 0 ? 40 : 1; }
static int child_signal(void) { action(SIGUSR1, 0); raise(SIGUSR1); return handled == SIGUSR1 ? 40 : 2; }
static int child_dropped(void) { action(SIGUSR1, 0); raise(SIGUSR1); return handled ? 3 : 40; }
static int child_eintr(void)
{
	char b;
	action(SIGUSR1, 0);
	int n = read(feed[0], &b, 1);
	return n == -1 && errno == EINTR && handled == SIGUSR1 ? 40 : 4;
}
static int child_restart(void)
{
	char b = 0;
	action(SIGUSR1, SA_RESTART);
	return read(feed[0], &b, 1) == 1 && b == 'x' && handled == SIGUSR1 ? 40 : 5;
}
static int child_trap(void) { char b = 0; return read(feed[0], &b, 1) == 1 && b == 'x' ? 40 : 6; }
static int child_break(void) { __asm__ volatile("brk #0"); return 40; }
static int child_sleep(void)
{
	long at = now_ms();
	return nanosleep(&(struct timespec){ 3, 0 }, NULL) == 0 && now_ms() - at >= 2990 ? 40 : 7;
}

enum kind { ENTRY, EXIT, SIGNAL, DROPPED, EINTR_, RESTART, TRAP, BREAK, SLEEP, KINDS };
static const struct { const char *name; int (*run)(void); } kinds[KINDS] = {
	[ENTRY] = { "entry stop", child_write }, [EXIT] = { "exit stop", child_write },
	[SIGNAL] = { "signal", child_signal }, [DROPPED] = { "signal dropped", child_dropped },
	[EINTR_] = { "interrupted call", child_eintr }, [RESTART] = { "restarted call", child_restart },
	[TRAP] = { "interrupt", child_trap }, [BREAK] = { "breakpoint", child_break }, [SLEEP] = { "sleep", child_sleep },
};

static int stop_of(pid_t c)
{
	int st;
	if (waitpid(c, &st, 0) != c || !WIFSTOPPED(st))
		return -1;
	return st >> 8;
}
static int next(pid_t c, int request, long sig) { trace(request, c, 0, (void *)sig); return stop_of(c); }

// Run the child, which waits for the end of the pipe `start`, to its stop; the
// wait status of the stop.
static int hold(enum kind k, pid_t c, int start)
{
	int s;

	trace(PTRACE_SEIZE, c, 0, (void *)PTRACE_O_TRACESYSGOOD);
	trace(PTRACE_INTERRUPT, c, 0, 0);
	stop_of(c);
	close(start);
	if (k == ENTRY || k == EXIT) {
		for (int entry = 1; (s = next(c, PTRACE_SYSCALL, 0)) == SYSTRAP; entry = !entry)
			if (get(c).x[8] == SYS_getppid && entry == (k == ENTRY))
				return s;
		return -1;
	}
	if (k == SIGNAL || k == DROPPED || k == BREAK)
		return next(c, PTRACE_CONT, 0);
	trace(PTRACE_CONT, c, 0, 0);
	nap(300); // until it waits in its system call
	if (k == EINTR_ || k == RESTART)
		kill(c, SIGUSR1);
	else
		trace(PTRACE_INTERRUPT, c, 0, 0);
	return stop_of(c);
}

static void traced(void)
{
	pid_t c[KINDS];
	int held[KINDS], p[2];
	siginfo_t before[KINDS] = { 0 }, after;
	struct regs r[KINDS];
	long from = 0, on;

	for (int k = 0; k < KINDS; k++) {
		if (pipe(feed) || pipe(p))
			exit(1);
		fcntl(feed[1], F_SETFD, FD_CLOEXEC);
		c[k] = fork();
		if (!c[k]) {
			char b;
			close(p[1]);
			(void)!read(p[0], &b, 1); // until the tracer has it
			_exit(kinds[k].run());
		}
		close(p[0]);
		from = now_ms();
		held[k] = hold(k, c[k], p[1]);
		trace(PTRACE_GETSIGINFO, c[k], 0, &before[k]);
		r[k] = get(c[k]);
		if (k == EINTR_ || k == RESTART || k == TRAP)
			if (write(feed[1], "x", 1) != 1)
				exit(1);
	}
	meet();
	for (int k = 0; k < KINDS; k++) {
		int st = 0, sig = k == SIGNAL || k == EINTR_ || k == RESTART ? SIGUSR1 : 0;
		struct regs now = get(c[k]);
		memset(&after, 0, sizeof(after));
		trace(PTRACE_GETSIGINFO, c[k], 0, &after);
		int same = !memcmp(&now, &r[k], sizeof(now)) && !memcmp(&after, &before[k], sizeof(after));
		if (k == BREAK) {
			now.pc += 4;
			set(c[k], now);
		}
		if (k == ENTRY) {
			int s = next(c[k], PTRACE_SYSCALL, 0);
			if (s != SYSTRAP || get(c[k]).x[0] != (unsigned long long)getpid())
				same = 0;
		}
		on = now_ms();
		trace(PTRACE_CONT, c[k], 0, (void *)(long)sig);
		while (waitpid(c[k], &st, 0) == c[k] && WIFSTOPPED(st))
			trace(PTRACE_CONT, c[k], 0, 0);
		// A sleep has slept a part before the stop: it does not start again.
		if (k == SLEEP && now_ms() - on > 1500 && now_ms() - from > 3500)
			same = 0;
		if (held[k] > 0 && same && WIFEXITED(st) && WEXITSTATUS(st) == 40)
			printf("%s ok\n", kinds[k].name);
		else
			printf("%s bad: stop %x, the same %d, status %x\n", kinds[k].name, held[k], same, st);
	}
}

static void vforked(void)
{
	// The process id of the child, and a mark that it has gone on after the stop.
	volatile pid_t *stopped = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	pid_t p = fork();
	int st = 0;

	if (!p) {
		pid_t v = vfork();
		if (!v) {
			*stopped = syscall(SYS_getpid);
			syscall(SYS_kill, *stopped, SIGSTOP);
			nap(200);
			stopped[1] = 1;
			_exit(41);
		}
		// Only when the child is in its exit does the parent come here.
		int late = stopped[1];
		waitpid(v, &st, 0);
		_exit(late && v == *stopped && WIFEXITED(st) && WEXITSTATUS(st) == 41 ? 40 : 1);
	}
	while (!*stopped)
		nap(20);
	nap(300);
	meet();
	nap(300);
	int waits = waitpid(p, &st, WNOHANG) == 0;
	kill(*stopped, SIGCONT);
	waitpid(p, &st, 0);
	if (waits && WIFEXITED(st) && WEXITSTATUS(st) == 40)
		puts("vfork ok");
	else
		printf("vfork bad: waits %d, status %x\n", waits, st);
}

int main(int argc, char **argv)
{
	if (argc != 3) {
		fprintf(stderr, "usage: park traced|vfork DIR\n");
		return 64;
	}
	snprintf(dir, sizeof(dir), "%s", argv[2]);
	if (!strcmp(argv[1], "traced"))
		traced();
	else if (!strcmp(argv[1], "vfork"))
		vforked();
	else
		return 64;
	puts("end");
	return 0;
}
