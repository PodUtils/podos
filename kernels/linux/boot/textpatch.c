// SPDX-License-Identifier: 0BSD
// uml-inproc rewrites system call instructions of programs into jumps, one
// time for all processes (T-127; init.c reads "textpatch [CASE]" from
// /checks). A rewritten program must do what its file says, whoever enters
// it, and wherever.
//
// Each case writes a small ELF file of its own from the code below, maps it
// as a loader does, and runs its system call until the kernel has rewritten
// it (it waits until a site has trapped some times). Then the same process and a new one enter the code in each other way.
// Each file exists as ET_DYN, whose stubs lie in unused bytes of its text, and
// as ET_EXEC, whose stubs lie in the kernel.
//
//   restorer  the function after rt_sigreturn (PodUtils/podnet#1029), and
//             the 9 bytes by which an unwinder knows a signal frame
//   enter     jumps from far away, a pointer, a return address: to the bytes
//             after the syscall, to the syscall, to each instruction before
//   padding   a function that begins with NOPs, and NOPs that are run
//   lookalike bytes that look like "mov $nr, %eax" and are none
//   signals   signals all the time: no handler sees the address of a stub
//   live      threads run a site while it changes
//   views     no other mapping and no read() shows a changed byte
//   stale     a process has its own copy of the page with the stubs
//   twice     the file at two addresses of one process, and a part of it
//   replaced  the file gets other contents while it is mapped
//   debugger  breakpoints on each instruction around a rewritten syscall
//   step      a debugger steps through a rewritten syscall
#define _GNU_SOURCE
int textpatch_check(const char *line);
#ifndef __x86_64__
int textpatch_check(const char *line)	// the target is x86_64 only
{
	(void)line;
	return 1;
}
#else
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

CODE(restorer, FILL L(r_site) " mov $15, %rax\n syscall\n" L(r_victim) " sub $8, %rsp\n mov %edi, %eax\n add $8, %rsp\n ret\n" FILL);
// enter: site(edi) is gettid() + 5 + edi. The other ways in have the same end.
CODE(enter, FILL
	L(f_site) " xor %edx, %edx\n" L(f_x) " mov $186, %edx\n" L(f_mid) " mov %edx, %eax\n" L(f_sys) " syscall\n"
	L(f_after) " add $5, %eax\n" L(f_after2) " add %edi, %eax\n ret\n" FILL
	L(p_after) " mov $7, %eax\n jmp f_after\n"
	L(p_after2) " mov $7, %eax\n jmp f_after2\n"
	L(p_ptr) " mov $7, %eax\n lea f_after(%rip), %rdx\n jmp *%rdx\n"
	L(p_ret) " mov $7, %eax\n lea f_after(%rip), %rdx\n push %rdx\n ret\n"
	L(p_sys) " mov $186, %eax\n jmp f_sys\n"
	L(p_mid) " mov $186, %edx\n jmp f_mid\n"
	L(p_x) " jmp f_x\n" FILL);
CODE(padding, FILL
	L(n_site) " mov %esi, %eax\n syscall\n ret\n" L(n_victim) " .byte 0x0f, 0x1f, 0x44, 0, 0\n mov %edi, %eax\n add $1, %eax\n ret\n" FILL
	L(l_site) " mov %esi, %eax\n syscall\n test %edi, %edi\n jne 2f\n ret\n2: .byte 0x66, 0x0f, 0x1f, 0x84, 0, 0, 0, 0, 0\n mov $9, %eax\n ret\n" FILL);
CODE(lookalike, FILL
	L(i_site) " movl $0, -72(%rsp)\n mov $186, %eax\n movl $186, -72(%rsp)\n syscall\n mov -72(%rsp), %eax\n ret\n" FILL
	L(j_site) " xor %r8d, %r8d\n mov $186, %eax\n mov $186, %r8d\n syscall\n mov %r8d, %eax\n ret\n" FILL);
// other: as long as enter, and gettid() + 6 + edi at the same place
CODE(other, FILL " xor %edx, %edx\n mov $186, %edx\n mov %edx, %eax\n syscall\n add $6, %eax\n add %edi, %eax\n ret\n" FILL FILL);
extern const char r_site[], r_victim[], f_site[], f_x[], f_mid[], f_sys[], f_after[], f_after2[], p_after[], p_after2[], p_ptr[],
	p_ret[], p_sys[], p_mid[], p_x[], n_site[], n_victim[], l_site[], i_site[], j_site[];

typedef long (*fn)(long, long);
static struct { const char *name; char path[64]; const char *code; long len, file; int fixed; } f;
static char *text;	// where the code of the file is mapped
static int bad;
#define AT(sym) ((fn)(text + ((sym) - f.code)))
#define WANT(what, got, want) do { long g_ = (got), w_ = (want); if (g_ != w_) { bad = 1; \
	printf("podos-boot: textpatch: %s-%s: %s gives %ld, not %ld\n", f.name, f.fixed ? "exec" : "dyn", what, g_, w_); fflush(stdout); } } while (0)

static long tid(void) { return syscall(SYS_gettid); }

// The file: a page with the ELF header, then the code. The rest of its last page is what the kernel uses for stubs.
static int make(const char *name, const char *code, const char *end, int fixed)
{
	static char page[PG];
	Elf64_Ehdr *e = (void *)page;
	Elf64_Phdr *p = (void *)(page + sizeof(*e));
	long base = fixed ? FIXED : 0;
	int fd;

	memset(page, 0, PG);
	f.name = name, f.code = code, f.len = end - code, f.fixed = fixed, f.file = PG + f.len;
	snprintf(f.path, sizeof(f.path), "/patch/%s-%s", name, fixed ? "exec" : "dyn");
	memcpy(e->e_ident, ELFMAG "\2\1\1", 7);
	e->e_type = fixed ? ET_EXEC : ET_DYN, e->e_machine = EM_X86_64, e->e_version = 1, e->e_phoff = sizeof(*e);
	e->e_ehsize = sizeof(*e), e->e_phentsize = sizeof(*p), e->e_phnum = 2;
	p[0] = (Elf64_Phdr){ .p_type = PT_LOAD, .p_flags = PF_R, .p_vaddr = base, .p_filesz = PG, .p_memsz = PG, .p_align = PG };
	p[1] = (Elf64_Phdr){ .p_type = PT_LOAD, .p_flags = PF_R | PF_X, .p_offset = PG, .p_vaddr = base + PG, .p_filesz = f.len,
			     .p_memsz = f.len, .p_align = PG };
	unlink(f.path);
	fd = open(f.path, O_RDWR | O_CREAT, 0755);
	if (fd < 0 || write(fd, page, PG) != PG || write(fd, code, f.len) != f.len)
		return 1;
	return close(fd);
}

static char *view(int prot, int flags, char *at)
{
	int fd = open(f.path, (flags & MAP_SHARED) && (prot & PROT_WRITE) ? O_RDWR : O_RDONLY);
	char *p = mmap(at, f.len, prot, flags | (at ? MAP_FIXED : 0), fd, PG);

	close(fd);
	return p == MAP_FAILED ? NULL : p;
}

static void load(void)
{
	text = view(PROT_READ | PROT_EXEC, MAP_PRIVATE, f.fixed ? (char *)FIXED + PG : NULL);
	if (!text)
		_exit(99);
}

// Run part in a process of its own. A signal or 10 s end it: a fault.
static void child(void (*part)(void))
{
	pid_t k;
	int st = 0;

	fflush(stdout);
	k = fork();
	if (!k) {
		alarm(10);
		bad = 0;
		part();
		fflush(stdout);
		_exit(bad);
	}
	if (k < 0 || waitpid(k, &st, 0) != k || st) {
		if (WIFSIGNALED(st))
			printf("podos-boot: textpatch: %s-%s: ended by signal %d\n", f.name, f.fixed ? "exec" : "dyn", WTERMSIG(st));
		bad = 1;
	}
}

static void nothing(int s) { (void)s; }

static void arm_restorer(void)
{
	struct { void (*h)(int); unsigned long flags; void *restorer; unsigned long mask; } a = { nothing, 0x04000000UL, NULL, 0 };

	load();
	a.restorer = (void *)AT(r_site);
	syscall(SYS_rt_sigaction, SIGUSR1, &a, 0, 8);
	for (int i = 0; i < ARM; i++)
		syscall(SYS_kill, getpid(), SIGUSR1);
	WANT("victim() after a signal", AT(r_victim)(42, 0), 42);
	WANT("a change of the bytes of the restorer", memcmp((void *)AT(r_site), r_site, 9), 0);
}
static void probe_restorer(void) { load(); WANT("victim() in a new process", AT(r_victim)(42, 0), 42); }

static void probe_enter(void)
{
	load();
	WANT("a far jump behind the syscall", AT(p_after)(3, 0), 15);
	WANT("a far jump to the second instruction behind it", AT(p_after2)(3, 0), 10);
	WANT("a pointer behind the syscall", AT(p_ptr)(3, 0), 15);
	WANT("a return address behind the syscall", AT(p_ret)(3, 0), 15);
	WANT("a jump to the syscall", AT(p_sys)(3, 0), tid() + 8);
	WANT("a jump to the instruction before it", AT(p_mid)(3, 0), tid() + 8);
	WANT("a jump to the instruction before that", AT(p_x)(3, 0), tid() + 8);
	WANT("the site", AT(f_site)(3, 0), tid() + 8);
}
static void arm_site(void)
{
	load();
	for (int i = 0; i < ARM; i++)
		WANT("the site", AT(f_site)(3, 0), tid() + 8);
}
static void arm_enter(void) { arm_site(); probe_enter(); }

static void probe_padding(void)
{
	load();
	for (int i = 0; i < ARM; i++) {
		WANT("a site before a function with NOPs", AT(n_site)(0, SYS_gettid), tid());
		WANT("a site before NOPs", AT(l_site)(0, SYS_gettid), tid());
		WANT("a function that begins with NOPs", AT(n_victim)(41, 0), 42);
		WANT("a branch to NOPs", AT(l_site)(1, SYS_gettid), 9);
	}
}

static void probe_lookalike(void)
{
	load();
	for (int i = 0; i < ARM; i++) {
		WANT("movl $nr, -72(%rsp)", AT(i_site)(0, 0), 186);
		WANT("mov $nr, %r8d", AT(j_site)(0, 0), 186);
	}
}

static volatile long hits, outside;
extern const char __executable_start[], etext[];
static void look(int s, siginfo_t *si, void *u)
{
	const char *ip = (const char *)((ucontext_t *)u)->uc_mcontext.gregs[REG_RIP];

	(void)s, (void)si;
	if (ip >= text && ip < text + f.len)
		hits++;
	else if ((ip >= text && ip < text + ((f.len + PG - 1) & -PG)) || (ip > etext && ip < (char *)0x100000000L))
		outside++;	// in a stub
}
static void probe_signals(void)
{
	struct sigaction sa = { .sa_sigaction = look, .sa_flags = SA_SIGINFO | SA_RESTART };
	struct itimerval it = { { 0, 200 }, { 0, 200 } };
	long me = tid(), wrong = 0, n = 0;

	load();
	sigaction(SIGALRM, &sa, 0);
	setitimer(ITIMER_REAL, &it, 0);
	for (time_t end = time(0) + 3; time(0) < end;)
		for (int i = 0; i < 1000; i++, n++)
			wrong += AT(f_site)(3, 0) != me + 8;
	memset(&it, 0, sizeof(it));
	setitimer(ITIMER_REAL, &it, 0);
	WANT("wrong results under signals", wrong, 0);
	WANT("handlers that saw the address of a stub", outside, 0);
	printf("podos-boot: textpatch: signals-%s: %ld calls, %ld signals in the code\n", f.fixed ? "exec" : "dyn", n, hits);
}

static pthread_barrier_t gate;
static void *runner(void *arg)
{
	long me = tid(), wrong = 0;

	pthread_barrier_wait(&gate);
	for (int i = 0; i < 1000; i++)
		wrong += AT(f_site)(i, 0) != me + 5 + i;
	__atomic_add_fetch((long *)arg, wrong, __ATOMIC_SEQ_CST);
	return NULL;
}
static void probe_live(void)
{
	long wrong = 0;
	pthread_t t[4];

	load();
	pthread_barrier_init(&gate, NULL, 4);
	for (int i = 0; i < 4; i++)
		pthread_create(&t[i], 0, runner, &wrong);
	for (int i = 0; i < 4; i++)
		pthread_join(t[i], 0);
	WANT("wrong results while the site changes", wrong, 0);
}

static void probe_views(void)
{
	static char buf[64 << 10];
	int fd = open(f.path, O_RDONLY);
	char *p;

	WANT("read(): other bytes", pread(fd, buf, f.len, PG) != f.len || memcmp(buf, f.code, f.len), 0);
	close(fd);
	p = view(PROT_READ, MAP_SHARED, NULL);
	WANT("a shared mapping: other bytes", !p || memcmp(p, f.code, f.len), 0);
	p = view(PROT_READ, MAP_PRIVATE, NULL);
	WANT("a private mapping to read: other bytes", !p || memcmp(p, f.code, f.len), 0);
	p = view(PROT_READ | PROT_WRITE, MAP_PRIVATE, NULL);
	WANT("a private mapping to write: other bytes", !p || memcmp(p, f.code, f.len), 0);
}

static int go[2], ready[2];
static void own_copy(void)	// a private copy of the last page, then the site that others have armed
{
	char *last = text = view(PROT_READ | PROT_EXEC, MAP_PRIVATE, f.fixed ? (char *)FIXED + PG : NULL), c = 0;

	last += (f.len - 1) & -PG;
	mprotect(last, PG, PROT_READ | PROT_WRITE | PROT_EXEC);
	*(volatile char *)last = *(volatile char *)last;
	mprotect(last, PG, PROT_READ | PROT_EXEC);
	if (write(ready[1], &c, 1) != 1 || read(go[0], &c, 1) != 1)
		_exit(98);
	for (int i = 0; i < ARM; i++)
		WANT("a site, with an own copy of the last page", AT(f_site)(3, 0), tid() + 8);
}
static void probe_stale(void)
{
	int st = 0;
	char c = 0;
	pid_t k;

	if (pipe(go) || pipe(ready))
		_exit(97);
	k = fork();
	if (!k) {
		alarm(10);
		own_copy();
		fflush(stdout);
		_exit(bad);
	}
	if (read(ready[0], &c, 1) != 1)
		_exit(96);
	child(arm_site);
	if (write(go[1], &c, 1) != 1)
		_exit(95);
	waitpid(k, &st, 0);
	WANT("the end of a process with an own copy", st, 0);
}

static void probe_twice(void)
{
	char *first;

	load();
	first = text;
	for (int i = 0; i < ARM; i++) {
		text = first;
		WANT("the first mapping", AT(f_site)(3, 0), tid() + 8);
		text = i ? text : first;
		load();		// a new address each time
		WANT("one more mapping", AT(f_site)(3, 0), tid() + 8);
	}
	// a part of the text alone, and the text of an ET_EXEC where it does not belong
	text = view(PROT_READ | PROT_EXEC, MAP_PRIVATE, NULL);
	WANT("a mapping at another address", AT(f_site)(3, 0), tid() + 8);
	f.len = PG;
	text = view(PROT_READ | PROT_EXEC, MAP_PRIVATE, NULL);
	WANT("a mapping of one page", AT(f_site)(3, 0), tid() + 8);
	// loaders that map to read or to write first: what was touched before the mprotect() and what was not fit together
	f.len = f.file - PG;
	for (int i = 0; i < 2; i++) {
		text = view(PROT_READ | (i ? PROT_WRITE : 0), MAP_PRIVATE, NULL);
		*(volatile char *)(text + (i ? 0 : f.len - 1));
		mprotect(text, f.len, PROT_READ | PROT_EXEC);
		WANT("a mapping that became executable later", AT(f_site)(3, 0), tid() + 8);
	}
}

static void probe_other(void) { load(); for (int i = 0; i < ARM; i++) WANT("the new contents", AT(f_site)(3, 0), tid() + 9); }
static void probe_replaced(void)
{
	int fd = open(f.path, O_RDWR);
	long r;

	load();
	for (int i = 0; i < ARM; i++)
		WANT("the old contents", AT(f_site)(3, 0), tid() + 8);
	if (pwrite(fd, c_other, e_other - c_other, PG) != e_other - c_other)
		_exit(94);
	close(fd);
	child(probe_other);
	r = AT(f_site)(3, 0) - tid();	// which of the two it sees is not said anywhere
	WANT("the contents of one of the two files", r == 8 || r == 9, 1);
}

static pid_t tracee(void)	// a child that stops, calls the site and ends with 0 when the result is right
{
	pid_t k = fork();

	if (!k) {
		alarm(10);
		ptrace(PTRACE_TRACEME, 0, 0, 0);
		raise(SIGSTOP);
		_exit(AT(f_site)(3, 0) != tid() + 8);
	}
	waitpid(k, NULL, 0);
	return k;
}
static void probe_debugger(void)
{
	long at, old;
	struct user_regs_struct r;
	const char *stops[] = { f_x, f_mid, f_sys, f_after };
	int st = 0;
	pid_t k;

	arm_site();
	k = tracee();
	for (int i = 0; i < 4; i++) {
		at = (long)AT(stops[i]);
		old = ptrace(PTRACE_PEEKTEXT, k, at, 0);
		WANT("what the debugger reads: other bytes", memcmp(&old, stops[i], 8), 0);
		ptrace(PTRACE_POKETEXT, k, at, (old & ~0xffL) | 0xcc);
		ptrace(PTRACE_CONT, k, 0, 0);
		waitpid(k, &st, 0);
		WANT("the breakpoint: signal", WIFSTOPPED(st) ? WSTOPSIG(st) : -st, SIGTRAP);
		if (!WIFSTOPPED(st))
			return;
		ptrace(PTRACE_GETREGS, k, 0, &r);
		WANT("the breakpoint: address", r.rip - at, 1);
		r.rip = at;
		ptrace(PTRACE_SETREGS, k, 0, &r);
		ptrace(PTRACE_POKETEXT, k, at, old);
	}
	ptrace(PTRACE_CONT, k, 0, 0);
	waitpid(k, &st, 0);
	WANT("the end after the breakpoints", st, 0);
}

static void probe_step(void)	// each step ends at the next instruction of the file
{
	const char *path[] = { f_site, f_x, f_mid, f_sys, f_after, f_after2, f_after2 + 2 };
	struct user_regs_struct r;
	int st = 0, on = 0, steps = 0;
	pid_t k;

	arm_site();
	k = tracee();
	while (steps++ < 20000 && !ptrace(PTRACE_SINGLESTEP, k, 0, 0) && waitpid(k, &st, 0) == k && WIFSTOPPED(st) && on < 7) {
		ptrace(PTRACE_GETREGS, k, 0, &r);
		if (on || (long)r.rip == (long)AT(f_site)) {
			WANT("a step: the offset of the next instruction", (long)r.rip - (long)text, path[on] - f.code);
			on++;
		}
	}
	WANT("steps in the site", on, 7);
	if (WIFSTOPPED(st)) {
		ptrace(PTRACE_CONT, k, 0, 0);
		waitpid(k, &st, 0);
	}
	WANT("the end after the steps", st, 0);
}

static int rewritten(void)	// how many sites of these files /proc/inproc_sites names
{
	FILE *p = fopen("/proc/inproc_sites", "r");
	char l[160];
	int n = 0;

	while (p && fgets(l, sizeof(l), p))
		n += !strncmp(l, "enter-", 6);
	if (p)
		fclose(p);
	return p ? n : -1;
}

#define C(n) c_##n, e_##n
static const struct { const char *name, *code, *end; void (*arm)(void), (*probe)(void); int rounds; } cases[] = {
	{ "restorer", C(restorer), arm_restorer, probe_restorer, 1 },
	{ "enter", C(enter), arm_enter, probe_enter, 1 },
	{ "padding", C(padding), probe_padding, probe_padding, 1 },
	{ "lookalike", C(lookalike), probe_lookalike, probe_lookalike, 1 },
	{ "signals", C(enter), NULL, probe_signals, 1 },
	{ "live", C(enter), NULL, probe_live, 100 },
	{ "views", C(enter), arm_site, probe_views, 1 },
	{ "stale", C(enter), NULL, probe_stale, 1 },
	{ "twice", C(enter), arm_site, probe_twice, 1 },
	{ "replaced", C(enter), NULL, probe_replaced, 1 },
	{ "debugger", C(enter), NULL, probe_debugger, 1 },
	{ "step", C(enter), NULL, probe_step, 1 },
};

int textpatch_check(const char *line)
{
	char only[32] = "";
	int failed = 0, n;

	sscanf(line, "textpatch %31s", only);
	mkdir("/patch", 0755);
	if (mount("patch", "/patch", "tmpfs", 0, NULL))
		return 1;
	for (unsigned i = 0; i < sizeof(cases) / sizeof(*cases); i++)
		for (int fixed = 0; fixed < 2; fixed++) {
			if (*only && strcmp(only, cases[i].name))
				continue;
			bad = 0;
			for (int r = 0; r < cases[i].rounds && !bad; r++) {
				if (make(cases[i].name, cases[i].code, cases[i].end, fixed))
					return 1;
				if (cases[i].arm)
					child(cases[i].arm);
				child(cases[i].probe);
			}
			printf("podos-boot: textpatch: %s-%s: %s\n", cases[i].name, fixed ? "exec" : "dyn", bad ? "FAIL" : "ok");
			failed += bad;
		}
	n = rewritten();
	printf("podos-boot: textpatch: %d failed, %d sites of enter rewritten\n", failed, n);
	fflush(stdout);
	umount2("/patch", MNT_DETACH);
	// a kernel that rewrites nothing would pass all of it
	return failed || (n == 0 && !*only);
}
#endif
