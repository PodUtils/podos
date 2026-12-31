# Index

Each entry of the work record, one row each, sorted by id. Each entry lives
in the area file that its row links. It closes there after its Prove commands
pass and its Done section is written.

`TODO/PROGRESS.md` holds the only work order. `TODO/RULES.md` gives the rules
of the record. `TODO/issues.md` maps each GitHub issue to its entries.

## Values

**Priority.**

- **P0**: correctness fails, data is lost, or the process stops.
- **P1**: work on the path of the next milestone, or a required gate.
- **P2**: worth doing; nothing fails without it.
- **P3**: worth recording so nobody must rediscover it.

**Effort.** `S` is less than one day. `M` is some days. `L` is one week.
There is no `XL`: split larger work into two entries.

**Status.** `open`, `partial`, `blocked`, or `done` (`TODO/RULES.md`).

**Milestone.** As in `TODO/ROADMAP.md`: M0 Bootstrap and design, M1 Kernel targets, M2 Userland images, M3 Release and cross-rung proof.

**Category.** `defect`, `feature`, `measurement`, `release`, `chore`,
`research`, or `docs`.

## Entries

**239 entries: 53 open, 23 partial, 0 blocked, 163 done.**

| Priority | open | partial | blocked | done | total |
| --- | --- | --- | --- | --- | --- |
| P0 | 1 | 0 | 0 | 2 | 3 |
| P1 | 1 | 8 | 0 | 66 | 75 |
| P2 | 21 | 8 | 0 | 68 | 97 |
| P3 | 30 | 7 | 0 | 27 | 64 |
| **All** | 53 | 23 | 0 | 163 | 239 |

| ID | Priority | Effort | Milestone | Category | Status | Item |
| --- | --- | --- | --- | --- | --- | --- |
| [T-001](bootstrap.md) | P1 | M | M0 | chore | done | Bootstrap repository build scripts, CI gate, pin verification, and ghcr.io release scaffold |
| [T-002](bootstrap.md) | P1 | M | M0 | research | done | Research user-space kernel rungs and fix the distribution design (GitHub #1) |
| [T-003](core.md) | P1 | L | M1 | feature | done | Native x86_64 and arm64 KVM kernel targets with built-in tuning defaults (GitHub #1) |
| [T-004](core.md) | P2 | L | M1 | feature | done | PVM host and guest targets and User-Mode Linux ARCH=um target (GitHub #1) |
| [T-005](core.md) | P1 | L | M2 | feature | done | Shared-layer trusted host and untrusted agent-box userland in OCI, erofs, and ext4 formats (GitHub #1) |
| [T-006](core.md) | P1 | M | M3 | release | done | Multi-arch tagged release on ghcr.io with SHA256SUMS, Sigstore attestations, and cross-rung boot proof (GitHub #1) |
| [T-007](core.md) | P1 | M | M1 | feature | done | The unkernel bundle built by podos with the podvm patch series (GitHub #2) |
| [T-008](core.md) | P1 | S | M1 | feature | done | The pvm-guest kernel target for podvm's machine tier (GitHub #2) |
| [T-009](core.md) | P1 | M | M1 | feature | done | TCG guest kernels for riscv64, loongarch64, ppc64le, s390x and arm64 (GitHub #2) |
| [T-010](core.md) | P1 | M | M1 | feature | done | The pvm-host kernel package with the security notes (GitHub #2) |
| [T-011](core.md) | P2 | S | M1 | defect | done | The patched mkfs.erofs of unkernel crashes now and then while it builds a distro image (GitHub #2) |
| [T-012](core.md) | P3 | S | M1 | defect | done | The build ID of the tcg-loongarch64 vmlinux depends on the build path (GitHub #2) |
| [T-013](core.md) | P2 | S | M1 | defect | done | The UML seccomp stub built by clang 22 crashes the first user process (GitHub #1) |
| [T-014](core.md) | P3 | S | M1 | defect | done | The clang UML binary differs between CI and the session host (GitHub #1) |
| [T-015](core.md) | P2 | S | M1 | defect | done | unkernel.wasm differs between two builds of the same inputs (GitHub #2) |
| [T-016](core.md) | P1 | S | M1 | feature | done | The unkernel bundle with kw.cache= of kwemu (GitHub #2) |
| [T-017](core.md) | P1 | S | M1 | feature | done | A manifest per kernel target and the UML mode line (GitHub #4) |
| [T-018](core.md) | P2 | M | M1 | feature | done | An opt-in uml-smp variant with BBRv3 (GitHub #4) |
| [T-019](core.md) | P3 | M | M1 | feature | done | A static LKL library for musl (GitHub #4) |
| [T-020](core.md) | P2 | S | M3 | release | open | A post-quantum co-signature of the release SHA256SUMS |
| [T-021](core.md) | P1 | L | M1 | feature | done | Static QEMU built by podos: system and user-mode emulators, qemu-img, firmware (GitHub #5) |
| [T-022](core.md) | P1 | M | M1 | feature | done | The QEMU variants qemu-pcache and qemu-pcid built by podos (GitHub #7) |
| [T-023](core.md) | P1 | M | M1 | feature | done | Cloud Hypervisor built from source by podos (GitHub #5) |
| [T-024](core.md) | P2 | M | M1 | feature | done | Firecracker built from source by podos (GitHub #5) |
| [T-025](core.md) | P1 | S | M1 | feature | done | virtiofs in every guest kernel target (GitHub #7) |
| [T-026](core.md) | P3 | M | M1 | feature | open | A static LKL runner (GitHub #8) |
| [T-027](core.md) | P1 | S | M1 | defect | done | PCI on tcg-loongarch64 and no 8250 IRQ probe in pvm-guest (PodUtils/podvm#747) |
| [T-028](core.md) | P2 | S | M3 | feature | done | A manifest for each hypervisor asset |
| [T-029](core.md) | P1 | S | M1 | feature | done | A static r64m for arm64 hosts (PodUtils/podvm#750) |
| [T-030](core.md) | P2 | S | M1 | feature | done | A static arm64emu-user for x86_64 and arm64 hosts (PodUtils/podvm#750) |
| [T-031](core.md) | P3 | S | M1 | defect | done | The pinned LLVM cannot link a static aarch64 musl C program |
| [T-032](core.md) | P3 | M | M1 | defect | open | FIFO and socket nodes on kw9p (GitHub #18) |
| [T-033](core.md) | P2 | M | M1 | feature | done | bpf(2) and cgroup BPF in the TCG and UML guest kernels |
| [T-034](core.md) | P2 | S | M1 | feature | done | The BPF JIT, always on, in the host kernels |
| [T-035](core.md) | P2 | M | M1 | feature | done | BTF in the kernels |
| [T-036](core.md) | P3 | S | M3 | research | open | A second study of ebpfos |
| [T-037](core.md) | P2 | S | M1 | defect | done | The system clock from the RTC in the tcg-* guests |
| [T-038](core.md) | P3 | M | M2 | feature | open | The operator items of the host image layer (GitHub #3) |
| [T-039](core.md) | P3 | M | M1 | defect | done | The clock of tcg-loongarch64 from the ls7a RTC of QEMU |
| [T-040](core.md) | P2 | M | M1 | defect | done | Static host tools in the linux-headers packages |
| [T-041](core.md) | P1 | M | M1 | defect | done | The EROFS Zstd decoder in the UML and guest kernels (GitHub #24) |
| [T-042](core.md) | P1 | M | M2 | defect | done | The systemd ordering cycle of agent-box and a systemd-analyze gate (GitHub #21) |
| [T-043](core.md) | P2 | L | M2 | feature | done | The dev profile of agent-box with the check tools of PodUtils (GitHub #21) |
| [T-044](core.md) | P2 | L | M3 | release | done | Image manifests, a release index and per-arch set digests (GitHub #22) |
| [T-045](core.md) | P2 | S | M3 | release | done | The signature of SHA256SUMS at the ref of the release tag (GitHub #22) |
| [T-046](core.md) | P2 | S | M3 | release | done | A latest index pointer at a fixed URL (GitHub #22) |
| [T-047](core.md) | P2 | M | M1 | defect | done | Kernel built-in guarantees and the VPS boot drivers (GitHub #22) |
| [T-048](core.md) | P2 | L | M2 | feature | done | An opt-in Incus container profile with an offline payload (GitHub #23) |
| [T-049](core.md) | P3 | S | M1 | chore | open | Zig 0.17.1 in the pinned toolchain of the kernels (static-pkgs COORD-011) |
| [T-050](core.md) | P1 | S | M1 | defect | done | The virtual network devices of the pod-lab labs in the guest kernels (PodUtils/podvm#790) |
| [T-051](core.md) | P2 | S | M1 | defect | done | The build-id of msm.ko changes between two builds of native-arm64 |
| [T-052](core.md) | P1 | M | M1 | feature | done | A host-loopback option of -netdev user in the QEMU of podos (PodUtils/podvm#795) |
| [T-053](core.md) | P1 | M | M1 | defect | done | The UML kernels panic in vector_net_open on the tap transport (GitHub #32) |
| [T-054](core.md) | P2 | M | M2 | defect | done | agent-box under UML: the user@0 unit, and a seed for identity and network (GitHub #33) |
| [T-055](core.md) | P3 | M | M1 | docs | done | The UML requirements on a locked-down host, the measured numbers, and openssl speed (GitHub #34) |
| [T-056](core.md) | P2 | S | M1 | defect | done | The other mainline fixes of the UML vector driver |
| [T-057](core.md) | P2 | S | M1 | chore | done | Take podcrates v0.91.0 (watchers, issue-sync, the record checker) |
| [T-058](core.md) | P2 | M | M1 | feature | done | The seccomp-mode overhead series of uml-smp, and a boot check that measures (GitHub #36) |
| [T-059](core.md) | P1 | S | M1 | defect | done | An SMP UML hangs on SIGTERM in last_ditch_exit (GitHub #37) |
| [T-060](core.md) | P3 | S | M1 | feature | done | The vDSO with the host clock for uml (ptrace mode) |
| [T-061](core.md) | P2 | S | M1 | defect | done | The stub of a ptrace-mode UML keeps the physical memory FD open |
| [T-062](core.md) | P2 | M | M1 | defect | done | A host system call of guest code in a ptrace-mode UML can remap the physical memory file |
| [T-063](core.md) | P2 | M | M2 | defect | done | docker.service does not finish its start under UML on a cloud container |
| [T-064](core.md) | P1 | S | M1 | defect | done | A UML guest livelocks when the host refuses a mapping at vm.max_map_count (GitHub #36) |
| [T-065](core.md) | P2 | M | M1 | feature | done | The compute series of GitHub #36 for UML: string instructions, THP, the small code model, SIMD CRC and crypto |
| [T-066](core.md) | P2 | S | M1 | feature | done | Pair each UML CPU and its stub on host CPUs; the bimodal spin of a 2-vCPU host (GitHub #36) |
| [T-067](core.md) | P1 | M | M1 | defect | done | A TLB flush of SMP UML does not reach the stubs that run on other UML CPUs (GitHub #39) |
| [T-068](core.md) | P2 | S | M1 | defect | done | Each seccomp stub of uml-smp holds the guest memory file as FD 3; document it and narrow the mmap filter (GitHub #40) |
| [T-069](core.md) | P2 | M | M1 | feature | done | Free page reporting of a UML guest to the host (GitHub #41, item 1) |
| [T-070](core.md) | P3 | M | M1 | feature | open | Fewer host mappings for UML guest memory (GitHub #41, item 7) |
| [T-071](core.md) | P3 | M | M1 | research | partial | The UML performance backlog of GitHub #41 (items 2 to 6 and 8 to 10) |
| [T-072](core.md) | P2 | S | M1 | defect | done | CPUSETS, CFS_BANDWIDTH, FANOTIFY and bridge VLAN filtering in the UML kernels (GitHub #42) |
| [T-073](core.md) | P3 | M | M2 | feature | done | Incus in agent-box: the root size, an Incus layer, and the FORWARD policy of Docker (GitHub #42) |
| [T-074](core.md) | P1 | S | M1 | defect | done | The fixes of an independent review of the series of GitHub #36 for uml-smp (patch 0035) |
| [T-075](core.md) | P2 | M | M2 | defect | done | docker.service does not finish its start under UML when the host CPUs are busy |
| [T-076](core.md) | P3 | S | M2 | defect | done | The words uml_spin= and uml_pin= go on to the init of the guest |
| [T-077](core.md) | P2 | M | M2 | defect | done | user_page() of UML uses a guest page with no reference |
| [T-078](core.md) | P3 | M | M2 | feature | open | Seccomp mode: a boot option that keeps no memory FD in the stub between batches (GitHub #40, ask 3) |
| [T-079](core.md) | P3 | S | M2 | defect | done | Seccomp mode: the stub keeps its start stack, and a host vvar page kills it with SIGBUS |
| [T-080](core.md) | P3 | S | M2 | defect | done | UML relays a SIGBUS of guest code in ptrace mode with a stale fault address |
| [T-081](core.md) | P2 | S | M1 | defect | done | zswap without its shrinker: a memory cgroup at memory.max gets an OOM kill and no swap |
| [T-082](core.md) | P3 | S | M2 | research | done | A pooled stub keeps the host mappings of the MM it served |
| [T-083](core.md) | P3 | S | M2 | defect | done | userfaultfd is off in each kernel target but s390x |
| [T-084](core.md) | P2 | S | M3 | chore | done | The gate builds the /init of the boot check for each architecture |
| [T-085](core.md) | P1 | S | M3 | feature | done | boot_requirements in each kernel manifest (PodUtils/podcrates#327) |
| [T-086](core.md) | P1 | S | M1 | defect | done | The ubd COW file loses bitmap bits on disk, and a later boot reads stale blocks (GitHub #45) |
| [T-087](core.md) | P2 | S | M1 | feature | done | A COW check in the UML boot checks (GitHub #45, ask 4) |
| [T-088](core.md) | P2 | M | M1 | feature | done | A COW that moves between hosts: the base, the data disk and the checkpoint (GitHub #46) |
| [T-089](core.md) | P2 | S | M1 | feature | done | qemu-storage-daemon with the FUSE export, and qemu-nbd (GitHub #47) |
| [T-090](core.md) | P3 | S | M3 | chore | partial | The checked start of a development profile (GitHub #48) |
| [T-091](core.md) | P2 | S | M1 | defect | done | A flush of the guest does not sync the ubd file of the host |
| [T-092](core.md) | P2 | S | M1 | defect | done | The hostvdso check failed one time: a trapped clock_gettime gave 0 and no time |
| [T-093](core.md) | P2 | S | M1 | defect | done | The unkernel build stops when git.kernel.org gives an empty file for some minutes |
| [T-094](core.md) | P1 | M | M2 | feature | done | The parts of a VM that is an ordinary process: an Ubuntu disk and passt |
| [T-095](core.md) | P1 | L | M1 | feature | done | uml-inproc: the guest kernel in the process of its guest |
| [T-096](core.md) | P1 | S | M1 | defect | done | The TLB sync of UML can undo a change of a page table entry |
| [T-097](core.md) | P2 | S | M1 | defect | done | uml and uml-smp have no IPv6 NAT: Docker makes no network with IPv6 |
| [T-098](core.md) | P2 | M | M1 | defect | done | A guest can end a program while its free memory goes back to the host |
| [T-099](core.md) | P2 | M | M1 | defect | done | uml-inproc stands still while the host refuses one more thread |
| [T-100](core.md) | P1 | S | M1 | defect | done | uml-inproc: a program in a time namespace can spin for ever in the vDSO |
| [T-101](core.md) | P2 | S | M1 | feature | partial | vm.yml can take the image of an earlier run |
| [T-102](core.md) | P1 | S | M1 | defect | done | uml-inproc: the guard takes a wrapped MemAvailable of lxcfs as a large host |
| [T-103](core.md) | P2 | S | M1 | defect | done | uml-inproc: after a panic of the guest, the host process does not end |
| [T-104](core.md) | P2 | S | M1 | defect | partial | The link of a UML kernel uses the GNU ld of the host |
| [T-105](core.md) | P1 | M | M1 | feature | done | The unkernel bundle for a distribution with systemd |
| [T-106](core.md) | P2 | S | M2 | feature | partial | Build each image in a container, for both architectures |
| [T-107](core.md) | P1 | M | M2 | feature | partial | The image web: a stock systemd for a browser tab |
| [T-108](core.md) | P1 | M | M3 | feature | done | The golden snapshot and the system checks of the image web in each release |
| [T-110](core.md) | P2 | S | M1 | measurement | partial | No check runs the faults of the vector driver that patch 0011 fixes |
| [T-111](core.md) | P1 | M | M1 | defect | done | An idle UML kernel loses the wake of a disk request or a packet |
| [T-112](core.md) | P3 | M | M1 | defect | done | A guest signal handler that interrupts the host clock function and forks |
| [T-113](core.md) | P1 | M | M1 | defect | done | A host SIGTERM or SIGINT can cost the last writes of a UML guest |
| [T-115](core.md) | P3 | M | M2 | feature | done | The LKL library is on Linux 6.18: its port to 7.4 hangs before init |
| [T-116](core.md) | P1 | L | M1 | defect | partial | PVM host interface updates and open review items |
| [T-117](core.md) | P1 | S | M1 | defect | done | tcg-riscv64: the first JITed BPF program panics the kernel |
| [T-118](core.md) | P1 | S | M1 | defect | done | pvm-guest: a BPF program with a per-CPU map panics the guest |
| [T-120](core.md) | P1 | M | M1 | defect | partial | uml-inproc: a guest CPU enters the host process of a program that ends |
| [T-121](core.md) | P2 | S | M1 | defect | done | uml-inproc warns at the boot with more guest CPUs than host CPUs |
| [T-122](core.md) | P1 | M | M1 | defect | partial | uml-inproc: the host ends a process of the guest with SIGSEGV |
| [T-127](core.md) | P3 | M | M1 | defect | open | uml-inproc: a program that reads, copies or cuts its own code meets the jumps |
| [T-128](core.md) | P1 | M | M1 | defect | done | uml-inproc: a mapping that only reads a program shows changed bytes |
| [T-129](core.md) | P1 | M | M1 | defect | done | uml-inproc: one single step of a debugger ends the machine |
| [T-130](core.md) | P2 | M | M2 | defect | done | unkernel: a save is refused while a program is traced or its vfork parent waits |
| [T-131](core.md) | P3 | L | M2 | feature | open | unkernel: a stored machine starts only with the same count of CPUs |
| [T-132](core.md) | P3 | L | M2 | feature | open | unkernel: packs for the 64-bit kernel and for more than one CPU |
| [T-133](core.md) | P3 | L | M3 | feature | open | unkernel: native WebAssembly programs in place of hot guest programs |
| [T-134](core.md) | P2 | M | M3 | feature | open | The feature layers of images/systems as files of a release |
| [T-135](core.md) | P3 | S | M1 | defect | open | tb-link of riscv64 stopped once under qemu-pcache, not explained |
| [T-140](core.md) | P1 | M | M1 | defect | done | A discard sends the same free area again for each deleted file |
| [T-141](core.md) | P1 | M | M1 | defect | done | hostfs share handling and attributes (GitHub #77) |
| [T-145](core.md) | P2 | M | M2 | feature | done | The disk of a UML kernel does not see that its file grew |
| [T-146](core.md) | P3 | S | M2 | defect | done | The UML kernels make 13 network interfaces that nobody asked for |
| [T-147](core.md) | P3 | S | M2 | feature | done | The host can only read on the console that it is short of memory |
| [T-150](core.md) | P1 | S | M1 | defect | done | A fork that the host refuses leaves a freed MM in the list of the UML kernel |
| [T-151](core.md) | P1 | M | M1 | feature | done | The patches of PR #71 in the common UML kernels (GitHub #72, #73, #74, #75) |
| [T-152](core.md) | P1 | S | M1 | defect | done | gVisor maps a sealed table into each stub, and no UML kernel starts there |
| [T-153](core.md) | P1 | M | M3 | feature | partial | A GPU of the host in the guest with no step by hand (GitHub #72) |
| [T-154](core.md) | P3 | S | M1 | measurement | open | uml-smp: a program that had threads gives no stub back to the pool |
| [T-155](core.md) | P3 | M | M1 | defect | done | hostdev=: an ioctl() that waits takes a CPU of the guest |
| [T-156](core.md) | P2 | S | M1 | feature | done | The usual UML kernels lack options that a distribution uses |
| [T-157](core.md) | P1 | S | M3 | defect | open | The released reader of podcrates reads no manifest of podos-artifact-2 |
| [T-158](core.md) | P2 | S | M1 | defect | partial | uml-inproc does not check that the host has FSGSBASE and XSAVE |
| [T-159](core.md) | P2 | S | M3 | feature | done | No boot check proves the mode pvm-guest, and a runner can skip gVisor |
| [T-160](core.md) | P2 | S | M1 | defect | done | The kernel uml accepts seccomp=on, and its guest then loses a process at a SIGBUS |
| [T-161](core.md) | P1 | M | M1 | defect | done | uml-smp on Linux 7.4: one of 50 power-offs by SIGTERM does not end |
| [T-162](core.md) | P3 | M | M2 | defect | done | uml-inproc: the guard cannot tell which of the forked programs has taken the shared memory |
| [T-163](core.md) | P2 | S | M2 | defect | done | uml-inproc: the memory guard ends programs of a crowd that does not grow |
| [T-167](core.md) | P1 | S | M1 | defect | done | uml-inproc: mremap() that grows and moves a file mapping leaks pages |
| [T-168](core.md) | P0 | S | M1 | defect | done | uml-inproc: a huge page stays mapped at the host after it was freed |
| [T-169](core.md) | P0 | L | M1 | defect | done | UML page-table synchronization updates |
| [T-170](core.md) | P1 | S | M1 | defect | done | uml-inproc: no state can be saved after the disk has grown |
| [T-171](core.md) | P2 | S | M1 | defect | done | The heap and .bss have exec permission in each UML kernel |
| [T-172](core.md) | P2 | M | M1 | defect | done | uml-inproc: the waits with no bound, and what ends each |
| [T-175](core.md) | P3 | M | M2 | research | partial | uml-inproc: the speed of the memory guard on an aged guest, and what each program costs the host |
| [T-176](core.md) | P3 | S | M2 | defect | done | A full guest of the other kernels can end a program while memory is free in the lists of its CPUs |
| [T-177](core.md) | P3 | M | M2 | defect | done | uml-inproc: memory of the guest kernel that grows on a short host is not stopped |
| [T-178](core.md) | P2 | M | M2 | defect | done | uml-inproc and uml-smp: a guest CPU makes the holes for free memory |
| [T-179](core.md) | P3 | M | M2 | defect | done | uml-inproc: a fork bomb makes a short host dry for seconds |
| [T-180](core.md) | P1 | S | M1 | defect | done | uml-smp: a program with the alignment check flag loses its stub |
| [T-181](core.md) | P1 | S | M1 | defect | done | uml-inproc: a program with the alignment check flag ends the guest |
| [T-182](core.md) | P2 | S | M1 | defect | open | The check hostvdso fails at times where the host refuses personality() |
| [T-183](core.md) | P2 | M | M1 | measurement | open | uml-smp: threads side by side lose time when they map and unmap memory |
| [T-184](core.md) | P3 | S | M1 | measurement | open | On gVisor the ptrace mode counts a third of the user time as system time |
| [T-185](core.md) | P3 | M | M2 | defect | open | unkernel: a program at an event stop of its tracer still refuses a save |
| [T-186](core.md) | P2 | M | M2 | feature | partial | unkernel: a save writes the code caches of each CPU |
| [T-187](core.md) | P3 | S | M2 | feature | done | images: resume --new-link ends the connections made since the return too |
| [T-188](core.md) | P3 | S | M1 | measurement | partial | unkernel: the cost of the wheel, of touch and of linux/0013 is not measured |
| [T-189](core.md) | P3 | M | M2 | defect | open | unkernel: a desktop gets a key before an earlier click with XInput 2 |
| [T-190](core.md) | P1 | M | M1 | defect | done | The guest kernels lack options that Docker, k3s, Incus, LVM and eBPF tools need |
| [T-191](core.md) | P3 | M | M2 | feature | partial | Options that cost much or that change each container: IPIP, GRE, AppArmor, SCTP, XFS, NFS |
| [T-192](core.md) | P3 | M | M2 | feature | partial | No fentry programs of BPF on tcg-* and pvm-guest |
| [T-193](core.md) | P2 | S | M1 | defect | done | uml and uml-smp take a segment base that an x86 kernel refuses |
| [T-195](core.md) | P2 | S | M1 | defect | done | uml-inproc can stand still when two of its CPUs end the kernel at once |
| [T-196](core.md) | P2 | S | M1 | defect | open | A UML guest whose memory file is on a disk stands still when the host throttles writers |
| [T-197](core.md) | P3 | S | M2 | feature | done | The network driver of UML keeps a batch of packets behind a stopped queue |
| [T-198](core.md) | P1 | S | M1 | defect | done | On gVisor a UML guest can wait for ever for an interrupt whose signal came too early |
| [T-200](core.md) | P3 | M | M2 | defect | open | No UML kernel starts in a machine of uml-inproc |
| [T-201](core.md) | P2 | M | M2 | feature | open | Words that each launcher gives and that the UML kernels can know |
| [T-202](core.md) | P1 | M | M2 | defect | done | A sync in a UML guest waits for the page cache of the host, up to a minute |
| [T-203](core.md) | P2 | S | M2 | feature | open | A UML kernel does not tell its guest what is built into it |
| [T-207](core.md) | P1 | L | M1 | defect | done | uml-inproc stands still while the host holds back a write to its disk |
| [T-208](core.md) | P1 | S | M1 | feature | partial | uml-inproc says nothing when a guest CPU stands still |
| [T-209](core.md) | P2 | S | M1 | defect | done | uml-inproc: two faults of requests between threads, found by reading |
| [T-210](core.md) | P1 | M | M3 | defect | done | No check of podos runs a UML kernel on a host that refuses things |
| [T-211](core.md) | P1 | M | M1 | defect | done | A UML kernel does not say what the host refuses |
| [T-212](core.md) | P1 | S | M1 | feature | done | The CPUs of a UML guest do not follow the host |
| [T-213](core.md) | P1 | S | M1 | defect | done | uml-inproc uses one host CPU when it has more guest CPUs than the host |
| [T-214](core.md) | P3 | S | M2 | feature | open | A UML guest with no mem= gets 64 MB, and each launcher has a formula |
| [T-215](core.md) | P2 | S | M1 | defect | done | A program under memory.max is killed while the swap has room |
| [T-216](core.md) | P2 | S | M1 | measurement | done | 0164 in uml-inproc: measure it again on a kernel with inproc/0134 |
| [T-217](core.md) | P2 | S | M1 | defect | done | uml-smp: an mfence in each barrier between the CPUs of the guest |
| [T-218](core.md) | P3 | M | M2 | feature | open | Downloads of a build that have one source and no pin of podos |
| [T-219](core.md) | P3 | S | M2 | defect | done | Zig stopped one unkernel build with "No available targets" |
| [T-220](core.md) | P3 | S | M2 | defect | done | The headers package of a native kernel can hold a temporary file of kbuild |
| [T-221](core.md) | P2 | L | M1 | feature | open | uml-inproc: a guest CPU writes to the disk itself, and another host thread takes it over when that lasts |
| [T-222](core.md) | P2 | M | M1 | defect | open | UML: calls of the host that can wait and that a guest CPU still makes |
| [T-223](core.md) | P3 | M | M1 | defect | open | uml-inproc: 64 writes that wait for room on the host keep each discard out |
| [T-224](core.md) | P2 | S | M1 | feature | done | No check says that upstream has a patch of podos (GitHub #80) |
| [T-225](core.md) | P2 | S | M1 | defect | done | um x86: arch_fixup() reads the exception table in an old form (GitHub #79) |
| [T-230](core.md) | P2 | L | M1 | feature | open | UML: a write-back for hostfs, so that small writes on a share are fast again |
| [T-231](core.md) | P1 | S | M1 | defect | done | uml-smp: a program that forks and gets signals can end with SIGSEGV, and init with it |
| [T-232](core.md) | P2 | M | M2 | feature | partial | No image of podos has a browser, or Docker for a box of its own |
| [T-233](core.md) | P2 | S | M2 | feature | done | UML: the program at the other end of the network socket can be updated under a running guest |
| [T-234](core.md) | P1 | S | M1 | defect | done | UML: the guest panics when the network peer takes no packets for half a second |
| [T-235](core.md) | P1 | M | M1 | defect | done | UML: TCP through passt loses packets, and an upload can fall below 1 MiB/s |
| [T-236](core.md) | P3 | S | M1 | defect | done | um_free_irq() frees an entry that the handler of SIGIO can still have |
| [T-237](core.md) | P1 | S | M1 | defect | done | UML: a guest with one CPU stands still while the network peer takes no packets |
| [T-238](core.md) | P3 | S | M1 | chore | open | The checks of the hostfs shares never ran on gVisor |
| [T-239](core.md) | P2 | S | M1 | measurement | open | A machine state never moved between two hosted notebooks |
| [T-241](core.md) | P1 | S | M1 | defect | done | uml, uml-smp: an event of the host gets lost when the handler of SIGIO runs inside itself |
| [T-242](core.md) | P3 | S | M1 | measurement | open | uml-smp: a write to a hostfs share was still open after 5 s, on a kernel that waits in each poll |
| [T-250](core.md) | P3 | S | M2 | research | open | uml-inproc: two old findings under memory pressure that nobody has shown again |
| [T-251](core.md) | P3 | M | M2 | feature | open | uml-inproc: the disk threads hold the guest back before the host does |
| [T-252](core.md) | P3 | S | M2 | defect | open | uml-inproc: a guest CPU whose process the host has ended waits for a new one with interrupts off |
| [T-260](core.md) | P2 | S | M2 | defect | open | A program under a small memory limit is ended for huge pages that it does not use |
| [T-261](core.md) | P3 | S | M2 | defect | open | uml-inproc: who fills pipes is not found after a walk that was cut off |
| [T-262](core.md) | P3 | S | M2 | defect | open | A guest that is full of pipes ends its largest programs, not the one that fills them |
| [T-270](core.md) | P1 | S | M1 | defect | partial | UML: a file on a share loses data when its other hard link is looked up |
| [T-271](core.md) | P2 | S | M1 | defect | partial | UML: a limit for the size of a file on the host ends the guest |
| [T-272](core.md) | P1 | S | M1 | defect | done | uml-inproc: a write() from memory that ends at a page with no access never returns |
| [T-273](core.md) | P3 | S | M2 | defect | open | UML: a program that opens a name on a share gets the file that had this name before |
| [T-274](core.md) | P1 | S | M1 | defect | partial | UML: a program writes into another file of the host after a rename there |
| [T-280](core.md) | P2 | S | M3 | measurement | open | kvm_pvm: no run on a CPU with INVLPGB, on bare metal or on an 8370C |
| [T-290](core.md) | P3 | S | M2 | feature | partial | docker load takes no OCI archive of podos |
| [T-300](core.md) | P2 | S | M2 | defect | done | The check of a full disk raced with the repair of the system and with journald |
| [T-310](core.md) | P2 | M | M1 | measurement | open | hostdev=: a program that sleeps until the GPU is ready copies slowly |
| [T-330](core.md) | P1 | M | M1 | defect | done | UML: TCP connections of the guest hang for minutes after passt stood still under full load |
| [T-331](core.md) | P2 | S | M1 | defect | done | passt resets a connection when a program of the guest reads nothing for four minutes |
| [T-332](core.md) | P2 | S | M1 | defect | done | passt resets a new connection to the guest when the guest still has an old one with the same port |
| [T-333](core.md) | P2 | M | M1 | defect | open | uml-inproc: /proc/PID/smaps does not count private memory |
| [T-334](core.md) | P2 | M | M1 | defect | open | uml-inproc: the watcher does not see each wait for a claim of a stopped process |
| [T-335](core.md) | P2 | M | M1 | defect | open | passt: what a reader found beside the repair 0016 |
| [T-336](core.md) | P2 | M | M1 | defect | open | UML: small findings of the readers of 2026-12-26 |
| [T-337](core.md) | P2 | M | M1 | defect | open | uml-inproc: with a fork bomb at a real memory limit the host can still end one process |
| [T-338](core.md) | P3 | M | M2 | measurement | open | uml-inproc: a fork in the guest costs 1.6 to 1.8 times one of the host |
| [T-339](core.md) | P2 | M | M1 | defect | open | passt: one connection of 268 timed out after passt had stood still for 19 s |
| [T-340](core.md) | P2 | M | M1 | chore | open | The load test of a VM is only on a branch |
| [T-341](core.md) | P0 | M | M1 | defect | open | uml-inproc: at vm.max_map_count a refused munmap() is dropped, and a mapped file shows old private memory (GitHub #84) |
| [T-342](core.md) | P3 | S | M1 | defect | open | passt: what a reader found in the patches 0017 and 0018 |
