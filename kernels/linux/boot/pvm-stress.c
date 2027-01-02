// SPDX-License-Identifier: 0BSD
// The test "stress" of pvm-nested.sh: the memory of a guest changes while its
// vCPU is in the switcher, and a guest that sends anything (T-116). A fault shows
// in the kernel log of the host. Result lines: "podos-pvm: stress NAME: ok".
#define _GNU_SOURCE
#include "pvm-tests.h"
#include "pvm-vm.h"

#include <errno.h>
#include <linux/perf_event.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static double now(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec + t.tv_nsec / 1e9;
}

static int stop;

// The vCPU goes from user mode to supervisor mode and back in the switcher, which
// writes the PVCS each time and never comes to the host for it.
static void spin_setup(struct vm *v)
{
	vm_setup(v);
	vm_call(v, HC_WRMSR, LSTAR, G_FAST, 0, NULL);
}

static void *spin(void *arg)
{
	struct vm *v = arg;
	unsigned long starts = 0;

	pin(1);
	while (!__atomic_load_n(&stop, __ATOMIC_ACQUIRE)) {
		int end = vm_user(v, 0x33, G_USER + 0x100);

		while (end == END_SIGNAL && !__atomic_load_n(&stop, __ATOMIC_ACQUIRE))
			end = vm_run(v);
		// The PVCS was gone: tell the vCPU again where it is.
		if (end != END_SIGNAL && !__atomic_load_n(&stop, __ATOMIC_ACQUIRE))
			spin_setup(v);
		starts++;
	}
	return (void *)starts;
}

// The slot of the PVCS gets and loses dirty logging, goes away and comes back,
// and the host takes its page away.
static int slots(void)
{
	pthread_t t;
	struct vm v;
	double end;
	sigset_t alarm;
	void *starts = NULL;
	unsigned long n = 0;

	if (vm_open(&v))
		return 1;
	__atomic_store_n(&stop, 0, __ATOMIC_RELEASE);
	alarm_on(5000);
	spin_setup(&v);
	pthread_create(&t, NULL, spin, &v);
	// The signal is for the thread of the vCPU.
	sigemptyset(&alarm);
	sigaddset(&alarm, SIGALRM);
	pthread_sigmask(SIG_BLOCK, &alarm, NULL);
	pin(2);
	for (end = now() + 6; now() < end; n++) {
		vm_slot(&v, 1, G_PVCS, 4096, n & 1 ? KVM_MEM_LOG_DIRTY_PAGES : 0);
		if (n % 16 == 7) {
			vm_slot(&v, 1, G_PVCS, 0, 0);
			vm_slot(&v, 1, G_PVCS, 4096, 0);
		}
		if (n % 4 == 3)
			madvise(v.mem + G_PVCS, 4096, MADV_DONTNEED);
	}
	__atomic_store_n(&stop, 1, __ATOMIC_RELEASE);
	pthread_join(t, &starts);
	alarm_on(0);
	pthread_sigmask(SIG_UNBLOCK, &alarm, NULL);
	unpin();
	vm_close(&v);
	printf("podos-pvm: stress slots: %lu changes, %lu starts of the vCPU\n", n, (unsigned long)starts);
	return n == 0 || starts == NULL;
}

static void *sleeper(void *arg)
{
	for (;;)
		pause();
	return arg;
}

static void *run_forever(void *arg)
{
	pin(1);
	vm_user(arg, 0x33, G_USER + 0x100);
	for (;;)
		vm_run(arg);
	return NULL;
}

// The VMM of a round. SIGKILL goes to one thread after the other, and that of
// the vCPU is the last: the others give the host time to take the memory.
static void victim(int *ready)
{
	enum { SLEEPERS = 300 };
	pthread_attr_t small;
	pthread_t t;
	struct vm v;

	if (vm_open(&v))
		_exit(1);
	spin_setup(&v);
	pthread_attr_init(&small);
	pthread_attr_setstacksize(&small, 16384);
	for (int i = 0; i < SLEEPERS; i++)
		pthread_create(&t, &small, sleeper, NULL);
	pthread_create(&t, NULL, run_forever, &v);
	__atomic_store_n(ready, 1, __ATOMIC_SEQ_CST);
	sleeper(NULL);
}

static void *take_memory(void *arg)
{
	int fd = *(int *)arg;
	long r;

	pin(2);
	// EINVAL: the process has no SIGKILL yet.
	do
		r = syscall(SYS_process_mrelease, fd, 0);
	while (r < 0 && errno != ESRCH);
	return r == 0 ? arg : NULL;
}

// process_mrelease() takes the memory of a VMM as soon as it has a SIGKILL. The
// vCPU can still be in the switcher, which then writes to a page of another owner.
static int reap(void)
{
	enum { ROUNDS = 40 };
	int took = 0;

	for (int i = 0; i < ROUNDS; i++) {
		int *ready = mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
		pid_t pid = fork();
		void *got = NULL;
		pthread_t t;
		int fd, st;
		double end;

		if (pid == 0)
			victim(ready);
		fd = (int)syscall(SYS_pidfd_open, pid, 0);
		for (end = now() + 10; now() < end && !__atomic_load_n(ready, __ATOMIC_SEQ_CST);)
			usleep(1000);
		pthread_create(&t, NULL, take_memory, &fd);
		pin(3);
		usleep(20000);
		syscall(SYS_pidfd_send_signal, fd, SIGKILL, NULL, 0);
		pthread_join(t, &got);
		took += got != NULL;
		waitpid(pid, &st, 0);
		close(fd);
		munmap(ready, 4096);
	}
	unpin();
	printf("podos-pvm: stress reap: the host took the memory first in %d of %d rounds\n", took, ROUNDS);
	return took == 0;
}

static uint64_t seed;

static uint64_t rnd(void)
{
	seed ^= seed << 13;
	seed ^= seed >> 7;
	seed ^= seed << 17;
	return seed;
}

// A value that a check can get wrong: an edge, an address, or any.
static uint64_t odd(void)
{
	static const uint64_t edge[] = {0, 1, 2, 3, 8, 0x10, 0x23, 0x2b, 0x33, 0x63, 0x73, 0xfff8, 0xffff,
		G_TOP, G_TOP2, G_PVCS, G_CALL, G_RETU, G_USER, G_SIZE, 0x7ffffffff000, 0x800000000000,
		0xffff800000000000, 0xffff888000000000, 0xffffffff81000000, 0xfffffe0000000000,
		0xff11000000000000, 1ull << 36, 1ull << 40, 1ull << 52, 1ull << 63, ~0ull};
	uint64_t v = edge[rnd() % (sizeof(edge) / sizeof(edge[0]))];

	switch (rnd() % 4) {
	case 0: return v;
	case 1: return v + (rnd() % 17) - 8;
	case 2: return v ^ 1ull << (rnd() % 64);
	default: return rnd() >> (rnd() % 64);
	}
}

static void fuzz_step(struct vm *v)
{
	static const uint32_t msr[] = {0xc0000080, STAR, LSTAR, 0xc0000083, 0xc0000084, 0xc0000100, 0xc0000101,
		0xc0000102, 0xc0000103, PVM_RANGE, PVM_PVCS, PVM_ENTRY, PVM_RETU, 0x140, 0xce, 0x1b, 0x1d9, 0x3a,
		0x48, 0x49, 0xda0, 0x6a0, 0x6a2, 0x174, 0x175, 0x176, 0x277, 0xc0010015, 0x4b564d00, 0x4b564d01};
	struct pvcs *p = vm_pvcs(v);
	int i;

	switch (rnd() % 8) {
	case 0: case 1: case 2:
		vm_call(v, HC_WRMSR, msr[rnd() % (sizeof(msr) / sizeof(msr[0]))], odd(), 0, NULL);
		break;
	case 3:
		vm_call(v, HC_LOAD_PGTBL + rnd() % 10, odd(), odd(), odd(), NULL);
		break;
	case 6: // TLB invalidation and linear-address range edge cases (0055..0057)
		if (rnd() & 1)
			vm_call(v, HC_TLB_INVLPG, odd(), 0, 0, NULL);
		else if (rnd() & 1)
			vm_call(v, HC_TLB_FLUSH_CURRENT, 0, 0, 0, NULL);
		else
			vm_call(v, HC_WRMSR, PVM_RANGE, odd(), 0, NULL);
		break;
	case 4: // a halted vCPU waits for a signal; the TLS entries need the present bit
		vm_call(v, HC_LOAD_TLS, odd() | 1ull << 47, odd() | 1ull << 47 | 1ull << 54, odd(), NULL);
		vm_call(v, HC_LOAD_GS, rnd() & 0xff, 0, 0, NULL);
		break;
	case 5: { // any instruction in supervisor mode goes to the emulator
		struct kvm_regs r = {.rip = G_STACK, .rsp = odd(), .rflags = odd(), .rax = odd(), .rcx = odd(),
				     .rdx = odd(), .rbx = odd(), .rsi = odd(), .rdi = odd()};
		static const uint8_t op[][3] = {{0x0f, 0x01, 0x10}, {0x0f, 0x01, 0x18}, {0x0f, 0x22, 0xc0}, {0x0f, 0x22, 0xd8},
			{0x0f, 0x22, 0xe0}, {0x0f, 0x23, 0xf8}, {0x0f, 0x23, 0xc0}, {0x0f, 0x30, 0x90}, {0x0f, 0x32, 0x90},
			{0x8e, 0xd0, 0x90}, {0x8e, 0xe8, 0x90}, {0x48, 0xcf, 0x90}, {0x48, 0xcb, 0x90}, {0x0f, 0x00, 0xd0},
			{0x0f, 0x00, 0xd8}, {0x0f, 0x07, 0x90}, {0x0f, 0x35, 0x90}, {0x0f, 0x34, 0x90}, {0xcd, 0x80, 0x90}};

		i = (int)(rnd() % (sizeof(op) / sizeof(op[0])));
		((uint64_t *)(v->mem + G_PT))[G_STACK >> 12] = G_STACK | 3;
		memcpy(v->mem + G_STACK, op[i], 3);
		memcpy(v->mem + G_STACK + 3, "\xe6\x10\xeb\xfe", 4);
		if (!ioctl(v->vcpu, KVM_SET_REGS, &r))
			vm_run(v);
		break;
	}
	default: { // the return to user mode with any frame
		struct kvm_regs r = {.rip = G_RETU, .rsp = odd(), .rflags = 2};

		p->user_cs = rnd() & 1 ? 0x33 : (uint16_t)odd();
		p->user_ss = rnd() & 1 ? 0x2b : (uint16_t)odd();
		p->vector = rnd() & 3 ? 0x100 : (uint16_t)odd();
		p->gsbase = odd();
		p->eflags = (uint32_t)odd();
		p->rip = rnd() & 1 ? G_USER : odd();
		p->rcx = rnd() & 1 ? p->rip : odd();
		p->r11 = rnd() & 1 ? 0x202 : odd();
		if (!ioctl(v->vcpu, KVM_SET_REGS, &r))
			vm_run(v);
	}
	}
}

static int fuzz(void)
{
	unsigned long steps = 0, vms = 0;
	double end = now() + 12;
	int before = log_faults(0);

	for (seed = 0x9e3779b97f4a7c15; now() < end; vms++) {
		struct vm v;
		uint64_t start = seed;

		if (!vm_open(&v)) {
			vm_setup(&v);
			alarm_on(500);
			for (int i = 0; i < 40; i++, steps++)
				fuzz_step(&v);
			alarm_on(0);
		}
		vm_close(&v);
		if (log_faults(0) != before) {
			printf("podos-pvm: stress fuzz: a fault of the host after VM %lu, seed %#llx\n", vms, (unsigned long long)start);
			break;
		}
	}
	printf("podos-pvm: stress fuzz: %lu steps in %lu guests\n", steps, vms);
	return steps == 0;
}

// 0057: narrowing MSR_PVM_LINEAR_ADDRESS_RANGE must be refused and leave the
// active range unchanged; writing 0 or the default range succeeds.
static int range(void)
{
	struct vm v;
	uint64_t def = 0, cur = 0;
	int64_t r = -1;
	int bad = 0;

	if (vm_open(&v))
		return 1;
	vm_setup(&v);
	if (vm_msr(&v, PVM_RANGE, &def))
		bad = 1;
	if (vm_call(&v, HC_WRMSR, PVM_RANGE, 0, 0, &r) != P_CALL || r != 0 ||
	    vm_msr(&v, PVM_RANGE, &cur) || cur != def)
		bad = 1;
	if (vm_call(&v, HC_WRMSR, PVM_RANGE, def, 0, &r) != P_CALL || r != 0 ||
	    vm_msr(&v, PVM_RANGE, &cur) || cur != def)
		bad = 1;
	if (!bad) {
		uint64_t s4 = def & 0x1ff, e4 = (def >> 16) & 0x1ff;
		uint64_t s5 = (def >> 32) & 0x1ff, e5 = (def >> 48) & 0x1ff;
		uint64_t narrow[3];
		int n = 0;

		if (e4 > s4 + 1) {
			narrow[n++] = (def & ~0x1ffULL) | (s4 + 1);
			narrow[n++] = (def & ~(0x1ffULL << 16)) | ((e4 - 1) << 16);
		}
		if (v.la57 && e5 > s5 + 1)
			narrow[n++] = (def & ~(0x1ffULL << 48)) | ((e5 - 1) << 48);
		for (int i = 0; i < n; i++) {
			r = 0;
			if (vm_call(&v, HC_WRMSR, PVM_RANGE, narrow[i], 0, &r) != P_CALL ||
			    r == 0 || vm_msr(&v, PVM_RANGE, &cur) || cur != def) {
				printf("podos-pvm: stress range: narrow %#llx gave %lld, cur %#llx\n",
				       (unsigned long long)narrow[i], (long long)r, (unsigned long long)cur);
				bad = 1;
			}
		}
	}
	vm_close(&v);
	return bad;
}

// Read one 64-bit word at GVA from guest user mode via G_USER + 0x200.
static int user_read64(struct vm *v, uint64_t gva, uint64_t *val)
{
	struct pvcs *p = vm_pvcs(v);
	struct kvm_regs r = {.rip = G_RETU, .rsp = G_STACK + 0x800, .rdi = gva, .rflags = 2};

	p->user_cs = 0x33;
	p->user_ss = 0x2b;
	p->vector = 0x100;
	p->eflags = 0x202;
	p->rip = p->rcx = G_USER + 0x200;
	p->r11 = 0x202;
	if (ioctl(v->vcpu, KVM_SET_REGS, &r) || vm_run(v) != P_SYSCALL)
		return 1;
	if (ioctl(v->vcpu, KVM_GET_REGS, &r))
		return 1;
	*val = r.rax;
	return 0;
}

// Write 64 bits from guest supervisor mode so KVM traps writes to guest PTs.
static int guest_write64(struct vm *v, uint64_t gva, uint64_t val)
{
	struct kvm_regs r = {.rip = G_CALL + 0x20, .rsp = G_STACK + 0x800, .rdi = gva, .rsi = val, .rflags = 2};

	return ioctl(v->vcpu, KVM_SET_REGS, &r) || vm_run(v) != P_CALL;
}

// 0055 and 0056: PCID flush on invalid shadow root and invlpg across evicted PCIDs.
static int pcid(void)
{
	enum { G_DATA = 0x18000, G_ALT = 0x19000 };
	const uint64_t val_a = 0x1111222233334444ULL, val_b = 0x5555666677778888ULL;
	const uint64_t pte_gva = G_PT + (G_DATA >> 12) * 8;
	struct vm v;
	struct kvm_sregs s;
	uint64_t got = 0, mode;
	int bad = 0;

	if (vm_open(&v))
		return 1;
	vm_setup(&v);
	// mov (%rdi), %rax; syscall (user) and mov %rsi, (%rdi); out 0x10; jmp . (super)
	memcpy(v.mem + G_USER + 0x200, "\x48\x8b\x07\x0f\x05", 5);
	memcpy(v.mem + G_CALL + 0x20, "\x48\x89\x37\xe6\x10\xeb\xfe", 7);
	*(uint64_t *)(v.mem + G_DATA) = val_a;
	*(uint64_t *)(v.mem + G_ALT) = val_b;
	((uint64_t *)(v.mem + G_PT))[G_DATA >> 12] = G_DATA | 7;
	if (ioctl(v.vcpu, KVM_GET_SREGS, &s))
		return vm_close(&v), 1;
	s.cr4 |= 1ULL << 17; // CR4.PCIDE
	if (ioctl(v.vcpu, KVM_SET_SREGS, &s)) {
		printf("podos-pvm: stress pcid: no CR4.PCIDE, skipped\n");
		vm_close(&v);
		return 0;
	}
	mode = (uint64_t)v.la57 << 1;
	// 0055: flush PCID 1 after evicting its shadow root via other PCIDs.
	bad |= vm_call(&v, HC_LOAD_PGTBL, mode | 1, G_TOP | 1, 0, NULL) != P_CALL;
	bad |= user_read64(&v, G_DATA, &got) || got != val_a;
	for (uint64_t p = 2; p <= 7; p++)
		bad |= vm_call(&v, HC_LOAD_PGTBL, mode | 1, G_TOP2 | p, 0, NULL) != P_CALL;
	bad |= guest_write64(&v, pte_gva, G_ALT | 7);
	bad |= vm_call(&v, HC_LOAD_PGTBL, mode | 1, G_TOP | 1, 0, NULL) != P_CALL;
	bad |= user_read64(&v, G_DATA, &got) || got != val_b;
	if (bad)
		printf("podos-pvm: stress pcid: 0055 flush missed (got %#llx)\n", (unsigned long long)got);
	// 0056: populate PCIDs 1..6 (> prev_roots), remap, invlpg, return NOFLUSH to PCID 1.
	bad |= guest_write64(&v, pte_gva, G_DATA | 7);
	for (uint64_t p = 1; p <= 6; p++) {
		bad |= vm_call(&v, HC_LOAD_PGTBL, mode | 1, (p & 1 ? G_TOP : G_TOP2) | p, 0, NULL) != P_CALL;
		bad |= user_read64(&v, G_DATA, &got) || got != val_a;
	}
	bad |= guest_write64(&v, pte_gva, G_ALT | 7);
	bad |= vm_call(&v, HC_TLB_INVLPG, G_DATA, 0, 0, NULL) != P_CALL;
	bad |= vm_call(&v, HC_LOAD_PGTBL, mode, G_TOP | 1, 0, NULL) != P_CALL;
	bad |= user_read64(&v, G_DATA, &got) || got != val_b;
	if (bad)
		printf("podos-pvm: stress pcid: 0056 invlpg missed evicted PCID (got %#llx)\n",
		       (unsigned long long)got);
	vm_close(&v);
	return bad;
}

// 0054: fire PMU NMIs while the vCPU spins through the switcher.
static int nmi(void)
{
	struct perf_event_attr pe = {.type = PERF_TYPE_HARDWARE, .size = sizeof(pe),
				     .config = PERF_COUNT_HW_CPU_CYCLES, .sample_period = 20000};
	struct vm v;
	pthread_t t;
	sigset_t alarm;
	void *starts = NULL;
	double end;
	int pfd;

	pfd = (int)syscall(SYS_perf_event_open, &pe, -1, 1, -1, 0);
	if (pfd < 0) {
		printf("podos-pvm: stress nmi: skipped (no PMU: %s)\n", strerror(errno));
		return 0;
	}
	if (vm_open(&v)) {
		close(pfd);
		return 1;
	}
	__atomic_store_n(&stop, 0, __ATOMIC_RELEASE);
	spin_setup(&v);
	sigemptyset(&alarm);
	sigaddset(&alarm, SIGALRM);
	pthread_sigmask(SIG_BLOCK, &alarm, NULL);
	alarm_on(2000);
	if (pthread_create(&t, NULL, spin, &v)) {
		alarm_on(0);
		pthread_sigmask(SIG_UNBLOCK, &alarm, NULL);
		close(pfd);
		vm_close(&v);
		return 1;
	}
	for (end = now() + 2.0; now() < end;)
		usleep(20000);
	__atomic_store_n(&stop, 1, __ATOMIC_RELEASE);
	pthread_join(t, &starts);
	alarm_on(0);
	pthread_sigmask(SIG_UNBLOCK, &alarm, NULL);
	close(pfd);
	vm_close(&v);
	printf("podos-pvm: stress nmi: PMU NMI active, %lu starts of the vCPU\n", (unsigned long)starts);
	return starts == NULL;
}

int run_stress(void)
{
	static const struct { const char *name; int (*run)(void); } t[] = {
		{"slots", slots}, {"reap", reap}, {"range", range}, {"pcid", pcid},
		{"nmi", nmi}, {"fuzz", fuzz},
	};
	int bad = 0;

	for (size_t i = 0; i < sizeof(t) / sizeof(t[0]); i++) {
		int before = log_faults(0), r = t[i].run();

		if (log_faults(0) != before) {
			printf("podos-pvm: stress %s: the kernel of the host reports a fault\n", t[i].name);
			r = 1;
		}
		r |= cpuid_canary() != 0;
		printf("podos-pvm: stress %s: %s\n", t[i].name, r ? "FAIL" : "ok");
		fflush(stdout);
		bad |= r;
	}
	return bad;
}
