/* SPDX-License-Identifier: 0BSD */
/* What the two files of the check "stale5" share */
#include <stdint.h>

#define PG 4096L
#define PIECE 32L
#define OLD_TAG 0x5a5a000000000000ULL
#define NEW_TAG 0xf11e000000000000ULL
#define MNT_DIR "/stale5-mnt"

long long s5_now_ms(void);
int s5_write_str(const char *path, const char *s);
int s5_make_scattered(const char *dir, long pages, int *fd_out, char **map_out);
int s5_make_pattern_file(const char *dir, long pages);
long s5_verify_slot(const char *at, int st, uint64_t g, int pages);
int s5_cap(const char *n);
int s5_areas_child(const char *dir);
int s5_race_child(const char *dir);
int s5_protect_child(const char *dir);
int s5_hardlimit_child(const char *dir);
int s5_written_check(void);
