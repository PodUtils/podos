// SPDX-License-Identifier: 0BSD
// A small VMM for the tests of the PVM host (pvm-vm.c): one vCPU, which starts
// in the supervisor mode of PVM with page tables and code of the test.
#ifndef PVM_VM_H
#define PVM_VM_H
#include <linux/kvm.h>
#include <stddef.h>
#include <stdint.h>

// The physical memory of the guest. Virtual addresses are the same.
enum {
	G_TOP = 0x1000,	 // the top page table: PML4, or PML5 with 5 levels
	G_TOP2 = 0x2000, // a second top page table with the same content
	G_PML4 = 0x3000, G_PDPT = 0x4000, G_PD = 0x5000, G_PT = 0x6000,
	G_PVCS = 0x7000,
	G_CALL = 0x10000,  // SYSCALL; OUT to P_CALL
	G_EVENT = 0x11000, // an event of user mode; + 512: of supervisor mode
	G_LSTAR = 0x11400, // a system call of user mode
	G_RETU = 0x11600,  // the SYSCALL that returns to user mode
	G_FAST = 0x11800,  // a system call that returns to user mode at once
	G_USER = 0x12000,  // a page of user mode
	G_AUX = 0x11a00,   // RDTSCP; OUT to P_CALL
	G_STACK = 0x14000,
	G_SIZE = 0x200000,
};

// The ports of the OUT instructions in the guest, which end KVM_RUN.
enum { P_CALL = 0x10, P_USER, P_SUPER, P_SYSCALL };

// What ended the guest: a port above, or END_* .
enum { END_SHUTDOWN = 0x100, END_ERROR, END_SIGNAL, END_OTHER };

enum {
	HC_LOAD_PGTBL = 0x17088200, HC_IRQ_WIN, HC_IRQ_HALT, HC_TLB_FLUSH, HC_TLB_FLUSH_CURRENT,
	HC_TLB_INVLPG, HC_LOAD_GS, HC_RDMSR, HC_WRMSR, HC_LOAD_TLS,
	PVM_RANGE = 0x4b564df0, PVM_PVCS = 0x4b564df1, PVM_ENTRY = 0x4b564df4, PVM_RETU = 0x4b564df5,
	LSTAR = 0xc0000082u, STAR = 0xc0000081u,
};

struct pvcs { // struct pvm_vcpu_struct
	uint64_t flags, cr2, pad[6];
	uint16_t user_cs, user_ss, errcode, vector;
	uint64_t gsbase;
	uint32_t eflags, pkru;
	uint64_t rip, rcx, r11, pad2[2];
};

struct vm {
	int kvm, fd, vcpu, la57;
	uint8_t *mem;
	struct kvm_run *run;
	size_t run_size;
};

int vm_open(struct vm *v);  // 0, or -1 with a line that says why
void vm_setup(struct vm *v); // PVCS, entry points and STAR, as a kernel does it
void vm_close(struct vm *v);
int vm_run(struct vm *v);
int vm_call(struct vm *v, uint64_t nr, uint64_t a0, uint64_t a1, uint64_t a2, int64_t *ret);
int vm_user(struct vm *v, uint16_t cs, uint64_t rip);
int vm_aux(struct vm *v, uint64_t *aux);
int vm_slot(struct vm *v, int slot, uint64_t gpa, uint64_t size, unsigned int flags);
int vm_msr(struct vm *v, uint32_t index, uint64_t *value);
struct kvm_cpuid2 *vm_cpuid(struct vm *v);
void vm_real_mode(struct vm *v, uint64_t rip);
static inline struct pvcs *vm_pvcs(struct vm *v)
{
	return (struct pvcs *)(v->mem + G_PVCS);
}

int run_abi(void);    // pvm-abi.c
int run_stress(void); // pvm-stress.c
int log_faults(int print); // pvm-outer.c
#endif
