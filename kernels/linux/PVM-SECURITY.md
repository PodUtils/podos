# PVM host notes

The `pvm-host` kernel package gives `/dev/kvm` through `kvm_pvm` on a host
that has no VMX or SVM. Use it for the operator's own agents only. Read the
open review items below before running other code in a PVM guest.

## No release holds `pvm-host` now

The target has `HOLD=`: it builds by name only. A review on 2026-12-24 found
open interface items in `kvm_pvm`; the `pvm-host` package of
`podos-20261216-ad0aa94` and of each earlier release has the same items.
Patches `0044` to `0053` close them. A second reader found no error in these patches.
A third one read the switcher and the shadow page tables on 2026-12-26, and `0054` to `0057` close
four of its findings. `HOLD=` stays until the list in "What is left before the HOLD goes" is done
(T-116). `pvm-guest` holds no `kvm_pvm` code.

## The review items

Each item has a patch and a test. `boot/pvm-abi.c` and `boot/pvm-stress.c` are the
tests `abi` and `stress` of `boot/pvm-nested.sh`: a small VMM (`boot/pvm-vm.c`) that
uses the interface in the ways that no Linux guest does. "Red" is the result of
the test on `pvm-host` with `0001` to `0043`.

| Item | Patch | Test | Red |
| --- | --- | --- | --- |
| PVCS lifetime while the memory of the VMM goes away | `0045` | `stress reap` | `WARNING` in `gfn_to_pfn_cache_invalidate_start()`: the page goes while the vCPU is in the guest. Not in each run (below) |
| PVCS lifetime while a memory slot changes | none: `0011` and `0024` hold | `stress slots` | no fault of the page; a `WARNING`, closed by `0052` |
| Paging mode and CR3 in `handle_hc_load_pagetables()` | `0046` | `abi pgtbl` | CR4.LA57 changed with a refused PGD; a table of 5 levels loaded as one of 4 |
| `SYSRET` and the selectors of the frame | `0047` | `abi sysret` | CS `0x23` ran as `0x33` |
| `STAR` and a NULL SS | `0048` | `abi star` | CS `0xfff8` taken |
| `TSC_AUX` and CPUID faulting: the status of the write | `0049` | `abi cpuidfault`, `abi tscaux` | CPUID faulting offered on a CPU that is not from Intel, and a write that did nothing gave 0. With `boot/pvm-inject.diff`, `abi tscaux`: a refused `0xbad` gave 0, and the guest read `0x2`, the value of the host |
| L1D flush before guest entry | none: not needed (below) | none | none |
| Host `WARNING` when a guest does not enter PVM mode | `0052` | `abi rerun`, `abi realirq` | a `WARNING`, and `Inject event in non-PVM mode` |

The review of the whole module for this work found more:

| Item | Patch | Test | Red |
| --- | --- | --- | --- |
| On an AMD CPU with `INVLPGB` a guest and a process of the host can have the same PCID, and so read and write the memory of each other | `0044` | none: no machine has it | not shown |
| On a CPU with IBT a guest could write `MSR_IA32_U_CET` | `0050` | `abi cet` | with `boot/pvm-inject.diff`, which plays a CPU with IBT: IBT offered, and the write gave 0. No CPU of a run has it |
| On a CPU with Meltdown a guest can read all memory of the host, and nothing said so | `0051` | the module load with `PVM_CPU=Skylake-Server` | the module loads |
| The handler of the last host interrupt ran again for each round of the emulator | `0052` | `abi staleirq` | 5125 calls for 5000 rounds in 0.56 s |
| The top page table is a copy: memory hotplug would break it | `0053` | none: Kconfig rules it out | not possible in this kernel |

Two readers that are no persons read the switcher and the shadow page tables on 2026-12-26. They
found four more, all by reading. The lead has checked the first in the code:

| Item | Patch | Test | Red |
| --- | --- | --- | --- |
| **An NMI in the switcher goes back with the page table of the host: the guest can run on the address space of the VMM** | `0054` | none: it needs an NMI in some ten instructions | not shown |
| A flush of a PCID that was asked for is left out when the shadow root is not valid. Memory of the same guest only | `0055` | none | not shown |
| The hypercall for one address misses PCIDs whose root KVM has forgotten. The same guest only | `0056` | none | not shown |
| A guest can make its range of addresses smaller, and the entries outside of it stay in use | `0057` | none | not shown |

The nested check passes with the four (run 51898568556 of 2026-12-26: KVM below the host, and TCG with 4
and 5 levels). It shows that nothing else broke, not that these faults are gone.

Two of their questions are open: `pvm_prepare_switch_to_guest()` drops the result of each
`kvm_set_user_return_msr()`, and `gfn_to_pfn_cache_invalidate_all()` may let a page of the PVCS go before
the switcher has left it.

### Why there is no L1D flush

`kvm_intel` flushes the L1D cache for L1TF because a guest with EPT writes its own
page tables. With `ept=0` it does not flush (`VMENTER_L1D_FLUSH_EPT_DISABLED`):
the CPU then uses only the shadow page tables that KVM writes. PVM always has
shadow page tables. KVM writes no address of the guest into an entry that is not
present, other than in an MMIO entry, which `shadow_nonpresent_or_rsvd_mask`
covers. This is not tested, and not reviewed by a second person.

### What a hostile guest can try against the host

A guest is a program in user mode with the page table that KVM made for it, and
with four doors into the host: `SYSCALL`, an exception, an interrupt, and the memory
that it shares. **"Not tested" means: only the author of the patches read the source. No
test shows it, and no second person has reviewed it. It is no proof.**

| The guest tries | What stops it | Shown by |
| --- | --- | --- |
| a root page table outside of its memory, or one that a slot change took away | `0007`, `0012`: the vCPU ends and the root goes | `idle` |
| a PGD with reserved bits, another paging mode, unknown flags | `0046`: `#GP`, and nothing changes | `abi pgtbl` |
| a mapping at an address of the host | `pvm_disallowed_va()` in each page table walk: a fault for the guest | not tested, not reviewed by a second person; `stress fuzz` uses such addresses and found no fault |
| a non-canonical `RIP`, `RSP`, `LSTAR` or GS base, to fault in the switcher | the MSR checks of KVM, `canonical_rcx` before `SYSRET`, `IRET` with its fixup for the rest, `0004` and `0005` for the bases | `stress fuzz` |
| any CS and SS in the frame of the return | RPL 3 is forced, `IRET` checks them, and `0047` keeps `SYSRET` for the two that it loads | `abi sysret`, `stress fuzz` |
| `IOPL`, `VM`, `VIF` or no `IF` in `RFLAGS` | `SWITCH_ENTER_EFLAGS_ALLOWED` and `_FIXED` | not tested, not reviewed by a second person; `stress fuzz` uses such values and found no fault |
| a breakpoint on code or data of the host | `pvm_eff_dr7()` drops it, `0013` drops reserved bits | not tested, not reviewed by a second person |
| a TLS descriptor that is code, a gate or 16-bit | `tls_desc_okay()`; DPL 3 is forced | not tested, not reviewed by a second person; `stress fuzz` uses such values and found no fault |
| a PVCS page that the VMM or the host takes away while the switcher writes to it | `0011`, `0024`, `0045`: the host waits until the vCPU is out | `stress slots`, `stress reap` |
| TLB entries of another process, guest or of the host | an ASID for each vCPU, `0008` to `0010`, `0028`, `0032`, `0038`, `0039`, and `0044` for `INVLPGB` | `stale`, `recycle`; `0044`: not tested, not reviewed by a second person |
| to leave a register of its own in the CPU: CPUID faulting, PKRU, `TSC_AUX`, `U_CET`, `DEBUGCTL` | `0021` to `0023`, `0026`, `0049`, `0050`, the user-return MSRs | `cpuid`, `abi cpuidfault`, `abi tscaux`, `abi cet`; PKRU and `DEBUGCTL`: not tested, not reviewed by a second person |
| to read registers of the host after a fault in the switcher | `0040`: a clean frame | not tested, not reviewed by a second person |
| speculation: Spectre v2, BHI, RETBleed, SRSO, MDS and its family | `0033` | the bytes of the switcher in the log. That they stop an attack: not tested, not reviewed by a second person |
| Meltdown | `0051`: no load on such a CPU | the module load |
| L1TF | the shadow page tables (above) | not tested, not reviewed by a second person |
| to fill the log or stop a host with `panic_on_warn` | `0052` | `abi rerun`, `abi realirq`, `stress fuzz` |
| an emulator fault with privileged instructions | the emulator of KVM, the same as for `kvm_intel` | `stress fuzz`, 19 instructions |
| more CPU time or memory than its share | nothing in `kvm_pvm`: use cgroups for the VMM | none |

What this does not stop: a guest has the side channels of each user program of the
host (cache, TLB, prefetch), so it can find the KASLR base of the host. A bug in
the shadow MMU of KVM is open to each PVM guest, and to a guest of `kvm_intel`
only with `ept=0` or nested.

### Mitigations

Mitigations on the PVM entry and exit paths are in the podos port since patch
`0033` (host) and `0035` (guest). Reviewed by nobody of the PVM project.
`virt-pvm/linux` `pvm-612` and `kholia/linux` `pvm-730` have none of
`UNTRAIN_RET`, `CLEAR_BRANCH_HISTORY` and `CLEAR_CPU_BUFFERS` there.

### The hang on a CPU with 5-level paging

The nested check hung on Intel Xeon Platinum 8370C and Xeon 6973P-C. The cause is
the guest and not the CPU: with 5-level paging it moved to a wrong address
(`0037`), and `0025` repairs the host side. Each host with `la57` had it, and TCG
shows it with `PVM_LEVELS=5`.

## What is tested, and what is not

"Before" is `pvm-host` with `0001` to `0043` (run 51726044900), "after" has `0044` to
`0053` (run 51818199202). Each result is with KVM below the host, on 2026-12-25 (runs
51822116236 and 51823046739: 16 runners, before and after on the same machine).

| CPU | Runners | Page table levels | Before | After |
| --- | --- | --- | --- | --- |
| AMD EPYC 7763 | 4 | 4 | `abi` and `stress` fail | all pass |
| AMD EPYC 9V74 | 2 | 4 | `abi` and `stress` fail | all pass |
| AMD EPYC 9V45 | 3 | 4 | `abi` and `stress` fail | all pass |
| Intel Xeon 6975P-C | 5 | 4 | `abi` and `stress` fail | all pass |
| Intel Xeon 6973P-C | 1 | 4 and 5, and a guest of 4 on a host of 5 | `abi` and `stress` fail (4 levels) | all pass |
| Intel Xeon Platinum 8573C | 1 | 4 and 5, and a guest of 4 on a host of 5 | `abi` and `stress` fail (4 levels) | all pass |
| TCG (`-cpu max`) | a leased machine | 4 and 5 | `abi` fails | `idle` and `abi` pass |

"All" is each test of `pvm-nested.sh`. Each runner also passed with the CPU model
Skylake-Server. Before the patches, `star`, `pgtbl`, `sysret`, `rerun`, `staleirq` and
`realirq` of `abi` fail on each of the 16 runners. `cpuidfault` fails with
`setcpuid=cpuid_fault` on each of the 9 AMD runners. `stress reap` needs an exact moment: it
failed on 6 of the 16 (4 times EPYC 7763, 1 time 9V74, 1 time 6975P-C) and under TCG,
and never after the patch. The Xeon 6973P-C hung at 5 levels before `0037`, as the
8370C did, and passes now.

Not tested:

* **Any host with no hypervisor below it.** All runs are nested or under TCG.
* **An AMD CPU with `INVLPGB` (Zen 3 and later) on bare metal.** `0044` is for this CPU
  and is only read. KVM does not show `INVLPGB` to a guest.
* **Intel Xeon Platinum 8370C with the repairs.** It hung before `0037`.
* A CPU with Meltdown itself: the tests use a CPU model on a CPU that does not have it.
* A CPU that shows IBT to the host, for `0050`.
* An attack that uses speculation, on any CPU.
* More than 2 CPUs in a guest, a run of hours, and Firecracker or Cloud Hypervisor.

### What the module refuses

`kvm_pvm` does not load, and says why in one line of the kernel log, when:

* the host uses KPTI (`pti=off` turns it off);
* the CPU has Meltdown, and `allow_meltdown=1` is not given;
* the host uses FRED (`fred=off` turns it off);
* the CPU has no `fsgsbase`, `rdtscp` or `cx16`;
* `cpuid_intercept=1` is given on a CPU that is not from Intel or has no CPUID faulting.

**`allow_meltdown=1` means: each program in each guest can read all memory of this
host, with the passwords and keys of everybody on it.**

## What is left before the HOLD goes

An independent reader (GPT-6.2 Astra) has read the switcher (`entry_64_switcher.S`), the changes of PVM in
`entry_64.S` and `calling.h`, `pvm.c` and the shadow page tables on 2026-12-26. The owner takes this
reading: no person has to read these parts (`docs/decisions.md`). It found the way to SYSRET, the flags
and selectors of the guest, #DB and #MC from the kernel, and the exit to the host right. These points are left:

1. A new reader for `0054` to `0057`: they came after the reading, and no test shows their faults. `0054` is the
   important one: the end of an NMI that came in the switcher.
2. `pvm_prepare_switch_to_guest()` drops the result of each `kvm_set_user_return_msr()`. When the host refuses
   one, the guest runs with the entry point of a system call that was there before. Stop the run of the CPU then, or show
   that no host can refuse these values.
3. What the reader could not see, because the files were not in its set. Give them to the next one:
   * `sync_regs()`, `fixup_bad_iret()` and the stubs of the IDT: does an exception of the guest, or an IRET that fails,
     keep the registers of the host task?
   * the page tables of the TSS and of the CPU entry area: can the guest read the addresses of the host there?
   * the mask of the flags at SYSCALL, FS and GS, DR7, XCR0 and PKRU, and the MSRs that go back to the host;
   * the macros of the mitigations, on the ways that run host code before `switcher_return_from_guest`.
4. `gfn_to_pfn_cache_invalidate_all()` (`virt/kvm/pfncache.c`) against the last access of the switcher to the PVCS page:
   can the page be free before?
5. The shadow page tables: races between CPUs, a TLB flush that comes late, and the ways that fill entries ahead.
6. Reviewed in part only: the common emulator of KVM with the state of a PVM guest, the mitigations of a host that is
   itself a VM, the end of a VM (what is freed, and in which order), and the limits of the memory that a guest can make
   the host use.
7. The runs that no machine of podos can do (T-280).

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
lock). In each other file the change of PVM is the same, line by line, as on
7.3.6. Files with a large change in 7.4 that PVM also touches:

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
* a long run, more than 2 guest CPUs, swap in the guest, live migration, and a
  debugger on the guest (the DR6 change);
* a host with no hypervisor below it, and Firecracker or Cloud Hypervisor as
  the VMM.

## The fixes of `virt-pvm/linux` after our base

`pvm-730` holds the branch `pvm-612` as it was at `56dd71cb48aa` ("Expose PKU").
Read on 2026-12-24: each later commit of that branch, and each open issue. A
patch number is a file in `patches/pvm-74/`; its header gives the origin.

Taken, host side:

| Item | Commit | Patch |
| --- | --- | --- |
| `#42`, `#47` | `a8efafa7d327`, `9658d9a60a69` | `0007`, `0012` |
| `#40` | `27e30b93f629` | `0025` |
| `#34` | `201d5eddaebc` (on `pvm-612`: `9a5f15e83e89`) | `0023` |
| `#34`, HWCR side | podos | `0026` |
| `#43`, `#44` | `923388379078`, `375ddfec75d2`, `4eda64559ec9`, `ff885a058861` | `0008`, `0009`, `0010`, `0028` |
| `INVPCID` on a host with `nopcid` | podos | `0032` |
| `#39`, `#45` | `c40ad9486311`, `ba0667d900e1`, `32a6eea92b84` | `0011`, `0024` |
| `#46` | `b5f1d0455bd6` | `0013` |
| `#36` | `8f413ca9fd5d` | `0003` |
| `#37` | `b43ad5a64fe5`, `0e49a3dfdb8f` | `0004`, `0005` |
| `#38` | `d372749022d6` | `0006` |
| `#41` | `3a3e59e10d53` | `0027` |
| `#30`, `#32` | `f157a4af8347` | `0021` |
| PKRU state after a run | podos | `0022` |
| Switcher mitigation | podos | `0033` |
| DR6 of a debug exception | podos | `0034` |
| CS and SS in `KVM_GET_SREGS` | `ba4197a77dde` | `0020` |
| ORC table flags of a module | `2d7c16c2e045` | `0036` |

Taken, guest side: `1da0f686ccfc` (`0014`), `4b6886d68202` (`0015`),
`6bfe4a51e6e8` (`0016`), `d011b75411b0` (`0017`), `fa47cdd1732f` (`0018`),
`5574eae32b30` (`0019`), `712275db5a20` (`0029`), `7ee5bb619948` (`0030`: the
BPF JIT cut a per-CPU address to 32 bits), `3d085a93f5eb` (`0031`), and the
mitigations of the guest entry code (podos, `0035`).

Not taken:

| Commit | Why |
| --- | --- |
| `dd6127f0ebca`, `795b90fd215c`, `91e9c9be4472` (`#24`, `#33`) | Linux 7.4 has them |
| `c9388c8a673d`, `27a3e63537f7`, `058b653de483`, `2cf111614962` | for GCC; podos builds with Clang and LLD |
| `fffd657bacf6` | podos has no Rust in a kernel, and `RANDOMIZE_BASE` is on |
| `92280c864959` | a symbol for modules; `pvm-guest` has no modules |
| `10bf286124c2`, `34bcd685b996` | livepatch and Xen PV of a PIE kernel; the guest has none of the two |
| `04de4e6c2ae9` | KASLR of an EFI boot; a PVM guest skips KASLR and boots with no EFI |
| `49419d1bfc42` | types of a header for user space; no change of the code |
| `58902213f660`, `628879594246`, `a7dc7566a6d0` (`#25`) | a fixed address window for live migration between hosts. It refuses a host with memory KASLR. podos keeps KASLR and has no live migration |

## Test results

`boot/pvm-guest.c` and `boot/pvm-tests.c`, on 2026-12-24. "Before" is the port
with `0001` and `0002` only (run 51521583212), "after" has the fixes to `0036`.
Before and after ran on the same machine (run 51545992232).

| Item | Before | After |
| --- | --- | --- |
| `#43`, guest with `nopcid` | Check failed on each 4-level host (2560 of 2560) | 0 failures |
| `#44`, 10 processes on one CPU | Check failed on AMD EPYC 7763 and 9V74 (7732 and 12019); 0 on Intel Xeon 6975P-C | 0 failures |
| `#34` | Check failed on Intel; the AMD hosts offer no CPUID faulting to the guest | No failure |
| `#42`, a root at 64 GiB in a guest of 1 GiB | Check failed on the AMD hosts; passed on Intel Xeon 6975P-C | Pass |

## Mitigations of the switcher

The test prints the bytes of the switcher from the memory of the running
kernel. In them, after the alternatives:

* on AMD EPYC 7763 (`Safe RET`), the call of the function that untrains the
  return predictor, before the first `RET`;
* with the CPU model Skylake (`mds: Vulnerable: Clear CPU buffers attempted`),
  `VERW` between the last `SWAPGS` and the return to the guest;
* objtool no longer reports `switcher_enter_guest: RET before UNTRAIN`.

Not seen in a running kernel: the loop that clears the branch history, and the
IBPB on a VM exit. The live path was not measured.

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
  `pti=off` on the host command line and its parameter `allow_meltdown=1`. That
  removes the Meltdown mitigation of the host: each guest can read all memory of the
  host. Do it only for guests that you trust. Record this choice per host.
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

* `PodUtils/podvm#715`: the measurements and host notes.
* `PodUtils/podos#1`: the fleet kernel and its fragment.
* `hardware_cap_check` in `arch/x86/kvm/pvm/pvm.c` of `pvm-730`: the
  checks of KPTI, FRED and the CPU features.
* `virt-pvm/misc`, `pvm-get-started-with-kata.md`: `pti=off`, and no
  `kvm_intel` or `kvm_amd` beside `kvm_pvm`.
