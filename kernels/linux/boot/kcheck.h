// SPDX-License-Identifier: 0BSD
// The checks of the kernel features of the boot check (kcheck.c), for
// init.c. Each check prints its fault and gives 1, else 0.
#ifndef PODOS_KCHECK_H
#define PODOS_KCHECK_H
int exists(const char *path);
int file_has(const char *path, const char *want);
int file_has_word(const char *path, const char *word);
int bpf_check(void);
int cgroup_check(void);
int clock_check(void);
int jit_check(void);
int btf_check(void);
int ikconfig_check(void);
// feat.c
int uffd_check(void);
int xt6_check(void);
int features_check(void);
int vmalloc_check(void);
// nat.c, segbase.c
int nat_check(void);
// fentry.c
int fentry_check(void);
int segbase_check(void);
int segbase_exec(void);
int nxjump_check(void);
int nxlimit_check(void);
int nxjump_exec(void);
int bigrange_check(void);
int populate_check(void);
// forkframe.c
int forkframe_check(void);
int gsinsn_check(void);
// fpregs.c
int fpregs_check(void);
int fpregs_exec(void);
// filemap.c, swapwin.c
int zram_swap(void);
int swapwin_check(void);
// folios.c
int folio_check(void *unused);
#endif
