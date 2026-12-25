// SPDX-License-Identifier: 0BSD
// The test "abi" of pvm-nested.sh: what a guest can ask of the PVM host in a
// way that no Linux guest does (T-116). Each check names the state that must
// not change. Result lines: "podos-pvm: abi NAME: ok" or "... FAIL ...".
#define _GNU_SOURCE
#include "pvm-tests.h"
#include "pvm-vm.h"

#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

#define ILLEGAL_PGD (1ull << 60) // no CPU has 61 bits of physical address

static struct kvm_sregs sregs(struct vm *v)
{
	struct kvm_sregs s = {0};

	ioctl(v->vcpu, KVM_GET_SREGS, &s);
	return s;
}

// MSR_STAR gives the supervisor CS and SS of the guest. SS is CS + 8, and
// 0xfff8 + 8 is the NULL selector in 16 bits.
static int star(struct vm *v)
{
	int64_t good = -1, null_cs = 0, null_ss = 0;

	vm_call(v, HC_WRMSR, STAR, 0x23ull << 48 | 0x10ull << 32, 0, &good);
	vm_call(v, HC_WRMSR, STAR, 0x23ull << 48, 0, &null_cs);
	vm_call(v, HC_WRMSR, STAR, 0x23ull << 48 | 0xfff8ull << 32, 0, &null_ss);
	if (good == 0 && null_cs < 0 && null_ss < 0)
		return 0;
	printf("podos-pvm: abi star: good %lld, NULL CS %lld, NULL SS %lld\n", (long long)good,
	       (long long)null_cs, (long long)null_ss);
	return 1;
}

// PVM_HC_LOAD_PGTBL sets CR3 and CR4.LA57 together. When it refuses one of them,
// it must change none, and the guest must see a #GP.
static int pgtbl(struct vm *v)
{
	static const struct { const char *name; uint64_t flags, pgd; } bad[] = {
		{"a PGD with a reserved bit", 2, ILLEGAL_PGD},
		{"a PGD with a reserved bit and the other paging mode", 0, ILLEGAL_PGD},
		{"unknown flags", 1u << 5, G_TOP2},
		{"5 levels that the guest does not have", 2, G_TOP2},
	};
	struct kvm_sregs a = sregs(v), b;
	int r = 0, end;

	for (int i = 0; i < 4; i++) {
		uint64_t flags = bad[i].flags;

		if (i == 3 && v->la57)
			continue;
		// The mode bit of the first and the third is that of the guest.
		if (i == 0 || i == 2)
			flags = (flags & ~2ull) | v->la57 << 1;
		end = vm_call(v, HC_LOAD_PGTBL, flags, bad[i].pgd, 0, NULL);
		b = sregs(v);
		if (end == P_SUPER && vm_pvcs(v)->vector == 0x10d && a.cr3 == b.cr3 && a.cr4 == b.cr4)
			continue;
		printf("podos-pvm: abi pgtbl: %s: end %#x, event %#x, CR3 %#llx to %#llx, CR4 %#llx to %#llx\n", bad[i].name,
		       end, vm_pvcs(v)->vector, a.cr3, b.cr3, a.cr4, b.cr4);
		r = 1;
		// The next check needs the state of the start.
		ioctl(v->vcpu, KVM_SET_SREGS, &a);
	}
	end = vm_call(v, HC_LOAD_PGTBL, v->la57 << 1 | 1, G_TOP2, 0, NULL);
	b = sregs(v);
	if (end != P_CALL || b.cr3 != G_TOP2 || b.cr4 != a.cr4) {
		printf("podos-pvm: abi pgtbl: a good PGD: end %#x, CR3 %#llx, CR4 %#llx\n", end, b.cr3, b.cr4);
		r = 1;
	}
	return r;
}

// The return to 32-bit user mode with RCX = RIP and R11 = RFLAGS: SYSRET fits
// all but the code segment, which it would set to that of 64-bit mode.
static int sysret(struct vm *v)
{
	int end32 = vm_user(v, 0x23, G_USER), cs32 = vm_pvcs(v)->user_cs;
	int end64 = vm_user(v, 0x33, G_USER), cs64 = vm_pvcs(v)->user_cs;

	if (end32 == P_USER && end64 == P_USER && cs32 == 0x23 && cs64 == 0x33)
		return 0;
	printf("podos-pvm: abi sysret: CS 0x23 ran as %#x (end %#x), CS 0x33 as %#x (end %#x)\n", cs32, end32, cs64, end64);
	return 1;
}

// A PVCS outside of the memory ends the guest. A VMM can call KVM_RUN again:
// the host must refuse again, with no warning (panic_on_warn).
static int rerun(struct vm *v)
{
	int bad = vm_call(v, HC_WRMSR, PVM_PVCS, 1ull << 40, 0, NULL) != END_SHUTDOWN;

	for (int i = 0; i < 3; i++)
		bad |= vm_run(v) != END_SHUTDOWN;
	if (bad)
		printf("podos-pvm: abi rerun: the guest runs with no PVCS\n");
	return bad;
}

static unsigned long long timer_irqs(int cpu)
{
	char line[4096], *p;
	unsigned long long n = 0;
	FILE *f = fopen("/proc/interrupts", "r");

	while (f && fgets(line, sizeof(line), f)) {
		p = strstr(line, "LOC:");
		if (!p)
			continue;
		for (p += 4; cpu >= 0; cpu--)
			n = strtoull(p, &p, 10);
		break;
	}
	if (f)
		fclose(f);
	return n;
}

static double now(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec + t.tv_nsec / 1e9;
}

static double run_for(struct vm *v, double seconds)
{
	double t = now();

	while (now() - t < seconds)
		vm_run(v);
	return now() - t;
}

// A reset takes the vCPU out of the PVM mode after an exit by the timer of the
// host. The emulator then runs it, and no exit may call the timer handler again.
static int staleirq(struct vm *v)
{
	struct kvm_regs r = {.rip = G_EVENT + 2, .rsp = G_STACK + 0x800, .rflags = 2};
	unsigned long long a, b;
	double t;
	int bad = 0;

	pin(2);
	alarm_on(1000);
	ioctl(v->vcpu, KVM_SET_REGS, &r); // jmp .
	run_for(v, 0.2);
	memcpy(v->mem + 0x600, "\xeb\xfe", 2);
	vm_real_mode(v, 0x600);
	a = timer_irqs(2);
	t = run_for(v, 0.5);
	b = timer_irqs(2);
	alarm_on(0);
	unpin();
	// The host has 1000 ticks a second, and the alarm of this test as many.
	bad = b - a > t * 5000;
	if (bad)
		printf("podos-pvm: abi staleirq: %llu timer interrupts in %.2f s\n", b - a, t);
	return bad;
}

// An interrupt for a vCPU that is not in PVM mode has no PVCS to go to.
static int realirq(struct vm *v)
{
	struct kvm_interrupt irq = {.irq = 0x20};
	int end = 0;

	memcpy(v->mem + 0x600, "\xeb\xfe", 2);
	vm_real_mode(v, 0x600);
	alarm_on(10000);
	vm_run(v);
	ioctl(v->vcpu, KVM_INTERRUPT, &irq);
	for (int i = 0; i < 20 && end != END_SHUTDOWN; i++)
		end = vm_run(v);
	alarm_on(0);
	if (end != END_SHUTDOWN)
		printf("podos-pvm: abi realirq: end %#x\n", end);
	return end != END_SHUTDOWN;
}

// A guest may use CPUID faulting only where MSR 0x140 has it: an Intel CPU.
// Linux sets the same feature bit for an AMD CPU, which has it in another MSR.
static int cpuidfault(struct vm *v)
{
	struct { struct kvm_msrs h; struct kvm_msr_entry e; } m = {.h.nmsrs = 1, .e.index = 0xce};
	unsigned int a = 0, b, c = 0, d;
	int offered;
	int64_t r = 0;

	__asm__ volatile("cpuid" : "+a"(a), "=b"(b), "+c"(c), "=d"(d));
	if (ioctl(v->vcpu, KVM_GET_MSRS, &m) != 1)
		return printf("podos-pvm: abi cpuidfault: no MSR 0xce\n"), 1;
	offered = m.e.data >> 31 & 1;
	vm_call(v, HC_WRMSR, 0x140, 1, 0, &r);
	printf("podos-pvm: abi cpuidfault: %s CPU, offered %d, the write gives %lld\n",
	       b == 0x756e6547 ? "Intel" : "other", offered, (long long)r);
	if (r == 0)
		vm_call(v, HC_WRMSR, 0x140, 0, 0, NULL);
	return (offered && b != 0x756e6547) || (r == 0) != offered;
}

// A guest has no shadow stack and no IBT: the shadow MMU has no page for the one,
// and a write to MSR_IA32_U_CET would stay in the CPU after the guest.
static int cet(struct vm *v)
{
	struct { struct kvm_cpuid2 h; struct kvm_cpuid_entry2 e[256]; } c = {.h.nent = 256};
	int bad = 0;
	int64_t r = 0;

	ioctl(v->kvm, KVM_GET_SUPPORTED_CPUID, &c);
	for (unsigned int i = 0; i < c.h.nent; i++)
		if (c.e[i].function == 7 && c.e[i].index == 0)
			bad = (c.e[i].ecx >> 7 & 1) | (c.e[i].edx >> 20 & 1) << 1;
	vm_call(v, HC_WRMSR, 0x6a0, 4, 0, &r);
	if (bad || r == 0)
		printf("podos-pvm: abi cet: offered %d, the write gives %lld\n", bad, (long long)r);
	return bad || r == 0;
}

int run_abi(void)
{
	static const struct { const char *name; int (*run)(struct vm *); } t[] = {
		{"star", star}, {"pgtbl", pgtbl}, {"sysret", sysret}, {"rerun", rerun}, {"staleirq", staleirq},
		{"realirq", realirq}, {"cpuidfault", cpuidfault}, {"cet", cet},
	};
	int bad = 0;

	for (size_t i = 0; i < sizeof(t) / sizeof(t[0]); i++) {
		struct vm v;
		int before = log_faults(0), r;

		r = vm_open(&v);
		if (!r) {
			vm_setup(&v);
			r = t[i].run(&v);
		}
		vm_close(&v);
		if (log_faults(0) != before) {
			printf("podos-pvm: abi %s: the kernel of the host reports a fault\n", t[i].name);
			r = 1;
		}
		printf("podos-pvm: abi %s: %s\n", t[i].name, r ? "FAIL" : "ok");
		fflush(stdout);
		bad |= r;
	}
	return bad;
}
