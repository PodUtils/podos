// SPDX-License-Identifier: 0BSD
// The check "oddflags S" (init.c), x86_64: 8 programs run for S seconds with flags
// that no program needs: the alignment check (AC), the direction flag (DF), NT, or
// all three. Each touches new pages, makes system calls and reads at odd addresses
// with them, and forks. The kernel of uml-inproc runs in the process of the
// program: when its code ran with such a flag, the machine ended (T-181). One
// program alone passes there. The reads must give SIGBUS where AC is set, and no
// program may end in another way.
#include <setjmp.h>
#include <signal.h>
#include <stdio.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include "kcheck.h"

#ifdef __x86_64__
#define SIZE (1L << 20)
#define PROGRAMS 8
#define AC 0x40000UL
#define NORMAL "push $0x202\n popfq\n"

static sigjmp_buf back;
static volatile long *count;	// shared: 0 SIGBUS, 1 rounds with no signal, 2 forks, 3 wrong results

static void on_bus(int sig)
{
	__asm__ volatile(NORMAL ::: "cc", "memory");
	(void)sig;
	__atomic_add_fetch(&count[0], 1, __ATOMIC_RELAXED);
	siglongjmp(back, 1);
}

static void round_at(char *p, unsigned long flags)
{
	long read = 0;

	if (sigsetjmp(back, 1))
		return;
	*(volatile char *)(p + 8) = 0;
	// The first write is a fault, then a system call, then a read at an odd address.
	__asm__ volatile("push %2\n popfq\n movb $7, (%1)\n mov $186, %%eax\n syscall\n movq 1(%1), %0\n" NORMAL
			 : "=&r"(read) : "r"(p), "r"(flags | 0x202) : "rax", "rcx", "r11", "memory", "cc");
	__atomic_add_fetch(&count[flags & AC || read ? 3 : 1], 1, __ATOMIC_RELAXED);
}

static void program(unsigned long flags, int secs)
{
	struct sigaction a = {.sa_handler = on_bus, .sa_flags = SA_NODEFER};
	char *own = mmap(NULL, SIZE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	char *shared = mmap(NULL, SIZE, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	time_t end = time(NULL) + secs;

	if (own == MAP_FAILED || shared == MAP_FAILED)
		_exit(3);
	sigaction(SIGBUS, &a, NULL);
	for (volatile long i = 0; time(NULL) < end; i++) {
		pid_t k;

		round_at((i & 1 ? own : shared) + i * 4096 % SIZE, flags);
		if (i % 64)
			continue;
		madvise(own, SIZE, MADV_DONTNEED);
		if (!(k = fork()))
			_exit(0);
		if (k < 0 || waitpid(k, NULL, 0) != k)
			_exit(4);
		__atomic_add_fetch(&count[2], 1, __ATOMIC_RELAXED);
	}
	_exit(0);
}

int oddflags_check(int secs)
{
	static const unsigned long flags[PROGRAMS] = {AC, AC, AC, AC, AC | 0x400, 0x400, 0x4000, AC | 0x4400};
	int bad = 0, st;
	pid_t k[PROGRAMS];

	count = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	if (count == MAP_FAILED)
		return 1;
	fflush(stdout);
	for (int i = 0; i < PROGRAMS; i++)
		if (!(k[i] = fork()))
			program(flags[i], secs);
	for (int i = 0; i < PROGRAMS; i++)
		if (k[i] < 0 || waitpid(k[i], &st, 0) != k[i] || st) {
			printf("podos-boot: oddflags: the program with %#lx ended with %#x\n", flags[i], st);
			bad = 1;
		}
	printf("podos-boot: oddflags: %ld times SIGBUS, %ld rounds with none, %ld forks, %ld wrong results\n", count[0], count[1],
	       count[2], count[3]);
	return bad || !count[0] || !count[1] || count[3];
}
#else
int oddflags_check(int secs) { return secs < 0; }
#endif
