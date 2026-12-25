// SPDX-License-Identifier: 0BSD
// What hostwrite-init.c and hostwrite-bytes.c share
#include <time.h>

long now_ms(clockid_t c);
int log_until_killed(int through);
int held_until_killed(void);
int both_sides(void);
int seen(void);
int order(void);
