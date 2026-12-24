// SPDX-License-Identifier: 0BSD
// What textpatch.c and textpatch2.c share: the small ELF files that they make,
// and how a part of a case runs in a process of its own.
#pragma once
#include <elf.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/ptrace.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/time.h>
#include <sys/user.h>
#include <sys/wait.h>
#include <ucontext.h>
#include <unistd.h>

#define PG 4096L
#define ARM 40		// calls after which the kernel has rewritten a site
#define FIXED 0x20000000L	// where the ET_EXEC files lie
// Real code with no unused bytes, longer than any window of the kernel.
#define FILL ".rept 300\n add $0x11223344, %ecx\n .endr\n ret\n"
#define CODE(n, text) __asm__(".pushsection .rodata\n .balign 16\n .globl c_" #n ", e_" #n "\nc_" #n ":\n" text "e_" #n ":\n .popsection\n"); \
	extern const char c_##n[], e_##n[]
#define L(x) ".globl " #x "\n" #x ":\n"

typedef long (*fn)(long, long);
extern struct tp_file { const char *name; char path[64]; const char *code; long len, file; int fixed; } f;
extern char *text;	// where the code of the file is mapped
extern int bad;
#define AT(sym) ((fn)(text + ((sym) - f.code)))
#define WANT(what, got, want) do { long g_ = (got), w_ = (want); if (g_ != w_) { bad = 1; \
	printf("podos-boot: textpatch: %s-%s: %s gives %ld, not %ld\n", f.name, f.fixed ? "exec" : "dyn", what, g_, w_); fflush(stdout); } } while (0)

static inline long tid(void) { return syscall(SYS_gettid); }
int make(const char *name, const char *code, const char *end, int fixed);
char *view(int prot, int flags, char *at);
void load(void);
void child(void (*part)(void));
pid_t tracee(long (*run)(void));
extern const char c_enter[], e_enter[], f_site[], f_x[], f_mid[], f_sys[], f_after[], f_after2[];

struct tp_case { const char *name, *code, *end; void (*arm)(void), (*probe)(void); int rounds; };
extern const struct tp_case more_cases[];	// textpatch2.c; ends with no name
void tp_prepare(const char *name);
