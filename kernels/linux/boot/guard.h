/* SPDX-License-Identifier: 0BSD */
/* The /init of check-guard.sh: guard.c runs the lines of a test, guard-fill.c has what fills files and shared memory */
#ifndef GUARD_H
#define GUARD_H

double now(void);
void nap(double s);
char *some(long mb);
void touch(char *p, long mb, double rate, int v);

void files(int n, int kb, double secs);
void refill(int n, long keep);
void shared_memory(const char *name, int mapped, long mb, double rate);
void buffers(const char *name, volatile int *ready, double rate);
void remove_shared(void);
void copies(long n, long mb);
void small_files(const char *name, long mb, double rate);
void bomb(double secs);

#endif
