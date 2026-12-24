# PVM security notes

The `pvm-host` kernel package gives `/dev/kvm` through `kvm_pvm` on a host
that has no VMX or SVM. Use it for the operator's own agents only. Do not
run hostile code in a PVM guest until each open question below has an
answer.

## No release holds `pvm-host` now

The target has `HOLD=`: it builds by name only. A review on 2026-12-24 found
that a guest kernel can take the host down: `PVM_HC_LOAD_PGTBL` with a page
table outside of all memory slots makes `kvm_pvm` load an empty root into CR3 at
CPL 0 (`virt-pvm/linux#42`, `#47`). The `pvm-host` package of
`podos-20261216-ad0aa94` and of each earlier release has the same fault: run no
guest on it that you do not trust. T-116 lists the other open faults.
`pvm-guest` holds no `kvm_pvm` code, so these faults of the host are not in it.

## Open questions

| Question | State | Evidence |
| --- | --- | --- |
| Mitigations on the PVM entry and exit paths | In the podos port since patch `0033` (host) and `0035` (guest). Reviewed by nobody of the PVM project. | See "Mitigations of the switcher". `virt-pvm/linux` `pvm-612` and `kholia/linux` `pvm-730` have none of `UNTRAIN_RET`, `CLEAR_BRANCH_HISTORY` and `CLEAR_CPU_BUFFERS` there. |
| The PVCS page of a running vCPU while a memory slot changes | Open. A second review on 2026-12-24 read `pvm_vcpu_run()`: its last writes to the PVCS and to the dirty log use the slot with no lock of their own. It is not shown that the slot always outlives them, and no fault was seen. | Read in the source. A test must move and delete the slot of the PVCS while two vCPUs run. |
| L1D flush before the guest entry | Open. VMX has one for L1TF. `kvm_pvm` has none. | Read in `arch/x86/kvm/pvm/`. |
| Host `WARNING` from a guest that never enters PVM mode | Seen on the cocoonstack 6.12.33 host kernel only. The 7.3.6 `pvm-730` host kernel reset the same guest with no warning and no taint. | A SeaBIOS guest under QEMU left `kvm_pvm: Inject event in non-PVM mode` and a `WARNING` in `__kvm_gpc_refresh` (taint 512). With `panic_on_warn=1` this is a host crash. |
| `handle_hc_load_pagetables()` sets `arch.cr4` before it refuses a bad CR3 | Open. | Read in `pvm.c` on 2026-12-24. A test needs a guest with 5-level paging and an illegal PGD. |
| `SYSRET` on the full entry does not compare CS and SS of the frame | Open. | Read in `entry_64_switcher.S` on 2026-12-24. A test needs a 32-bit guest. |
| `STAR` accepts a CS whose DS becomes 0 | Open. | Read in `pvm.c` on 2026-12-24. A test writes `STAR` through `/dev/cpu/0/msr`. |
| The result of the `TSC_AUX` and CPUID faulting MSR writes is lost | Open. | Read in `pvm.c` on 2026-12-24. A CPUID-faulting test needs a host that advertises the feature. |

## The port to Linux 7.4

No branch of `kholia/linux` or `virt-pvm/linux` is on 7.4 (read on
2026-12-24). `patches/pvm-74/0001` is `pvm-730` (commit `c72edba49d37`, on
7.3.6) merged onto v7.4 by podos, not by the PVM authors. Nobody of the PVM
project reviewed it. The merge had nine conflicts:

| File | What 7.4 changed there | What the port does |
| --- | --- | --- |
| `arch/x86/Kconfig` | the order of two words in the condition of `ARCH_HAS_EXECMEM_ROX` | takes the line of 7.4; the condition is the same |
| `asm/cpufeatures.h` | `X86_FEATURE_PML` takes bit 8\*32+23, which `pvm-730` uses for `KVM_PVM_GUEST` | moves `KVM_PVM_GUEST` to +24 and `PV_GUEST` to +25, both free in 7.4 |
| `asm/kvm-x86-ops.h` | a new optional callback `topup_external_cache` (TDX) | keeps it and the two PVM callbacks; `kvm_pvm` does not set it, so it returns 0 |
| `asm/kvm_host.h` | the same callback in `struct kvm_x86_ops` | the same |
| `asm/nospec-branch.h` | Safe-RET (SRSO): the entry code no longer calls `handle_interrupted_saferet()`. `__FIXUP_INTR_SAFERET` repairs the interrupted frame itself | keeps the logic of 7.4. A PIE kernel cannot hold the absolute addresses of its two `cmpq`, so a RIP-relative `lea` puts each address in `%rdx` first. `lea` does not change the flags |
| `asm/perf_event.h` | `perf_guest_get_msrs()` takes a typed argument | the file of 7.4 with no change. `pvm-730` empties a stub that clears its result; podos does not take that |
| `kvm/x86.h` | `EMULTYPE_PF_WRITE` and `EMULTYPE_PF_GUEST_PAGE` take the bits 10 and 11; `pvm-730` uses bit 10 for `EMULTYPE_PVM_GP` | moves `EMULTYPE_PVM_GP` to bit 12, below the vector field at bit 16 |
| `kvm/xen.c` | `evtchn_ports` is an xarray | `xa_init()` of 7.4, `kvm_gpc_init()` with the arguments of PVM |
| `virt/kvm/kvm_mm.h` | a new `gfn_to_pfn_cache_invalidate_all()` for the end of a VM | keeps it, and the argument `may_block` of PVM. The new function sends no request to a vCPU: it runs when the address space of the VMM ends |

`%rdx` in the Safe-RET macro: 7.4 writes it only when a frame needs the
repair, the port writes it each time. The three users are `paranoid_entry`,
`error_entry` (both after `PUSH_AND_CLEAR_REGS`) and the NMI entry from the
kernel, which has saved `%rdx` and loads it again before the next use.

Two interfaces of `pvm.c` changed with no conflict. The callback
`flush_tlb_gva` lost its argument `full`. `DR6_FIXED_1` is gone: the DR6 of a
debug exit takes `DR6_ACTIVE_LOW`, as VMX does, which also sets bit 11 (no bus
lock). In each other file the change of PVM is the same, line by
line, as on 7.3.6. Files with a large change in 7.4 that PVM also touches:

* `net/bpf_jit_comp.c` (1771 lines): PVM changes `emit_patch()` only, and
  each call and jump of the JIT, also the new ones, goes through it. The boot
  check runs a JITed program that calls a helper.
* `kvm/mmu/mmu.c` (247 lines): 7.4 allocates the first shadow root under
  `slots_lock`, before `mmu_alloc_shadow_roots()`. PVM always uses shadow
  paging, so each PVM guest takes this path.
* FRED (`entry_64_fred.S`, `entry_fred.c`): 7.4 changes nothing in these
  files. `kvm_pvm` still refuses a host that uses FRED.
* CET: PVM changes no CET code, and `kvm_pvm` has no code for a guest with
  shadow stacks, as on 7.3.6. Not measured: a host CPU with user shadow stacks.

`linux/boot/pvm-nested.sh` boots `pvm-guest` under `pvm-host` with `kvm_pvm` as
the only KVM module, and runs the boot check of the guest and the tests of
T-116 inside. `kernels.yml` runs it on each build of the two targets: under KVM
with 4 page table levels, under KVM with 5 levels where the CPU has them, and
under TCG with 5 levels and a guest of 5 and of 4 levels.

Measured on 2026-12-24 (run 51528079905, the kernels of run 51521583212): the
7.4 pair passes on Intel Xeon 6975P-C and on AMD EPYC 7763, 9V74 and 9V45, with
no warning in the kernel log of the host and taint 0. On the AMD CPUs both
kernels report `Safe RET`, so the new macro is in use. Not shown:

* an interrupt inside the five bytes of Safe-RET, which is the case that the
  macro repairs;
* a hostile guest, a long run, more than 2 guest CPUs, swap in the guest, live
  migration, and a debugger on the guest (the DR6 change);
* a host with no hypervisor below it, and Firecracker or Cloud Hypervisor as
  the VMM.

## The fixes of `virt-pvm/linux` after our base

`pvm-730` holds the branch `pvm-612` as it was at `56dd71cb48aa` ("Expose PKU").
Read on 2026-12-24: each later commit of that branch, and each open issue. A
patch number is a file in `patches/pvm-74/`; its header gives the origin.

Taken, host side:

| Fault | Commit | Patch |
| --- | --- | --- |
| #42, #47: a root outside of the memory ends the host | `a8efafa7d327`, `9658d9a60a69` | `0007`, `0012` |
| #40: a guest with 4-level paging takes the exec permission of the host text, on a host with 5-level paging | `27e30b93f629` | `0025` |
| #34: CPUID faulting stays on for the host | `201d5eddaebc` (on `pvm-612`: `9a5f15e83e89`) | `0023` |
| the same by `HWCR` | podos | `0026` |
| #43, #44: stale TLB entries in the guest | `923388379078`, `375ddfec75d2`, `4eda64559ec9`, `ff885a058861` | `0008`, `0009`, `0010`, `0028` |
| `INVPCID` on a host with `nopcid` | podos | `0032` |
| #39, #45: PVCS dirty log and memory slots | `c40ad9486311`, `ba0667d900e1`, `32a6eea92b84` | `0011`, `0024` |
| #46: reserved bits of DR7 | `b5f1d0455bd6` | `0013` |
| #36: one PVCS pointer for all VMs | `8f413ca9fd5d` | `0003` |
| #37: a GS base that is not canonical (one warning of the host for each boot, no oops) | `b43ad5a64fe5`, `0e49a3dfdb8f` | `0004`, `0005` |
| #38: a fault in the switcher ends the guest, with cleared registers | `d372749022d6` | `0006` |
| #41: MSR filters | `3a3e59e10d53` | `0027` |
| #30, #32: PKRU on a host with `nopku` | `f157a4af8347` | `0021` |
| the PKRU of the host after a run | podos | `0022` |
| no mitigation in the switcher | podos | `0033` |
| the DR6 of a debug exception | podos | `0034` |
| CS and SS in `KVM_GET_SREGS` | `ba4197a77dde` | `0020` |
| ORC tables of a module are writable | `2d7c16c2e045` | `0036` |

Taken, guest side: `1da0f686ccfc` (`0014`), `4b6886d68202` (`0015`),
`6bfe4a51e6e8` (`0016`), `d011b75411b0` (`0017`), `fa47cdd1732f` (`0018`),
`5574eae32b30` (`0019`), `712275db5a20` (`0029`), `7ee5bb619948` (`0030`: the
BPF JIT cut a per-CPU address to 32 bits), `3d085a93f5eb` (`0031`), and the
mitigations of the guest entry code (podos, `0035`).

Not taken:

| Commit | Why |
| --- | --- |
| `dd6127f0ebca`, `795b90fd215c`, `91e9c9be4472` (#24, #33, CVE-2026-53359) | Linux 7.4 has them |
| `c9388c8a673d`, `27a3e63537f7`, `058b653de483`, `2cf111614962` | for GCC; podos builds with Clang and LLD |
| `fffd657bacf6` | podos has no Rust in a kernel, and `RANDOMIZE_BASE` is on |
| `92280c864959` | a symbol for modules; `pvm-guest` has no modules |
| `10bf286124c2`, `34bcd685b996` | livepatch and Xen PV of a PIE kernel; the guest has none of the two |
| `04de4e6c2ae9` | KASLR of an EFI boot; a PVM guest skips KASLR and boots with no EFI |
| `49419d1bfc42` | types of a header for user space; no change of the code |
| `58902213f660`, `628879594246`, `a7dc7566a6d0` (#25) | a fixed address window for live migration between hosts. It refuses a host with memory KASLR. podos keeps KASLR and has no live migration |

## The tests of the faults

`boot/pvm-guest.c` and `boot/pvm-tests.c`, on 2026-12-24. "Before" is the port
with `0001` and `0002` only (run 51521583212), "after" has the fixes to `0036`.
Before and after ran on the same machine (run 51545992232).

| Fault | Before | After |
| --- | --- | --- |
| #43, guest with `nopcid` | 2560 of 2560 accesses used a mapping that was gone, on each host with 4 levels | 0 |
| #44, 10 processes on one CPU | 7732 and 12019 reads gave the memory of another process on AMD EPYC 7763 and 9V74; 0 on Intel Xeon 6975P-C | 0 |
| #34 | a program of the host gets SIGSEGV for `CPUID` after the guest ended, on Intel | no signal. The AMD hosts offer no CPUID faulting to the guest: no result |
| #42, a root at 64 GiB in a guest of 1 GiB | the host VM ends at once on the AMD hosts; on Intel Xeon 6975P-C the host survived | only the guest ends |

## Mitigations of the switcher

The test prints the bytes of the switcher from the memory of the running
kernel. In them, after the alternatives:

* on AMD EPYC 7763 (`Safe RET`), the call of the function that untrains the
  return predictor, before the first `RET`;
* with the CPU model Skylake (`mds: Vulnerable: Clear CPU buffers attempted`),
  `VERW` between the last `SWAPGS` and the return to the guest;
* objtool no longer reports `switcher_enter_guest: RET before UNTRAIN`.

Not seen in a running kernel: the loop that clears the branch history, and the
IBPB on a VM exit. No attack was tried.

The cost of patches `0003` to `0036` together: the median of 3 rounds, before and
after on the same host, a guest with one CPU, nested under KVM (run
51549158620). "Skylake" is the same host with that CPU model.

| Host | System call | with a hypercall | Page fault | Process switch |
| --- | --- | --- | --- | --- |
| Xeon Platinum 8573C | +7 %, +11 % | +7 %, +1 % | +1 %, +4 % | +2 %, +6 % |
| Xeon Platinum 8573C, Skylake | +12 %, +8 % | +1 %, +1 % | +4 %, +3 % | 0 %, +1 % |
| Xeon 6975P-C | +1 % | 0 % | +1 % | +1 % |
| Xeon 6975P-C, Skylake | +7 % | 0 % | +1 % | 0 % |
| EPYC 9V45 | +13 % | +4 % | -1 % | +3 % |

## Rules for a host that uses this package

* Do not restore a snapshot of a guest on another host (`virt-pvm/linux#7`,
  `#25`, `#28`): the address range and the TSC differ. Not tested by podos.
* Boot guests by direct kernel boot only (Cloud Hypervisor, Firecracker,
  or QEMU with `qboot.rom`). Never let a guest choose its firmware.
* Do not set `panic_on_warn=1` on a PVM host.
* On an Intel host that reports `Mitigation: PTI`, `kvm_pvm` needs
  `pti=off` on the host command line. That removes the Meltdown
  mitigation of the host. Record this choice per host.
* On a host CPU with FRED (`fred` in `/proc/cpuinfo`), `kvm_pvm` needs
  `fred=off` on the host command line. The kernel has `X86_FRED=y` and
  uses FRED where the CPU has it.
* `kvm_pvm` needs the CPU features `fsgsbase`, `rdtscp` and `cx16`. It
  does not load beside `kvm_intel` or `kvm_amd`: unload them first.
* `nokaslr` is not necessary. No check of `kvm_pvm` reads the KASLR state
  of the host, and a PVM guest skips KASLR in its decompressor. Add it
  only where a measurement shows the need.
* Grade a PVM run `pvm_vm`, never `hardware_vm` (`/sys/module/kvm_pvm`).
* `pvm-host-artifact.json` gives these constraints in `host_notes`
  (`kernels/linux/targets/pvm-host.host.json`).

## Sources

* `PodUtils/podvm#715`: the measurements, the grep result and the host
  `WARNING`.
* `PodUtils/podos#1`: the fleet kernel and its fragment.
* `hardware_cap_check` in `arch/x86/kvm/pvm/pvm.c` of `pvm-730`: the
  checks of KPTI, FRED and the CPU features.
* `virt-pvm/misc`, `pvm-get-started-with-kata.md`: `pti=off`, and no
  `kvm_intel` or `kvm_amd` beside `kvm_pvm`.
