// SPDX-License-Identifier: 0BSD
// The /init of check-guard.sh: it runs the lines of /script in a guest of
// uml-inproc, and tells the host on the console what happens to its programs.
//
//   take NAME MB RATE ADJ   a program takes MB MiB at RATE MiB a second (0: at
//                           once), with this oom_score_adj, and then sleeps
//   fork NAME MB RATE ADJ   a program with MB MiB forks, and the child writes to
//                           all of it at RATE. The child is NAME+
//   crowd NAME N MB RATE    N programs of "take", NAME0 and so on, in one session
//   services NAME N MB      the same at once, each in a session of its own
//   churn NAME N MB OWN S   a program with MB MiB keeps N children, each with 1 to
//                           OWN MiB of its own; one ends and one comes, 20 a second
//   read MB [again S]       read the disk: page cache of MB MiB; again and again for S s
//   files N KB S            in the background: N files of KB KiB on /dev/ubdb (ext4) are
//                           written, read and half of them deleted, for S seconds
//   work S                  as a build: programs of 4 MiB, two at a time, for S
//                           seconds. How many, and what the guard took of the CPUs
//   refill N MB             N times: a file in a tmpfs takes all that is free but MB MiB
//   kill NAME               NAME is ended by somebody else than the guard
//   shm NAME MB RATE        a program writes MB MiB to a file in a tmpfs, and says how much it got
//   map NAME MB RATE        the same in shared memory (mmap)
//   remove                  the file of "shm" is removed
//   small NAME MB RATE      the same in files of 256 KiB
//   buffers NAME RATE       a database: 100 MiB of shared memory, then RATE MiB more in a second, until it has 512
//   copies NAME N MB        MB of memory, then N children that write to all of it, 20 in a second
//   bomb S                  a fork bomb for S seconds: each child makes two more and takes 1 MiB
//   low MB                  um.host_low from now on
//   host WORDS              for guard-host.py, which acts on it
//   sleep S, wait NAME S    wait until NAME has all of its memory, or has ended
//   ready NAME S            the same, and without its memory the test says nothing
//   numbers                 /proc/inproc_memory
//   given                   how much page cache has gone back so far for others
// It prints "guard: ended NAME" for each program that a signal ends, and
// "guard: lives NAME ..." at the end.
#define _GNU_SOURCE
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/prctl.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include "guard.h"

#define MOST 512
static struct prog { char name[16]; pid_t pid; } progs[MOST];
static int nr;
static struct shared { volatile int done[MOST]; volatile int kid[MOST]; } *sh;

double now(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec + t.tv_nsec / 1e9;
}

void nap(double s)
{
	struct timespec t = { (time_t)s, (long)((s - (time_t)s) * 1e9) };

	if (s > 0)
		while (nanosleep(&t, &t)) {}
}

static void put(const char *path, const char *s)
{
	int fd = open(path, O_WRONLY | O_CLOEXEC);

	if (fd < 0 || write(fd, s, strlen(s)) < 0)
		printf("guard: cannot write %s\n", path);
	close(fd);
}

char *some(long mb)
{
	char *p = mmap(0, (size_t)mb << 20, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

	return p == MAP_FAILED ? NULL : p;
}

void touch(char *p, long mb, double rate, int v)
{
	double t = now();

	for (long i = 0; p && i < mb; i++) {
		for (long j = 0; j < 1 << 20; j += 4096)
			p[(i << 20) + j] = (char)v;
		if (rate > 0)
			nap(t + (double)(i + 1) / rate - now());
	}
}

// A child with this name. Its memory is that of a fork until it runs a program of its own (again()).
static int start(const char *name)
{
	pid_t p;

	fflush(stdout);
	p = fork();
	if (!p) {
		prctl(PR_SET_NAME, name);
		return 1;
	}
	snprintf(progs[nr].name, sizeof(progs[nr].name), "%s", name);
	progs[nr++].pid = p;
	return 0;
}

// The same as a program that has been started: what it has is its own
static void again(const char *how, const char *name, long mb, double rate, const char *adj, int service)
{
	char w[3][32];
	int me = nr;

	if (!start(name))
		return;
	if (service)
		setsid();	// a session of its own, as a service or a login has. A crowd is one session
	put("/proc/self/oom_score_adj", adj);
	snprintf(w[0], sizeof(w[0]), "%d", me);
	snprintf(w[1], sizeof(w[1]), "%ld", mb);
	snprintf(w[2], sizeof(w[2]), "%f", rate);
	execl("/init", "init", how, name, w[0], w[1], w[2], NULL);
	_exit(1);
}

static void takes(int me, long mb, double rate)
{
	touch(some(mb), mb, rate, 1);
	sh->done[me] = 1;
	for (;;)
		pause();
}

static void forks(const char *name, int me, long mb, double rate)
{
	int st;
	char *p;
	pid_t k;

	p = some(mb);
	touch(p, mb, 0, 1);
	sh->done[me] = 1;
	while (!sh->kid[0])
		nap(0.05);
	k = fork();
	if (!k) {
		touch(p, mb, rate, 2);
		sh->done[me] = 2;
		for (;;)
			pause();
	}
	waitpid(k, &st, 0);
	printf("guard: ended %s+ (%d) at %.1f\n", name, st, now());
	fflush(stdout);
	for (;;)
		pause();
}

static void churn(const char *name, int n, long mb, int own, double secs)
{
	static pid_t kids[4096];
	int me = nr, st, ended = 0;
	double end;
	char *p;

	if (!start(name))
		return;
	p = some(mb);
	touch(p, mb, 0, 1);
	end = now() + secs;
	for (unsigned i = 0; now() < end; i++) {
		int k = i % n;

		if (kids[k]) {
			if (waitpid(kids[k], &st, WNOHANG) == kids[k])
				ended++;	// it only sleeps: somebody else has ended it
			else
				kill(kids[k], SIGKILL), waitpid(kids[k], &st, 0);
		}
		kids[k] = fork();
		if (!kids[k]) {
			char *q = some(own);

			// every second one has all that it shares written too
			touch(q, 1 + i * 7 % own, 0, 1);
			if (i & 1)
				touch(p, mb, 0, 2);
			for (;;)
				pause();
		}
		if (i >= (unsigned)n)
			nap(0.05);
		else if (i == (unsigned)n - 1)
			sh->done[me] = 1;
	}
	printf("guard: churn: %d of the children were ended\n", ended);
	fflush(stdout);
	for (;;)
		pause();
}

static void reads(long mb, double secs)
{
	static char buf[1 << 20];
	double t = now(), end = t + secs;
	long n = 0;
	int fd = open("/dev/ubda", O_RDONLY | O_CLOEXEC);

	do {
		for (long i = 0; i < mb; i++, n++)
			if (pread(fd, buf, sizeof(buf), i << 20) != sizeof(buf)) {
				printf("guard: read: the disk ends at %ld MiB\n", i);
				return;
			}
	} while (now() < end);
	printf("guard: read %ld MiB in %.1f s\n", n, now() - t);
	close(fd);
}

static double ran_ms(int pid)
{
	char path[64], text[64] = "";
	FILE *f;

	snprintf(path, sizeof(path), "/proc/%d/schedstat", pid);
	f = fopen(path, "re");
	if (!f || !fgets(text, sizeof(text), f))
		printf("guard: no %s\n", path);
	if (f)
		fclose(f);
	return atof(text) / 1e6;
}

static int guard_pid(void)
{
	char path[64], text[64] = "";
	FILE *f;

	for (int i = 2; i < 5000; i++) {
		snprintf(path, sizeof(path), "/proc/%d/comm", i);
		f = fopen(path, "re");
		if (f && fgets(text, sizeof(text), f) && !strcmp(text, "um-memory\n")) {
			fclose(f);
			return i;
		}
		if (f)
			fclose(f);
	}
	return 0;
}

// The clock of the scheduler goes in ticks of 10 ms. A thread that wakes 8 times in a second and does nothing shows 100 ms and more
// after 20 s on a busy host. So one of these runs beside the guard, which looks and counts as often.
static void work(double secs)
{
	int n = 0, going = 0, guard = guard_pid();
	double t = now(), ran = ran_ms(guard);
	pid_t idler = fork();

	if (!idler)
		for (;;)
			nap(0.12);

	while (now() < t + secs || going) {
		if (going < 2 && now() < t + secs) {
			pid_t p = fork();

			if (!p) {
				execl("/init", "init", "once", "work", "0", "4", "0", NULL);
				_exit(1);
			}
			going++;
			continue;
		}
		if (waitpid(-1, NULL, 0) > 0)
			going--, n++;
	}
	printf("guard: work: %d programs in %.1f s, the guard ran for %.0f ms, an idle thread for %.0f ms\n", n, now() - t, ran_ms(guard) - ran, ran_ms(idler));
	kill(idler, SIGKILL);
}

// Who has ended meanwhile, and not by himself?
static void reap(void)
{
	int st;
	pid_t p;

	while ((p = waitpid(-1, &st, WNOHANG)) > 0)
		for (int i = 0; i < nr; i++)
			if (progs[i].pid == p) {
				if (st)
					printf("guard: ended %s (%d) at %.1f\n", progs[i].name, st, now());
				progs[i].pid = 0;
			}
	fflush(stdout);
}

static void sleeps(double s)
{
	double end = now() + s;

	do {
		reap();
		nap(0.05);
	} while (now() < end);
}

static void numbers(void)
{
	char line[512];
	FILE *f = fopen("/proc/inproc_memory", "re");

	while (f && fgets(line, sizeof(line), f))
		printf("guard: | %s", line);
	if (f)
		fclose(f);
}

static void given(void)
{
	char line[512];
	FILE *f = fopen("/proc/inproc_memory", "re");
	long mb;

	while (f && fgets(line, sizeof(line), f))
		if (sscanf(line, "cold page cache goes back below %*d MiB on the host: %*d times, %ld MiB", &mb) == 1)
			printf("guard: given %ld MiB\n", mb);
	if (f)
		fclose(f);
}

static void run(char *line)
{
	char w[16] = "", a[16] = "", adj[8] = "0", text[64];
	long x = 0;
	double y = 0, z = 0, u = 0;

	if (sscanf(line, "%15s", w) != 1 || *w == '#')
		return;
	if (!strcmp(w, "take") && sscanf(line, "%*s %15s %ld %lf %7s", a, &x, &y, adj) >= 3) {
		again("take", a, x, y, adj, 1);
	} else if (!strcmp(w, "fork") && sscanf(line, "%*s %15s %ld %lf %7s", a, &x, &y, adj) >= 3) {
		again("fork", a, x, y, adj, 1);
	} else if (!strcmp(w, "go")) {
		sh->kid[0] = 1;		// the forks begin
	} else if (!strcmp(w, "crowd") && sscanf(line, "%*s %7s %ld %lf %lf", a, &x, &y, &z) == 4) {
		for (long i = 0; i < x && nr < MOST; i++) {
			snprintf(text, sizeof(text), "%.8s%ld", a, i);
			text[15] = 0;
			again("take", text, (long)y, z, "0", 0);
		}
	} else if (!strcmp(w, "services") && sscanf(line, "%*s %7s %ld %lf", a, &x, &y) == 3) {
		for (long i = 0; i < x && nr < MOST; i++) {
			snprintf(text, sizeof(text), "%.8s%ld", a, i);
			text[15] = 0;
			again("take", text, (long)y, 0, "0", 1);
		}
	} else if (!strcmp(w, "remove")) {
		remove_shared();
	} else if (!strcmp(w, "churn") && sscanf(line, "%*s %15s %ld %lf %lf %lf", a, &x, &y, &z, &u) == 5) {
		churn(a, (int)x, (long)y, (int)z, u);
	} else if (!strcmp(w, "read") && sscanf(line, "%*s %ld again %lf", &x, &y) >= 1) {
		reads(x, y);
	} else if (!strcmp(w, "loop") && sscanf(line, "%*s %ld %lf", &x, &y) == 2) {
		if (start("reader")) {	// "read again" beside the next lines
			reads(x, y);
			fflush(stdout);
			_exit(0);
		}
	} else if (!strcmp(w, "files") && sscanf(line, "%*s %ld %lf %lf", &x, &y, &z) == 3) {
		if (start("files")) {
			files((int)x, (int)y, z);
			fflush(stdout);
			_exit(0);
		}
	} else if (!strcmp(w, "work") && sscanf(line, "%*s %lf", &y) == 1) {
		work(y);
	} else if (!strcmp(w, "refill") && sscanf(line, "%*s %ld %lf", &x, &y) == 2) {
		refill((int)x, (long)y);
	} else if (!strcmp(w, "kill") && sscanf(line, "%*s %15s", a) == 1) {
		for (int i = nr - 1; i >= 0; i--)
			if (progs[i].pid && !strcmp(progs[i].name, a)) {
				kill(progs[i].pid, SIGTERM);
				progs[i].pid = 0;	// not "ended": the script did it
				break;
			}
	} else if ((!strcmp(w, "shm") || !strcmp(w, "map") || !strcmp(w, "small")) && sscanf(line, "%*s %15s %ld %lf", a, &x, &y) == 3) {
		int me = nr;

		if (start(a)) {
			if (*w == 's' && w[1] == 'm')
				small_files(a, x, y);
			else
				shared_memory(a, *w == 'm', x, y);
			sh->done[me] = 1;
			for (;;)
				pause();
		}
	} else if (!strcmp(w, "buffers") && sscanf(line, "%*s %15s %lf", a, &y) == 2) {
		int me = nr;

		if (start(a)) {
			buffers(a, &sh->done[me], y);
			for (;;)
				pause();
		}
	} else if (!strcmp(w, "copies") && sscanf(line, "%*s %15s %ld %lf", a, &x, &y) == 3) {
		if (start(a))
			copies(x, y);
	} else if (!strcmp(w, "bomb") && sscanf(line, "%*s %lf", &y) == 1) {
		if (start("bomb"))
			bomb(y);
	} else if (!strcmp(w, "low") && sscanf(line, "%*s %ld", &x) == 1) {
		snprintf(text, sizeof(text), "%ld", x);
		put("/sys/module/um/parameters/host_low", text);
	} else if (!strcmp(w, "host")) {
		printf("guard: %s", line);
	} else if (!strcmp(w, "sleep") && sscanf(line, "%*s %lf", &y) == 1) {
		sleeps(y);
	} else if ((!strcmp(w, "wait") || !strcmp(w, "ready")) && sscanf(line, "%*s %15s %lf", a, &y) == 2) {
		double t = now(), end = t + y;
		int i;

		for (i = nr - 1; i > 0 && strcmp(progs[i].name, a); i--) {}
		while (now() < end && progs[i].pid && !sh->done[i])
			sleeps(0.02);
		printf("guard: %s %s after %.1f s\n", a, !progs[i].pid ? "has ended" : sh->done[i] ? "has it all" : "still takes", now() - t);
		if (!strcmp(w, "ready") && !sh->done[i])
			printf("guard: not prepared: %s\n", a);
	} else if (!strcmp(w, "given")) {
		given();
	} else if (!strcmp(w, "numbers")) {
		numbers();
	} else {
		printf("guard: what is \"%s\"?\n", w);
	}
	fflush(stdout);
}

static void share(void)		// for all that run, whatever they run
{
	int fd = open("/state", O_RDWR | O_CREAT | O_CLOEXEC, 0600);

	if (fd < 0 || ftruncate(fd, sizeof(*sh)))
		printf("guard: no /state\n");
	sh = mmap(0, sizeof(*sh), PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	close(fd);
}

int main(int argc, char **argv)
{
	static char line[256];
	FILE *f;

	share();
	if (argc == 6 && getpid() != 1) {
		prctl(PR_SET_NAME, argv[2]);
		if (!strcmp(argv[1], "once")) {
			touch(some(atol(argv[4])), atol(argv[4]), 0, 1);
			_exit(0);
		}
		if (!strcmp(argv[1], "fork"))
			forks(argv[2], atoi(argv[3]), atol(argv[4]), atof(argv[5]));
		takes(atoi(argv[3]), atol(argv[4]), atof(argv[5]));
	}
	mkdir("/proc", 0755);
	mkdir("/sys", 0755);
	mkdir("/dev", 0755);
	if (mount("proc", "/proc", "proc", 0, 0) || mount("sys", "/sys", "sysfs", 0, 0) || mount("dev", "/dev", "devtmpfs", 0, 0))
		printf("guard: no /proc, /sys or /dev\n");
	put("/proc/self/oom_score_adj", "0");
	f = fopen("/script", "re");
	printf("guard: begins at %.1f\n", now());
	fflush(stdout);
	while (f && fgets(line, sizeof(line), f))
		run(line);
	sleeps(0);
	printf("guard: lives");
	for (int i = 0; i < nr; i++)
		if (progs[i].pid)
			printf(" %s", progs[i].name);
	printf("\n");
	numbers();
	printf("guard: end\n");
	fflush(stdout);
	reboot(RB_POWER_OFF);
	for (;;)
		pause();
}
