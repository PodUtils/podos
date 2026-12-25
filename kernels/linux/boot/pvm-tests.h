// SPDX-License-Identifier: 0BSD
// Host side of the tests of pvm-nested.sh (pvm-tests.c).
#ifndef PVM_TESTS_H
#define PVM_TESTS_H
#include <sys/types.h>

void pin(int cpu);
void unpin(void);
pid_t hog(int cpu);
void alarm_on(int hz); // SIGALRM ends each KVM_RUN; 0 stops it
int cpuid_canary(void);
int bad_root(const char *path);
void show_mitigations(void);
#endif
