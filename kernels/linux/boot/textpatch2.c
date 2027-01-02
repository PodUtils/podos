// SPDX-License-Identifier: 0BSD
// More cases of textpatch.c, from the review of the patches of T-127 to T-129.
//
//   exact     a signal at exactly each instruction before and in a site, also
//             on a jump of the program that leads to a site: the handler sees
//             that address, and the program goes on there
//   flags     a system call keeps the flags and leaves them in %r11
//   nesting   10000 steps of a debugger over one syscall that is a short jump
//   caves     a program of 600 KiB whose stubs lie between its functions: no
//             two stubs in one place
//   split     an instruction across two pages, and a process has its own copy
//             of one of them
//   own       a process has its own copy of the page where the stubs go
//   part      a process has put other memory over that page
//   cut       the same, or munmap or mprotect, after the sites were rewritten
//   control   system calls with the alignment check and the direction flag
//             set, under signals: the machine goes on
//   cached    600 programs whose files stay: the last one gets room for stubs
//   dontneed  MADV_DONTNEED on a mapping to read: the bytes of the file again
//   many      2000 programs, one after the other: each gets room for its stubs
//   hog       a process that only reads the file does not stop the rewriting
//   writable  a program that makes its text writable finds its own code there
//   emulator  a static program that maps the text to run and only reads it
//   asfile    a program with personality flag 0x10000000 keeps unchanged text
#define _GNU_SOURCE
#ifdef __x86_64__
#include "textpatch.h"

CODE(tail, FILL L(t_far) " mov $3, %edi\n" L(t_jmp) " jmp f_copy\n" FILL
	L(f_copy) " mov $186, %edx\n" L(t_mid) " mov %edx, %eax\n" L(t_sys) " syscall\n" L(t_after) " add %edi, %eax\n ret\n" FILL);
// flags(want): the flags behind the call; r11(want): %r11 there
CODE(flags, FILL
	L(g_flags) " push %rdi\n popfq\n mov $186, %eax\n syscall\n pushfq\n cld\n pop %rax\n ret\n" FILL
	L(g_r11) " push %rdi\n popfq\n mov $186, %eax\n syscall\n cld\n mov %r11, %rax\n ret\n" FILL);
// no instruction of 5 bytes before the syscall, and breakpoints behind the end
CODE(hop, FILL " .balign 16, 0x90\n" L(h_site) " mov %esi, %eax\n" L(h_sys) " syscall\n" L(h_after) " ret\n .fill 11, 1, 0xcc\n" FILL);
// control(flags, nr, a1, a2, a3, a4): the call with these flags, and clean ones after it
CODE(control, FILL L(a_call) " mov %rsi, %rax\n mov %rdi, %r11\n mov %rdx, %rdi\n mov %rcx, %rsi\n mov %r8, %rdx\n mov %r9, %r10\n"
	" push %r11\n popfq\n .byte 0x48, 0x8d, 0x80, 0, 0, 0, 0\n" L(a_sys) " syscall\n push $0x202\n popfq\n ret\n" FILL);
extern const char a_call[], a_sys[], t_far[], t_jmp[], f_copy[], t_mid[], t_sys[], t_after[], g_flags[], g_r11[], h_site[], h_sys[], h_after[];

static volatile long go_to, seen;
static void to_there(int s, siginfo_t *si, void *u)	// goes on at go_to, with SIGUSR2 waiting: it comes at that address
{
	(void)s, (void)si;
	raise(SIGUSR2);
	((ucontext_t *)u)->uc_mcontext.gregs[REG_RIP] = go_to;
	((ucontext_t *)u)->uc_mcontext.gregs[REG_RDI] = 3;
	((ucontext_t *)u)->uc_mcontext.gregs[REG_RDX] = 186;
	((ucontext_t *)u)->uc_mcontext.gregs[REG_RAX] = 186;
}
static void note_ip(int s, siginfo_t *si, void *u)
{
	(void)s, (void)si;
	seen = ((ucontext_t *)u)->uc_mcontext.gregs[REG_RIP];
}
// Runs the program from sym on: the signal comes in raise(), whose caller is left. The ret of the code comes back here.
__attribute__((noinline)) static long run_from(const char *sym)
{
	long r;

	go_to = (long)AT(sym);
	seen = 0;
	__asm__ volatile("sub $128, %%rsp\n lea 1f(%%rip), %%rax\n push %%rax\n mov $39, %%eax\n syscall\n mov %%eax, %%edi\n mov $10, %%esi\n"
			 "mov $62, %%eax\n syscall\n ud2\n1: add $128, %%rsp\n"
			 : "=a" (r) : : "rcx", "rdx", "rdi", "rsi", "r8", "r9", "r10", "r11", "memory", "cc");
	return r;
}
static void probe_exact(void)
{
	const char *at[] = { t_far, t_jmp, f_copy, t_mid, t_sys };
	struct sigaction a = { .sa_sigaction = to_there, .sa_flags = SA_SIGINFO }, b = { .sa_sigaction = note_ip, .sa_flags = SA_SIGINFO };

	sigaddset(&a.sa_mask, SIGUSR2);
	sigaction(SIGUSR1, &a, 0);
	sigaction(SIGUSR2, &b, 0);
	load();
	for (int i = 0; i < ARM; i++)
		WANT("the site", AT(t_far)(0, 0), tid() + 3);
	for (int i = 0; i < 5; i++) {
		WANT("the result after a signal", run_from(at[i]), tid() + 3);
		WANT("the address in the handler", seen - (long)text, at[i] - f.code);
	}
}

static void probe_flags(void)
{
	static const long sets[] = { 0x202, 0x203, 0x206, 0x212, 0x242, 0x282, 0xa02, 0xad7, 0x602 };	// each arithmetic flag, all, DF

	load();
	for (int i = 0; i < ARM; i++) {
		AT(g_flags)(0x202, 0);
		AT(g_r11)(0x202, 0);
	}
	for (unsigned i = 0; i < sizeof(sets) / sizeof(*sets); i++) {
		WANT("the flags behind the call", AT(g_flags)(sets[i], 0) & 0xed5, sets[i] & 0xed5);
		WANT("%r11 behind the call", AT(g_r11)(sets[i], 0) & 0xed5, sets[i] & 0xed5);
	}
}

static long hop_right(void) { return AT(h_site)(0, SYS_gettid) == tid(); }
static void probe_nesting(void)
{
	struct user_regs_struct r;
	int st = 0, i;
	long wrong = 0;
	pid_t k;

	load();
	for (i = 0; i < ARM; i++)
		WANT("the site", AT(h_site)(0, SYS_gettid), tid());
	k = tracee(hop_right);
	ptrace(PTRACE_GETREGS, k, 0, &r);
	for (i = 0; i < 10000 && !bad; i++) {
		struct user_regs_struct s = r;

		s.rip = (long)AT(h_sys);
		s.rax = SYS_gettid;
		s.orig_rax = -1;
		if (ptrace(PTRACE_SETREGS, k, 0, &s) || ptrace(PTRACE_SINGLESTEP, k, 0, 0) || waitpid(k, &st, 0) != k || !WIFSTOPPED(st))
			break;
		ptrace(PTRACE_GETREGS, k, 0, &s);
		wrong += (long)s.rip != (long)AT(h_after) || (long)s.rax != k;
	}
	WANT("steps over the syscall", i, 10000);
	WANT("steps that ended elsewhere or with another result", wrong, 0);
	kill(k, SIGKILL);
	waitpid(k, &st, 0);
}

// Programs that are made here: functions of 64 bytes, "mov $186, %eax; syscall; add $i, %eax; ret", and breakpoints
#define BIG (600L << 10)
static char big[BIG];
static void put(long at, int i)
{
	static const char code[] = "\xb8\xba\0\0\0\x0f\x05\x05";

	memcpy(big + at, code, 8);
	memcpy(big + at + 8, &i, 4);
	big[at + 12] = (char)0xc3;
}
static void put_long(long at, int i)	// 33 bytes of moves before the syscall: its stub fits into no gap
{
	put(at, i);
	memmove(big + at + 38, big + at + 5, 8);	// syscall; add $i, %eax; ret
	for (int k = 5; k < 38; k += 3)
		memcpy(big + at + k, "\x48\x89\xff", 3);
}
static long call_at(long at) { return ((fn)(text + at))(0, 0) - tid(); }
// Two parts of 256 KiB, each with 30 functions that have a gap of 40 breakpoints behind them, and 10 long ones
#define SMALL(i) ((i) % 2 * (300L << 10) + (i) / 2 * 64)
#define LONG(i) (SMALL(i) + 8192)
static void probe_caves(void)
{
	load();
	for (int i = 0; i < 80; i++)	// a long one after each small one, up to 20: the kernel looks for more room again and again
		for (int n = 0; n < ARM; n++) {
			if (i < 60)
				WANT("a function", call_at(SMALL(i)), i);
			if (i < 20)
				WANT("a long function", call_at(LONG(i ^ 1)), 100 + (i ^ 1));
		}
	for (int i = 0; i < 60; i++)
		WANT("a function, after all of them", call_at(SMALL(i)), i);
}
static void prepare_caves(void)
{
	for (long i = 0; i + 6 <= BIG; i += 6)
		memcpy(big + i, "\x81\xc1\x44\x33\x22\x11", 6);
	for (int i = 0; i < 60; i++) {
		put(SMALL(i), i);
		memset(big + SMALL(i) + 13, 0xcc, 43);
	}
	for (int i = 0; i < 20; i++)
		put_long(LONG(i), 100 + i);
}

// A process that runs the program, and then gets an own copy of the page at own; others make the function at far a site.
static long far, own, far_is, over;
static void far_arm(void) { load(); for (int i = 0; i < ARM; i++) WANT("the function", call_at(far), far_is); }
static void own_page(void)
{
	int go[2], ready[2], st = 0;
	char c = 0;
	pid_t k;

	if (pipe(go) || pipe(ready))
		_exit(97);
	k = fork();
	if (!k) {
		alarm(10);
		load();
		for (int i = 0; i < ARM; i++)
			WANT("the first function", call_at(0), 0);
		if (over) {
			static char copy[PG];

			memcpy(copy, text + own, PG);
			mmap(text + own, PG, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0);
			memcpy(text + own, copy, PG);
		}
		mprotect(text + own, PG, PROT_READ | PROT_WRITE | PROT_EXEC);
		*(volatile char *)(text + own + PG - 1) = 1;
		mprotect(text + own, PG, PROT_READ | PROT_EXEC);
		if (write(ready[1], &c, 1) != 1 || read(go[0], &c, 1) != 1)
			_exit(98);
		for (int i = 0; i < 3; i++)
			WANT("the function, with one page of its own", call_at(far), far_is);
		fflush(stdout);
		_exit(bad);
	}
	if (read(ready[0], &c, 1) != 1)
		_exit(96);
	child(far_arm);
	if (write(go[1], &c, 1) != 1)
		_exit(95);
	waitpid(k, &st, 0);
	WANT("the end of the process with the copy", st, 0);
}
#define SPLIT (2 * PG - 2)	// 2 bytes of the mov are in the second page
static void probe_split(void) { far = SPLIT, own = 2 * PG, far_is = 7, over = 0; own_page(); }
static void probe_part(void) { far = 64, own = PG, far_is = 2, over = 1; own_page(); }
static void probe_own(void) { far = 64, own = PG, far_is = 2, over = 0; own_page(); }	// the second page is the last one, with the stubs

// Cut or replace the end of a rewritten text (munmap, MAP_FIXED anon, mprotect non-exec), and verify same-file remap keeps sites.
static void probe_cut(void)
{
	far = 64, far_is = 2;
	child(far_arm);
	load();
	WANT("the whole text", call_at(far), far_is);
	WANT("same-file MAP_FIXED remap", view(PROT_READ | PROT_EXEC, MAP_PRIVATE | MAP_FIXED, text) == text, 1);
	WANT("call after same-file remap", call_at(far), far_is);
	WANT("munmap()", munmap(text + PG, PG), 0);
	for (int i = 0; i < 3; i++)
		WANT("a text whose end is gone", call_at(far), far_is);
	load();
	WANT("the whole text again", call_at(far), far_is);
	WANT("mmap() anon over end", mmap(text + PG, PG, PROT_READ, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0) == text + PG, 1);
	for (int i = 0; i < 3; i++)
		WANT("a text with other memory over its end", call_at(far), far_is);
	load();
	WANT("mprotect() end non-exec", mprotect(text + PG, PG, PROT_READ), 0);
	for (int i = 0; i < 3; i++)
		WANT("a text with non-exec end", call_at(far), far_is);
}

static void arm_far(void) { load(); for (int i = 0; i < ARM; i++) WANT("the site", AT(f_site)(3, 0), tid() + 8); }
static void probe_dontneed(void)
{
	char *p = view(PROT_READ, MAP_PRIVATE, NULL);

	for (int i = 0; i < 2; i++) {
		WANT("a mapping to read: other bytes", memcmp(p, f.code, f.len), 0);
		WANT("madvise()", madvise(p, (f.len + PG - 1) & -PG, MADV_DONTNEED), 0);
	}
	WANT("after MADV_DONTNEED: other bytes", memcmp(p, f.code, f.len), 0);
}

static long sites(void)	// all that were rewritten
{
	FILE *p = fopen("/proc/inproc", "r");
	char l[200], *a;
	long n = 0, v[3] = { 0 };

	while (p && fgets(l, sizeof(l), p))
		if ((a = strstr(l, "syscall sites: "))) {
			sscanf(a, "syscall sites: %*s %ld pad %ld inline %ld", &v[0], &v[1], &v[2]);
			n = v[0] + v[1] + v[2];
		}
	if (p)
		fclose(p);
	return n;
}
static void one_program(void)
{
	text = view(PROT_READ | PROT_EXEC, MAP_PRIVATE, f.fixed ? (char *)FIXED + PG : NULL);
	for (int i = 0; i < 40; i++)
		for (int n = 0; n < 20; n++)
			WANT("a function of a program", call_at(i * 64), i);
	munmap(text, f.len);
}
static void probe_many(void)
{
	long before;

	alarm(60);
	for (int i = 0; i < 2000 && !bad; i++) {
		if (make("many", big, big + 40 * 64, f.fixed))
			_exit(93);
		one_program();
	}
	make("many", big, big + 40 * 64, f.fixed);
	before = sites();
	one_program();
	WANT("sites of the last program that were rewritten", sites() - before > 20, 1);
}

static void probe_cached(void)	// the files of make() get another name each, and stay
{
	static char name[32];
	long before = 0;

	alarm(60);
	for (int i = 0; i < 600 && !bad; i++) {
		snprintf(name, sizeof(name), "cached%d", i);
		if (make(name, big, big + 40 * 64, f.fixed))
			_exit(93);
		if (i == 599) {
			usleep(1200000);	// what was in use a moment ago keeps its room
			before = sites();
		}
		one_program();
	}
	WANT("sites of the last program that were rewritten", sites() - before > 20, 1);
}

typedef long (*call6)(long, long, long, long, long, long);
static volatile long *count;	// shared: 0 calls that are done, 1 handlers, 2 signals sent
static void counted(int s) { (void)s; count[1]++; }
static void too_long(int s)
{
	(void)s;
	printf("podos-boot: textpatch: control-%s: no end in 60 s: %ld calls, %ld handlers, %ld signals\n",
	       f.fixed ? "exec" : "dyn", count[0], count[1], count[2]);
	fflush(stdout);
	_exit(1);
}
static void probe_control(void)
{
	static const long sets[] = { 0x40202, 0x602, 0x40602, 0x4202 };	// AC, DF, both, NT
	struct itimerval it = { { 0, 150 }, { 0, 150 } };
	struct sigaction a = { .sa_handler = counted, .sa_flags = SA_RESTART };
	char odd[256] __attribute__((aligned(8)));
	call6 call;
	pid_t k;

	count = mmap(NULL, PG, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
	signal(SIGALRM, too_long);
	alarm(60);
	load();
	call = (call6)AT(a_call);
	strcpy(odd + 1, "/proc/self/stat");
	sigaction(SIGUSR1, &a, 0);
	setitimer(ITIMER_PROF, &it, 0);
	signal(SIGPROF, SIG_IGN);
	k = fork();	// signals from the other CPU, while the parent goes in and out of the kernel
	if (!k)
		// 16 signals, a bit later each time, then a wait until a call is done. Without that wait the next signal
		// can always be there before the handler is done. The program then does not run, and the time says nothing.
		for (pid_t p = getppid(); getppid() == p;) {
			long done = count[0];

			for (volatile long d = count[2]++ % 64 * 8; d > 0; d--)
				;
			kill(p, SIGUSR1);
			while (count[2] % 16 == 0 && count[0] == done && getppid() == p)
				;
		}
	for (int n = 0; n < 4; n++)
		for (time_t end = time(0) + 2; time(0) < end;)
			for (int i = 0; i < 200; i++) {
				long fd = call(sets[n], SYS_openat, AT_FDCWD, (long)(odd + 1), O_RDONLY, 0);

				WANT("read() with these flags", call(sets[n], SYS_read, fd, (long)(odd + 33), 101, 0) > 20, 1);
				WANT("close() with these flags", call(sets[n], SYS_close, fd, 0, 0, 0), 0);
				count[0] += 3;
				if (bad)
					goto out;
			}
out:
	kill(k, SIGKILL);
	waitpid(k, 0, 0);
	printf("podos-boot: textpatch: control-%s: %ld calls, %ld signals\n", f.fixed ? "exec" : "dyn", count[0], count[1]);
}

static void probe_hog(void)
{
	long before = sites();
	char *p;

	load();		// or the reader would get the page cache
	p = view(PROT_READ, MAP_PRIVATE, NULL);

	WANT("the reader: other bytes", memcmp(p, f.code, f.len), 0);
	child(arm_far);
	WANT("a site rewritten beside a reader", sites() - before, 1);
	WANT("the reader, after that: other bytes", memcmp(p, f.code, f.len), 0);
}

static void probe_writable(void)
{
	char *page;

	arm_far();
	page = (char *)((long)AT(f_after) & -PG);
	WANT("mprotect()", mprotect(page, PG, PROT_READ | PROT_WRITE | PROT_EXEC), 0);
	WANT("the code that it finds: other bytes", memcmp((void *)AT(f_site), f_site, 32), 0);
	((char *)AT(f_after))[2] = 9;	// add $5 becomes add $9
	WANT("the site after its change", AT(f_site)(3, 0), tid() + 12);
	mprotect(page, PG, PROT_READ | PROT_EXEC);
	WANT("the site after its change, not writable", AT(f_site)(3, 0), tid() + 12);
	child(arm_far);
}

static void own_code(void)	// a program that has asked for its text as the file has it
{
	char *copy = mmap(NULL, 4 * PG, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

	arm_far();
	WANT("the text after 40 calls: other bytes", memcmp(text, f.code, f.len), 0);
	memcpy(copy, text, f.len);
	WANT("a copy of the function", ((fn)(copy + (f_site - f.code)))(3, 0), tid() + 8);
}

static void probe_asfile(void)
{
	child(arm_far);		// others run the changed text
	WANT("personality()", syscall(SYS_personality, 0x10000000) < 0, 0);
	own_code();
	child(own_code);	// a child keeps the flag
}

static void probe_emulator(void)	// this program is static: what it maps to run, it has not run yet
{
	load();
	WANT("a text that did not run here: other bytes", memcmp(text, f.code, f.len), 0);
	arm_far();
}

const struct tp_case more_cases[] = {
	{ "exact", c_tail, e_tail, NULL, probe_exact, 1 },
	{ "flags", c_flags, e_flags, NULL, probe_flags, 1 },
	{ "nesting", c_hop, e_hop, NULL, probe_nesting, 1 },
	{ "caves", big, big + BIG, NULL, probe_caves, 1 },
	{ "split", big, big + 3 * PG, NULL, probe_split, 1 },
	{ "own", big, big + PG + 100, NULL, probe_own, 1 },
	{ "part", big, big + PG + 100, NULL, probe_part, 1 },
	{ "cut", big, big + PG + 100, NULL, probe_cut, 1 },
	{ "dontneed", c_enter, e_enter, arm_far, probe_dontneed, 1 },
	{ "many", big, big + 40 * 64, NULL, probe_many, 1 },
	{ "cached", big, big + 40 * 64, NULL, probe_cached, 1 },
	{ "control", c_control, e_control, NULL, probe_control, 1 },
	{ "hog", c_enter, e_enter, NULL, probe_hog, 1 },
	{ "writable", c_enter, e_enter, NULL, probe_writable, 1 },
	{ "emulator", c_enter, e_enter, arm_far, probe_emulator, 1 },
	{ "asfile", c_enter, e_enter, NULL, probe_asfile, 1 },
	{ 0 },
};

void tp_prepare(const char *name)	// the contents of the programs that are made here
{
	prepare_caves();
	if (!strcmp(name, "split"))
		put(SPLIT, 7);
	if (!strcmp(name, "many") || !strcmp(name, "cached"))
		for (int i = 0; i < 40; i++)
			put(i * 64, i);
}
#endif
