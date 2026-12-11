// SPDX-License-Identifier: 0BSD
// Use the same static glibc executable on the host and in the guest.
#define _GNU_SOURCE
#include <errno.h>
#include <gnu/libc-version.h>
#include <sched.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/reboot.h>
#include <sys/rseq.h>
#include <sys/syscall.h>
#include <sys/utsname.h>
#include <time.h>
#include <unistd.h>

// Each pair runs on one CPU. Change CPU on every round and reverse
// the order on each return to that CPU. Do not time the migration.
enum { ROUNDS = 8, CALLS = 8192 };

static int read_cpu(int raw)
{
	unsigned cpu;
	if (!raw)
		return sched_getcpu();
	if (syscall(SYS_getcpu, &cpu, NULL, NULL) != 0)
		return -1;
	return (int)cpu;
}

static int64_t stamp(void)
{
	struct timespec t;
	if (clock_gettime(CLOCK_MONOTONIC, &t) != 0)
		return -1;
	return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}

static int sample(int round, int cpu, int raw)
{
	const char *method = raw ? "syscall" : "libc";
	int64_t start = stamp();
	if (start < 0)
		return perror("clock_gettime"), 1;
	for (int i = 0; i < CALLS; i++) {
		int got = read_cpu(raw);
		if (got != cpu) {
			fprintf(stderr, "getcpu: %s: expected CPU %d, got %d (%s)\n",
			        method, cpu, got, got < 0 ? strerror(errno) : "wrong CPU");
			return 1;
		}
	}
	int64_t end = stamp();
	if (end <= start)
		return fprintf(stderr, "getcpu: no positive clock interval\n"), 1;
	printf("getcpu: sample round=%d cpu=%d method=%s calls=%d elapsed_ns=%lld\n",
	       round + 1, cpu, method, CALLS, (long long)(end - start));
	return 0;
}

static int probe(void)
{
	cpu_set_t allowed;
	int selected[2], n = 0;
	struct utsname host;
	if (sched_getaffinity(0, sizeof allowed, &allowed) || uname(&host))
		return perror("getcpu: setup"), 1;
	for (int i = 0; i < CPU_SETSIZE && n < 2; i++)
		if (CPU_ISSET(i, &allowed))
			selected[n++] = i;
	if (n < 2)
		return fprintf(stderr, "getcpu: need two allowed CPUs\n"), 1;
	printf("getcpu: kernel=%s machine=%s glibc=%s rseq_size=%u cpus=%d,%d\n",
	       host.release, host.machine, gnu_get_libc_version(), __rseq_size,
	       selected[0], selected[1]);
	for (int round = 0; round < ROUNDS; round++) {
		int cpu = selected[round % 2];
		cpu_set_t mask;
		CPU_ZERO(&mask);
		CPU_SET(cpu, &mask);
		if (sched_setaffinity(0, sizeof mask, &mask))
			return perror("getcpu: pin"), 1;
		// Check the registered TLS CPU separately from libc and the syscall.
		// A zero registration size is valid on a UML kernel without rseq.
		if (__rseq_size) {
			const struct rseq *area = (const void *)((char *)__builtin_thread_pointer() + __rseq_offset);
			uint32_t id = __atomic_load_n(&area->cpu_id, __ATOMIC_RELAXED);
			if (id != (uint32_t)cpu)
				return fprintf(stderr, "getcpu: rseq: expected CPU %d, got %u\n", cpu, id), 1;
		}
		int raw_first = (round / 2) % 2;
		if (sample(round, cpu, raw_first) || sample(round, cpu, !raw_first))
			return 1;
	}
	return 0;
}

int main(void)
{
	setvbuf(stdout, NULL, _IONBF, 0);
	int rc = probe();
	puts(rc ? "PODOS-GETCPU-FAIL" : "PODOS-GETCPU-PASS");
	const char *guest = getenv("PODOS_GETCPU_INIT");
	if (getpid() == 1 && guest && !strcmp(guest, "1")) {
		if (reboot(RB_POWER_OFF) != 0)
			perror("getcpu: power off");
		return 1;
	}
	return rc;
}
