// SPDX-License-Identifier: 0BSD
// A small VMM for the tests of the PVM host. QEMU and a Linux guest use the
// interface as it is meant; a test must also use it in the other ways, and
// see the state of the vCPU after each step.
#define _GNU_SOURCE
#include "pvm-vm.h"

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

static int fail(const char *what)
{
	printf("podos-pvm: vm: %s: %s\n", what, strerror(errno));
	return -1;
}

static void put(struct vm *v, uint64_t at, const void *code, size_t n)
{
	memcpy(v->mem + at, code, n);
}

static void fill_memory(struct vm *v)
{
	uint64_t *pt = (uint64_t *)(v->mem + G_PT);
	uint64_t *top[2] = {(uint64_t *)(v->mem + G_TOP), (uint64_t *)(v->mem + G_TOP2)};

	for (int i = 0; i < 2; i++)
		top[i][0] = (v->la57 ? G_PML4 : G_PDPT) | 7;
	((uint64_t *)(v->mem + G_PML4))[0] = G_PDPT | 7;
	((uint64_t *)(v->mem + G_PDPT))[0] = G_PD | 7;
	((uint64_t *)(v->mem + G_PD))[0] = G_PT | 7;
	for (uint64_t i = 1; i < 512; i++)
		pt[i] = i << 12 | (i << 12 == G_USER || i << 12 == G_STACK ? 7 : 3);
	put(v, G_CALL, "\x0f\x05\xe6\x10\xeb\xfa", 6);	     // syscall; out; jmp
	put(v, G_EVENT, "\xe6\x11\xeb\xfe", 4);		     // out; jmp .
	put(v, G_EVENT + 512, "\xe6\x12\xeb\xfe", 4);	     // out; jmp .
	put(v, G_LSTAR, "\xe6\x13\xeb\xfe", 4);		     // out; jmp .
	put(v, G_RETU, "\x0f\x05\x0f\x0b", 4);		     // syscall; ud2
	put(v, G_FAST, "\xe9\xfb\xfd\xff\xff", 5);	     // jmp G_RETU
	put(v, G_AUX, "\x0f\x01\xf9\xe6\x10\xeb\xfe", 7);	     // rdtscp; out; jmp .
	put(v, G_USER, "\xe6\x11\xeb\xfc", 4);		     // out; jmp: a #GP in user mode
	put(v, G_USER + 0x100, "\x0f\x05\xeb\xfc", 4);	     // syscall; jmp
}

int vm_slot(struct vm *v, int slot, uint64_t gpa, uint64_t size, unsigned int flags)
{
	struct kvm_userspace_memory_region r = {
		.slot = slot, .flags = flags, .guest_phys_addr = gpa, .memory_size = size,
		.userspace_addr = (uintptr_t)v->mem + gpa,
	};

	return ioctl(v->fd, KVM_SET_USER_MEMORY_REGION, &r);
}

// The CPUID of KVM, for all guests of this VMM.
struct kvm_cpuid2 *vm_cpuid(struct vm *v)
{
	static uint64_t buf[(sizeof(struct kvm_cpuid2) + 256 * sizeof(struct kvm_cpuid_entry2)) / 8 + 1];
	struct kvm_cpuid2 *c = (struct kvm_cpuid2 *)buf;

	c->nent = 256;
	return ioctl(v->kvm, KVM_GET_SUPPORTED_CPUID, c) ? NULL : c;
}

static int set_cpuid(struct vm *v)
{
	struct kvm_cpuid2 *c = vm_cpuid(v);

	for (unsigned int i = 0; c && i < c->nent; i++)
		if (c->entries[i].function == 7 && c->entries[i].index == 0)
			v->la57 = c->entries[i].ecx >> 16 & 1;
	return !c || ioctl(v->vcpu, KVM_SET_CPUID2, c);
}

int vm_msr(struct vm *v, uint32_t index, uint64_t *value)
{
	uint64_t buf[(sizeof(struct kvm_msrs) + sizeof(struct kvm_msr_entry)) / 8] = {0};
	struct kvm_msrs *m = (struct kvm_msrs *)buf;

	m->nmsrs = 1;
	m->entries[0].index = index;
	if (ioctl(v->vcpu, KVM_GET_MSRS, m) != 1)
		return -1;
	*value = m->entries[0].data;
	return 0;
}

int vm_open(struct vm *v)
{
	struct kvm_segment cs = {.limit = ~0u, .selector = 0x10, .type = 11, .present = 1, .s = 1, .l = 1, .g = 1};
	struct kvm_segment ds = {.limit = ~0u, .selector = 0, .type = 3, .present = 1, .s = 1, .db = 1, .g = 1};
	struct kvm_sregs s;

	memset(v, 0, sizeof(*v));
	v->kvm = open("/dev/kvm", O_RDWR | O_CLOEXEC);
	if (v->kvm < 0)
		return fail("/dev/kvm");
	v->fd = ioctl(v->kvm, KVM_CREATE_VM, 0);
	if (v->fd < 0)
		return fail("KVM_CREATE_VM");
	// Private and anonymous: process_mrelease() takes no other memory.
	v->mem = mmap(NULL, G_SIZE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
	v->vcpu = ioctl(v->fd, KVM_CREATE_VCPU, 0);
	v->run_size = ioctl(v->kvm, KVM_GET_VCPU_MMAP_SIZE, 0);
	v->run = mmap(NULL, v->run_size, PROT_READ | PROT_WRITE, MAP_SHARED, v->vcpu, 0);
	if (v->mem == MAP_FAILED || v->vcpu < 0 || v->run == MAP_FAILED)
		return fail("vCPU");
	// The PVCS has a slot of its own, which a test can change.
	if (vm_slot(v, 0, 0, G_PVCS, 0) || vm_slot(v, 1, G_PVCS, 4096, 0) ||
	    vm_slot(v, 2, G_PVCS + 4096, G_SIZE - G_PVCS - 4096, 0))
		return fail("KVM_SET_USER_MEMORY_REGION");
	if (set_cpuid(v))
		return fail("CPUID");
	fill_memory(v);
	if (ioctl(v->vcpu, KVM_GET_SREGS, &s))
		return fail("KVM_GET_SREGS");
	s.cs = cs;
	s.ds = s.es = s.fs = s.gs = ds;
	s.ss = ds;
	s.ss.selector = 0x18;
	s.cr0 = 0x80050033;
	s.cr4 = 1 << 5 | 1 << 9 | 1 << 10 | 1 << 16 | v->la57 << 12;
	s.cr3 = G_TOP;
	s.efer = 0xd01;
	if (ioctl(v->vcpu, KVM_SET_SREGS, &s))
		return fail("KVM_SET_SREGS");
	return 0;
}

void vm_setup(struct vm *v)
{
	int64_t r;

	vm_call(v, HC_WRMSR, PVM_PVCS, G_PVCS, 0, &r);
	vm_call(v, HC_WRMSR, PVM_ENTRY, G_EVENT, 0, &r);
	vm_call(v, HC_WRMSR, PVM_RETU, G_RETU, 0, &r);
	vm_call(v, HC_WRMSR, LSTAR, G_LSTAR, 0, &r);
	vm_call(v, HC_WRMSR, STAR, 0x23ull << 48 | 0x10ull << 32, 0, &r);
}

void vm_close(struct vm *v)
{
	if (v->run && v->run != MAP_FAILED)
		munmap(v->run, v->run_size);
	if (v->mem && v->mem != MAP_FAILED)
		munmap(v->mem, G_SIZE);
	if (v->vcpu > 0)
		close(v->vcpu);
	if (v->fd > 0)
		close(v->fd);
	if (v->kvm > 0)
		close(v->kvm);
}

int vm_run(struct vm *v)
{
	if (ioctl(v->vcpu, KVM_RUN, 0) < 0)
		return errno == EINTR || errno == EAGAIN ? END_SIGNAL : END_ERROR;
	switch (v->run->exit_reason) {
	case KVM_EXIT_IO: return v->run->io.port;
	case KVM_EXIT_SHUTDOWN: return END_SHUTDOWN;
	default: return END_OTHER;
	}
}

// One hypercall. RET gets RAX when the guest came back from it.
int vm_call(struct vm *v, uint64_t nr, uint64_t a0, uint64_t a1, uint64_t a2, int64_t *ret)
{
	struct kvm_regs r = {.rax = nr, .rbx = a0, .r10 = a1, .rdx = a2,
			     .rip = G_CALL, .rsp = G_STACK + 0x800, .rflags = 2};
	int end;

	// A set high byte says that the guest still reads an earlier event.
	vm_pvcs(v)->vector = 0;
	if (ioctl(v->vcpu, KVM_SET_REGS, &r))
		return END_ERROR;
	end = vm_run(v);
	if (ret && !ioctl(v->vcpu, KVM_GET_REGS, &r))
		*ret = r.rax;
	return end;
}

// What the CPU has in TSC_AUX while the guest runs.
int vm_aux(struct vm *v, uint64_t *aux)
{
	struct kvm_regs r = {.rip = G_AUX, .rsp = G_STACK + 0x800, .rflags = 2};
	int end;

	if (ioctl(v->vcpu, KVM_SET_REGS, &r))
		return END_ERROR;
	end = vm_run(v);
	if (ioctl(v->vcpu, KVM_GET_REGS, &r))
		return END_ERROR;
	*aux = r.rcx;
	return end;
}

// Return to user mode at RIP with the code segment CS, and run to the next end.
// RCX and R11 are as SYSRET needs them.
int vm_user(struct vm *v, uint16_t cs, uint64_t rip)
{
	struct pvcs *p = vm_pvcs(v);
	struct kvm_regs r = {.rip = G_RETU, .rsp = G_STACK + 0x800, .rflags = 2};

	p->user_cs = cs;
	p->user_ss = 0x2b;
	p->vector = 0x100;
	p->eflags = 0x202;
	p->rip = p->rcx = rip;
	p->r11 = 0x202;
	if (ioctl(v->vcpu, KVM_SET_REGS, &r))
		return END_ERROR;
	return vm_run(v);
}

// Take the vCPU out of the PVM mode, as a reset does it.
void vm_real_mode(struct vm *v, uint64_t rip)
{
	struct kvm_segment seg = {.limit = 0xffff, .type = 3, .present = 1, .s = 1};
	struct kvm_regs r = {.rip = rip, .rflags = 0x202, .rsp = 0x8000};
	struct kvm_sregs s;

	if (ioctl(v->vcpu, KVM_GET_SREGS, &s))
		return;
	s.ds = s.es = s.fs = s.gs = s.ss = seg;
	s.cs = seg;
	s.cs.type = 11;
	s.cr0 = 0x10;
	s.cr4 = 0;
	s.cr3 = 0;
	s.efer = 0;
	if (ioctl(v->vcpu, KVM_SET_SREGS, &s) || ioctl(v->vcpu, KVM_SET_REGS, &r))
		fail("real mode");
}
