// SPDX-License-Identifier: 0BSD
// A guest with no OS for check-pcid.sh: the TLB and the jump cache of the
// tagged contexts of qemu-pcid. A multiboot image (qemu -kernel). It writes
// its result to the port of isa-debug-exit: 0x10 when each step passes, or
// the number of the step that fails.
//   1  the CPU has no PCID
//   2  the code of the large page V, PCID 1
//   3  the same after a change of V and an INVLPG of its first byte
//   4  the same after a change back
//   5  V is global: PCID 2 changes it with one INVLPG, then PCID 1 (a saved
//      context, bit 63 of CR3 set) must not run the old code
//   6  W differs in the page tables of PCID 1 and PCID 2: each CR3 write
//      with bit 63 set gives the code of its own tables
#define V	0x40000000
#define W	0x40200000
#define P1	0x00800000
#define P2	0x00c00000
#define CODE	0x5000
#define LARGE	0x83		/* present, writable, 2 MiB */
#define GLOBAL	0x100

	.text
	.code32
	.balign 4
	.long 0x1badb002, 0, -0x1badb002	// the multiboot header
	.globl _start
_start:
	mov $stack_end, %esp
	mov $1, %eax
	cpuid
	mov $1, %ebx
	bt $17, %ecx
	jnc fail32

	// mov $1, %eax; ret and mov $2, %eax; ret
	movl $0x000001b8, P1 + CODE
	movw $0xc300, P1 + CODE + 4
	movl $0x000002b8, P2 + CODE
	movw $0xc300, P2 + CODE + 4

	// Two trees with the same first GiB; the second GiB is V and W.
	movl $pdpt_a + 3, pml4_a
	movl $pdpt_b + 3, pml4_b
	movl $pd_low + 3, pdpt_a
	movl $pd_low + 3, pdpt_b
	movl $pd_a + 3, pdpt_a + 8
	movl $pd_b + 3, pdpt_b + 8
	xor %ecx, %ecx
	mov $LARGE, %eax
1:	mov %eax, pd_low(, %ecx, 8)
	add $0x200000, %eax
	inc %ecx
	cmp $32, %ecx
	jne 1b
	movl $P1 + LARGE + GLOBAL, pd_a
	movl $P1 + LARGE + GLOBAL, pd_b
	movl $P1 + LARGE, pd_a + 8
	movl $P2 + LARGE, pd_b + 8

	mov $0xa0, %eax			// PAE, PGE
	mov %eax, %cr4
	mov $pml4_a, %eax
	mov %eax, %cr3
	mov $0xc0000080, %ecx		// EFER.LME
	rdmsr
	bts $8, %eax
	wrmsr
	mov %cr0, %eax
	bts $31, %eax
	mov %eax, %cr0
	lgdt gdt_desc
	ljmp $8, $start64

fail32:	mov %ebx, %eax
	mov $0xf4, %dx
	out %eax, %dx
1:	hlt
	jmp 1b

	.code64
// CR3 = the tree TREE with the PCID ID; NOFLUSH is bit 63.
	.macro cr3 tree, id, noflush
	mov $\tree + \id, %eax
	.if \noflush
	bts $63, %rax
	.endif
	mov %rax, %cr3
	.endm
// The code at ADDR + CODE must return WANT.
	.macro want addr, want
	mov $\addr + CODE, %ecx
	call *%rcx
	cmp $\want, %eax
	jne fail
	.endm

start64:
	mov $16, %eax
	mov %eax, %ss
	mov %cr4, %rax
	bts $17, %rax			// PCIDE
	mov %rax, %cr4

	mov $V, %edi
	mov $2, %ebx
	cr3 pml4_a, 1, 0
	want V, 1
	mov $3, %ebx
	movl $P2 + LARGE + GLOBAL, pd_a(%rip)
	invlpg (%rdi)
	want V, 2
	mov $4, %ebx
	movl $P1 + LARGE + GLOBAL, pd_a(%rip)
	invlpg (%rdi)
	want V, 1

	mov $5, %ebx
	cr3 pml4_a, 2, 0
	movl $P2 + LARGE + GLOBAL, pd_a(%rip)
	invlpg (%rdi)
	cr3 pml4_a, 1, 1
	want V, 2

	mov $6, %ebx
	cr3 pml4_a, 1, 0
	want W, 1
	cr3 pml4_b, 2, 0
	want W, 2
	mov $100, %esi
1:	cr3 pml4_a, 1, 1
	want W, 1
	cr3 pml4_b, 2, 1
	want W, 2
	dec %esi
	jnz 1b

	mov $0x10, %ebx
fail:	mov %ebx, %eax
	mov $0xf4, %dx
	out %eax, %dx
1:	hlt
	jmp 1b

	.balign 8
gdt:	.quad 0, 0x00209a0000000000, 0x0000920000000000
gdt_desc:
	.word . - gdt - 1
	.long gdt

	.bss
	.balign 4096
pml4_a:	.skip 4096
pml4_b:	.skip 4096
pdpt_a:	.skip 4096
pdpt_b:	.skip 4096
pd_low:	.skip 4096
pd_a:	.skip 4096
pd_b:	.skip 4096
	.skip 4096
stack_end:
