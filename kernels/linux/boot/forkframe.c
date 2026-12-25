// SPDX-License-Identifier: 0BSD
// "forkframe" of the UML boot check (init.c, T-231): two threads fork all the time,
// and two others make system calls that write to 16 pages of their own, and get
// signals. A fork makes all pages read-only, for the copy on write. When that came
// just after the kernel had made a page writable for its own write, the kernel gave
// up: a system call gave EFAULT for good memory, and a program that was to get a signal
// ended with SIGSEGV and no message (patch linux-7.4/0151). That moment is short: one
// boot in some hundred met it. um.test_fault_us= makes it 1 ms long for this check. No
// call may fail, and the program must live.
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include "kcheck.h"

#define PAGES 16
#define SIZE (PAGES * 4096L)
struct count {
	long forks, calls, wrong;
};
static struct count *count;
static volatile int stop;
static char *mem;

static void nothing(int sig) { (void)sig; }

static int hold(const char *us)
{
	int fd = open("/sys/module/um/parameters/test_fault_us", O_WRONLY), n = strlen(us), ok = fd >= 0 && write(fd, us, n) == n;

	if (fd >= 0)
		close(fd);
	return ok;
}

static void *calls(void *arg)
{
	char *own = mem + (long)arg * SIZE;
	int fd = open("/forkframe", O_RDONLY);

	while (!stop) {
		long n = pread(fd, own, SIZE, 0);

		__atomic_add_fetch(&count->calls, 1, __ATOMIC_RELAXED);
		if (n != SIZE)
			__atomic_add_fetch(&count->wrong, 1, __ATOMIC_RELAXED);
	}
	close(fd);
	return NULL;
}

static void *forks(void *arg)
{
	while (!stop) {
		pid_t k = fork();

		if (k == 0)
			_exit(0);
		if (k > 0 && waitpid(k, NULL, 0) == k)
			__atomic_add_fetch(&count->forks, 1, __ATOMIC_RELAXED);
	}
	return arg;
}

static int program(int seconds)
{
	pthread_t t[4];
	time_t end = time(NULL) + seconds;

	alarm(60);
	mem = mmap(NULL, 2 * SIZE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	if (mem == MAP_FAILED)
		return 2;
	signal(SIGUSR1, nothing);
	for (long i = 0; i < 4; i++)
		if (pthread_create(&t[i], NULL, i < 2 ? calls : forks, (void *)i) != 0)
			return 2;
	while (time(NULL) < end) {
		pthread_kill(t[0], SIGUSR1);
		pthread_kill(t[1], SIGUSR1);
		usleep(200);
	}
	stop = 1;
	for (int i = 0; i < 4; i++)
		pthread_join(t[i], NULL);
	return 0;
}

int forkframe_check(void)
{
	int fd = open("/forkframe", O_RDWR | O_CREAT | O_TRUNC, 0600), st = -1;
	pid_t k;

	count = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	if (count == MAP_FAILED || fd < 0 || ftruncate(fd, SIZE) != 0)
		return 1;
	close(fd);
	if (!hold("1000")) {
		printf("podos-boot: forkframe: fail: this kernel has no um.test_fault_us\n");
		return 1;
	}
	fflush(stdout);
	k = fork();
	if (k == 0)
		_exit(program(8));
	if (k < 0 || waitpid(k, &st, 0) != k)
		st = -1;
	hold("0");
	unlink("/forkframe");
	printf("podos-boot: forkframe: %ld forks beside %ld reads into 16 pages: %ld reads failed or were short, the program ended with %#x\n",
	       count->forks, count->calls, count->wrong, st);
	if (st || count->wrong || count->forks < 20 || count->calls < 5) {
		printf("podos-boot: forkframe: fail\n");
		return 1;
	}
	return 0;
}
