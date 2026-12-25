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
int is_fill(const char *how);
void once(const char *name, long mb);
void fill(const char *how, const char *name, long mb, double rate);
void buffers(const char *name, volatile int *ready, double rate);
void remove_shared(void);
void stuck_threads(void);
void copies(long n, long mb);
void bomb(double secs);

#endif
