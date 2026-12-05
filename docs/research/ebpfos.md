# ebpfos: a study for podos and the sibling projects of PodUtils

Status: a research report. Date: 2026-12-05. The entries T-033 to T-037 of
`TODO/core.md` hold the work that it proposes.

## 0. Summary of the verdict

* ebpfos does not apply to podos or to a sibling project today. It is a
  research kernel fork (Linux 7.1.8, x86-64 only, GPL-2.0-only, release
  v0.1.0 "pre-release") with a modified BPF verifier and ISA, a Python
  runtime and an unpinned build toolchain. Its scopes are not a security
  boundary (its own `docs/concepts.md`).
* The study found eBPF gaps in the podos kernels that matter now, with no
  relation to ebpfos itself:
  1. `tcg-*`, `uml`, `uml-smp` and `uml-smp-bbr3` have no `bpf(2)`. Rootful
     runc (and so Docker) cannot start a container on these kernels
     (measured on `uml` and `tcg-arm64`). PodUtils/podvm#716 asks for
     Docker inside the machine on hosts with no KVM.
  2. `native-x86_64` and `pvm-host` (the host kernels) have no BPF JIT:
     each BPF program of systemd, runc and Docker runs in the interpreter,
     and `BPF_JIT_ALWAYS_ON` is off on every target.
  3. No target has BTF. This blocks CO-RE tools, BPF LSM and sched_ext.
     A change needs an owner ruling (`docs/design.md`: "No debug info").
* Section 5 gives five proposed entries.

## 1. What ebpfos is and how it works

Commit read: `eunomia-bpf/ebpfos` `main` at
`cd377b60583372b9674596cc54dcd1b3dd70f5ff` (2026-12-04 06:43 UTC, "paper:
bump submodule to 76d9314"). Kernel submodule: `eunomia-bpf/ebpfos-linux`
at `c6426300d83284b1a41d6fc039ca20944912e017` (2026-11-20, branch
`ebpfos/v7.1.8`, a fork of `gregkh/linux`). The branch head `a8b5e8dc` is
3 commits after the pin. Release read: `v0.1.0` (2026-12-01, pre-release).

### 1.1 The idea

ebpfos compiles every C function of a configured Linux 7.1.8 kernel into an
eBPF program, runs the in-kernel verifier and the x86-64 JIT on each
program at build time, and links the JIT output into the boot image in
place of the native body (`README.md`, "How it works";
`tools/release/RELEASE-NOTES.md`). After boot, a new version of any
function or component can be loaded beside the running one and selected
for one scope: the machine (`global`), a process tree (`pid`), a cgroup
(`cgroup`) or an object (`object`). A rollback detaches the publication
(`docs/concepts.md`, `docs/scopes-and-rollback.md`).

### 1.2 Kernel space and user space

| Part | Where it runs | Source |
| --- | --- | --- |
| The compiled kernel (`aot.bzImage`): 31,692 C functions, 31,691 as JIT output of eBPF, 20,980 verified, 10,711 "trusted" (no proof check) | kernel | `tools/release/RELEASE-NOTES.md` |
| KOperations: single machine instructions with no eBPF form, emitted by the JIT | kernel | `docs/design.md`, `kernel/ebpfos/koperation.c` of the fork |
| Entry links, scope rules (`kernel_rule.c`), page-table views (`EBPFOS_PTVIEW`) | kernel | fork `kernel/ebpfos/` |
| The component compiler: LLVM C++ passes, Python stages, clang-18 and opt-18 | build host | `tools/`, `tools/aot/README.md` |
| The runtime: `ebpfos` CLI (Python 3.12, `pyelftools`, `numpy`) and a C loader on libbpf | user space of the guest and the build host | `pyproject.toml`, `runtime/README.md`, `runtime/link/component_version.c` |
| Lean proofs of four guarantees (164 files) | none (offline) | `formal/` |

The runtime attaches with a new attach type and program type that upstream
Linux does not have: `bpf_link_create(0, btffd, BPF_TRACE_ENTRY, ...)`
(`runtime/link/component_version.c:609`) and `BPF_PROG_TYPE_NATIVE`
(`runtime/tests/trusted_load_check.c:264`). Neither name is in
`include/uapi/linux/bpf.h` of Linux 7.3.7 (measured: `grep -c` gives 0).
The runtime therefore works only on the ebpfos kernel.

### 1.3 The kernel fork

`compare/v7.1.8...c6426300` of the fork (GitHub REST): 1,113 commits ahead
of v7.1.8, 0 behind. The first 250 files listed have 22,737 changed lines.
The largest changes:

| File | Added | Removed |
| --- | ---: | ---: |
| `kernel/bpf/verifier.c` | 6,969 | 467 |
| `kernel/ebpfos/koperation.c` (new) | 2,050 | 0 |
| `kernel/bpf/btf.c` | 1,282 | 124 |
| `arch/x86/net/bpf_jit_comp.c` | 1,066 | 110 |

The BPF ISA and limits change too: a sixth argument register (`R12` to
`R9`), an 8 KiB frame budget (`docs/evaluation/paper-numbers.md:435`).
`docs/design.md` ("Current state") says that the verifier is wider than
stock in places: `check_component_field_authority` returns 0, and
component BTF field writes return before `btf_struct_access`. The pending
safety checks (typed pointer stores, write authority, function contracts)
are not in the pipeline. "Verified" today means only that the modified
verifier accepted the function. ebpfos issue #2 (answered by the
maintainer) confirms this: a mixed-trust scope gives no guarantee beyond
its footprint contract.

### 1.4 Kernel configuration that ebpfos needs

From `configs/ebpfos.config`, `configs/aot-*.config` and the released
`kernel.config`: `CONFIG_EBPFOS`, `EBPFOS_KOPERATION`, `EBPFOS_ENTRY_LINK`,
`EBPFOS_PTVIEW`, `EBPFOS_AUTOBIND`, `LTO_CLANG_FULL=y`, `DEBUG_INFO_DWARF4`,
`DEBUG_INFO_BTF=y`, `BPF_JIT_ALWAYS_ON=y`, `KALLSYMS_ALL`, `KPROBES`,
`FTRACE`, `KPROBE_EVENTS`, `DYNAMIC_FTRACE_WITH_DIRECT_CALLS`,
`MODULES=y`, `UNWINDER_ORC`, `STACKTRACE`, `X86_5LEVEL=n`. It does not use
sched_ext, struct_ops, fentry or freplace: `docs/design.md` ("Not part of
the design") removes those routes.

### 1.5 Toolchain, build and release

* Build: a Docker image from `mcr.microsoft.com/devcontainers/base:ubuntu-24.04`
  with unpinned `apt-get` packages (LLVM 18, clang, QEMU, OpenJDK 21) and
  two `curl` downloads (agentsight, pueue) with no checksum
  (`.devcontainer/Dockerfile`). The release kernel says "Ubuntu clang
  version 18.1.3".
* The build runs the verifier and JIT in a KVM guest at build time. One
  configuration takes about 1 hour to build, 2 hours of census, and
  several hours of live runs (`docs/evaluation/paper-numbers.md:394`).
* `ebpfos vm` hard-codes `-enable-kvm -cpu host`
  (`tools/kvm_guest/__init__.py:360`).
* Release `v0.1.0` assets, with the SHA-256 digests that GitHub gives:
  `ebpfos-image-x86_64.tar.gz` (14.3 MB,
  `6ed0860d98b4bdbadabbbfd6b5e811262f40ccf96a1ae7773db9fec75a48e55a`),
  `ebpfos-x86_64.tar.gz` (1.59 GB, the bundle), `ebpfos-source.tar.gz`
  (280 MB).

### 1.6 License, maturity and activity

* License: GPL-2.0-only; some files MIT (`LICENSES/MIT`). The fork of
  Linux keeps the Linux terms.
* Repository: created 2026-12-01 (public), 242 stars, 10 forks, 5 open
  issues (all from 2026-12-04), 29,204 commits. One author has 28,617 of
  them; the next has 498. The commit and review texts show an agent-driven
  workflow ("AI patrol review" on issues #1 and #2).
* The README calls ebpfos "a research prototype for x86-64 on a pinned
  Linux 7.1.8". The CLI output shapes are not stable (maintainer answer on
  issue #1). Issue #4 proposes an MCP server over the CLI.
* Claimed costs: 1.014x (Redis GET) to 1.142x (nginx) of native for the
  whole kernel as linked eBPF (`README.md`).

## 2. Verdict for podos and each sibling

| Project | Verdict | Reasons |
| --- | --- | --- |
| podos (kernel targets) | does not apply | A new kernel tree (7.1.8 fork) beside 7.3.7 and `pvm-730`; x86-64 only, and podos ships arm64, five TCG architectures, UML and wasm; a modified verifier with checks removed; full LTO, DWARF, modules, kprobes and ftrace, against the podos guest rules (no modules, no debug info, no ftrace under TCG); a toolchain (Ubuntu LLVM 18, apt, curl with no checksum) that podos cannot pin as it pins LLVM 22.1.8; a build that needs KVM at build time and hours of compute; no consumer asks for it. |
| podos (images) | does not apply | The runtime needs clang-18 and opt-18 to build a component and the ebpfos kernel to publish one. It has no use on the podos kernels. |
| podvm | does not apply | The scopes are not an isolation boundary. Inside a VM rung, where the hypervisor is the boundary, ebpfos could run as an opt-in research guest kernel: it boots under the podos static QEMU (measured, section 4), but at 1.39 times the boot time of its own native build under TCG, and its fast paths target servers (DNS, HTTP, Redis), not agent builds. |
| podinit | does not apply | podinit installs host kernels. A research kernel with trusted (unverified) components and a wider verifier must not replace a host kernel. |
| podnode | does not apply | The "stream of upstream fixes" use case (live kernel fixes, median 87 ms) is attractive for a fleet, but it needs the ebpfos kernel on each node. Upstream livepatch is the conventional route; no node asks for it. |
| podnet | does not apply | Per-scope kernel fast paths (DNS 11.6x to 14x) need the ebpfos kernel and root. podnet runs rootless and has deny lists in user space. |
| podcrates (`pod-enter`, `pod-hold`, `pod-proxy`) | does not apply | `pod-hold` and `pod-enter` use seccomp, which uses classic BPF and needs no `bpf(2)`. Unprivileged eBPF is off (`BPF_UNPRIV_DEFAULT_OFF=y` on every podos target that has `bpf(2)`), so rootless crates cannot load eBPF programs. |
| podssh, podrunner | does not apply | No kernel or eBPF interface. |
| static-pkgs | does not apply | ebpfos has no static program to package; the runtime is Python. |

The study is useful for podos through what it exposed: the eBPF state of
the podos kernels (section 3, kept items 1 to 3).

### What would have to change for ebpfos to apply

1. A consumer asks: a podvm or agent request for per-scope kernel code
   (for example an agent that tunes its own guest kernel, ebpfos use case
   uc2), and an owner ruling that podos adds a research kernel target.
2. ebpfos moves to the podos kernel series (7.3.y), or the owner accepts a
   second tree for one opt-in target, as for `pvm-730` and the unkernel.
3. ebpfos builds with a toolchain that podos can pin by SHA-256 (a pinned
   LLVM 18 tarball, no `apt-get` without a snapshot, no `curl` without a
   checksum), gives the same bytes on two hosts, and has no need of KVM at
   build time (or podos runs that step on a fleet test machine).
4. The verifier checks that `docs/design.md` lists as pending return, and
   `check_component_field_authority` checks again. Until then, only a guest
   whose boundary is the hypervisor may run it, never a host.
5. A stable, versioned CLI or API, and a runtime that podos can ship as one
   static program (C or Rust on a static libbpf), if podos ships it outside
   an image.
6. arm64 support, if it must serve each podos rung that has a native
   kernel.
7. License: podos keeps ebpfos as a pinned outside source. No ebpfos file
   may be copied into the podos repository, which is 0BSD (AGENTS.md,
   section 6).

## 3. Use cases considered

### Kept

1. **`bpf(2)` and cgroup BPF on the TCG and UML guests.** runc writes the
   device rules of a cgroup v2 container as a BPF program
   (`BPF_PROG_TYPE_CGROUP_DEVICE`). Without `CONFIG_BPF_SYSCALL` and
   `CONFIG_CGROUP_BPF`, `runc run` stops with "bpf_prog_query
   (BPF_CGROUP_DEVICE) failed: function not implemented" (measured on `uml`
   and `tcg-arm64`, section 4). The unkernel target already adds
   `CONFIG_BPF_CGDEV_ONLY` for this reason
   (`kernels/unkernel/fragments/podos.config`). PodUtils/podvm#716 asks:
   "Docker runs inside" on hosts with no KVM. On an amd64 host with no KVM,
   podvm uses `pvm-guest` (which has `bpf(2)`); on an arm64 host with no
   KVM it uses `tcg-arm64` (which has not); the `uml` rung has not.
2. **The BPF JIT on the host kernels.** `native-x86_64` and `pvm-host`
   have `# CONFIG_BPF_JIT is not set` (from `x86_64_defconfig`; no
   fragment sets it). `native-arm64` and `pvm-guest` have it. No target has
   `CONFIG_BPF_JIT_ALWAYS_ON`. The hosts run Docker, Incus and systemd,
   which load cgroup BPF programs; these run in the interpreter. Upstream
   added `BPF_JIT_ALWAYS_ON` to remove the interpreter as a Spectre v2
   gadget. `BPF_LSM` and `SCHED_CLASS_EXT` also depend on `BPF_JIT`.
3. **BTF on the host kernels (owner ruling).** No podos target has
   `DEBUG_INFO_BTF` (each has `DEBUG_INFO_NONE` or `DEBUG_INFO=n`). BTF is
   the base of CO-RE tools (bpftrace, libbpf-tools, agentsight of the same
   organisation), of BPF LSM (`systemd` `RestrictFileSystems=`), of
   struct_ops and of sched_ext. BTF needs DWARF at build time and a pinned
   `pahole`, and it adds a `.BTF` section to the image; the DWARF does not
   go into `bzImage`. `docs/design.md` says "No audit rules, no debug info",
   so the owner must rule first.
4. **A record of ebpfos with start conditions.** podos records waiting
   work with a start condition (T-020, T-026, T-032). One entry keeps the
   conditions of section 2 so that a later session does not repeat this
   study.

### Rejected

| Idea | Why rejected |
| --- | --- |
| ebpfos as a podos kernel target | Section 2. |
| sched_ext policies (for example `scx_lavd`) for agent-box latency on hosts | Needs `BPF_JIT` and BTF first (kept items 2 and 3); no sibling asks; no measured latency problem. Revisit after item 3. |
| BPF LSM policies for agent-box isolation | Inside a VM rung the agent has root in its own guest, so a guest LSM is no boundary. On the host it needs root, `BPF_JIT` and BTF; podvm parks BPF-LSM because it needs root (PodUtils/podvm#575). Landlock already serves the rootless rungs. |
| eBPF deny lists for podnet (cgroup `connect4`/`sendmsg4` hooks) | Needs `CAP_BPF` and `CAP_NET_ADMIN`; podnet runs rootless. nftables already serves root hosts. |
| eBPF for `pod-hold` and `pod-enter` | seccomp uses classic BPF; it needs no `bpf(2)`. Unprivileged eBPF is off. podvm plans to block `bpf` in the namespace rung (PodUtils/podvm#714), which agrees. |
| Fleet telemetry for podnode with eBPF tools | Needs BTF (kept item 3) and root on each node; PSI and cgroup files give the current needs. Revisit after item 3. |
| eBPF observability of guests on each rung | `tcg-*` turn off `FTRACE` and `KPROBES` for speed; UML has no BPF JIT and no kprobes (`arch/um` selects neither `HAVE_EBPF_JIT` nor `HAVE_KPROBES`); LKL and the unkernel (wasm64) have no JIT and no use for tracing. Only `pvm-guest` and the native kernels are candidates, and they need BTF. |
| Per-cgroup congestion control with BPF `sock_ops` (as ebpfos `bbr-local-port`) | The TCP congestion control is already a per-network-namespace sysctl, which the podos userland sets. |
| ebpfos ideas for the unkernel (kernel code as portable bytecode) | The ebpfos JIT emits x86-64 and its KOperations are x86 instructions; nothing maps to wasm64. |
| Live kernel fixes for the fleet (ebpfos fix stream) | Needs the ebpfos kernel on hosts; livepatch is the upstream route and no node asks for it. |

## 4. Measurements

Host: Linux 6.18.44 x86_64 in Firecracker, root, 4 CPUs, 15 GiB, no
`/dev/kvm`. Release under test: `podos-20261204-36fdae2` in
`.work/release/` (the same kernel configs as `podos-20261204-30d303b`).

| # | What | Command (short form) | Result |
| --- | --- | --- | --- |
| M1 | BPF on this host | `python3 -I probe/bpfload.py` (BPF_PROG_LOAD of `r0=0; exit` for 7 program types) | socket_filter, kprobe, tracepoint, xdp, cgroup_skb load (fd 3). lsm: EPERM, struct_ops: ENOTSUPP (the probe gives no `attach_btf_id`; expected). Host config: `BPF_LSM=y`, no `SCHED_CLASS_EXT`, BTF present. |
| M2 | BPF options in the released configs | `grep -E '^CONFIG_(BPF_SYSCALL|BPF_JIT|...)=' *-config` | Table below. |
| M3 | `uml-linux` (sha256 `181b92c5...`) with `agent-box-amd64.ext4`, `init=/probe.sh` | `./uml-linux mem=1G ubd0=ab.ext4 root=/dev/ubda rw init=/probe.sh con0=fd:0,fd:1 con=null` | `bpf(2)`: ENOSYS for each type. `runc run`: "error setting cgroup config for procHooks process: bpf_prog_query(BPF_CGROUP_DEVICE) failed: function not implemented". |
| M4 | `native-x86_64-bzImage` with the same disk under the podos static QEMU (TCG) | `qemu-system-x86_64 -M pc -cpu max -m 2G -smp 2 -kernel native-x86_64-bzImage -drive file=ab.ext4,if=virtio,format=raw -append "root=/dev/vda rw console=ttyS0 init=/probe2.sh panic=-1"` | `bpf(2)` loads; no `/proc/sys/net/core/bpf_jit_enable` (no JIT); no `/sys/kernel/btf`; `runc run` prints `RUNC-OK`, exit 0. |
| M5 | `tcg-arm64-Image` with `agent-box-arm64.ext4` under the podos static `qemu-system-aarch64` (TCG) | `qemu-system-aarch64 -M virt -cpu max -m 2G -smp 2 -kernel tcg-arm64-Image -drive file=ab-arm64.ext4,if=virtio,format=raw -append "root=/dev/vda rw console=ttyAMA0 init=/probe2.sh panic=-1"` | `bpf(2)`: ENOSYS; `runc run` fails as in M3. The runc log time is `1970-01-01T00:00:02Z` (no `RTC_HCTOSYS`, section 5, entry E). |
| M6 | ebpfos `aot.bzImage` (release v0.1.0, SHA-256 checked) under the podos static QEMU (TCG) | `qemu-system-x86_64 -M pc -cpu max -m 1024 -smp 2 -kernel aot.bzImage -initrd initramfs.cpio.gz -append "console=ttyS0 panic=-1"` | Boots: "eBPFOS: Linux version 7.1.8+", "JIT-compiled bpf_prog symbols in kallsyms: 139; bpffs mounted; cgroup2 mounted"; `uname -r` gives `7.1.8+`. |
| M7 | Time to the shell prompt, `aot.bzImage` against `native.bzImage` of the same release, interleaved, input `/dev/null` | the M6 command; a loop waits for "shell below" | aot: 6.52, 6.75, 6.41, 6.20 s (mean 6.47 s). native: 4.86, 4.56, 4.66, 4.55 s (mean 4.66 s). Ratio 1.39. One host, TCG, n=4. An earlier series with input from `/dev/zero` was noisy (8.7 to 114 s) and is not used. |
| M8 | Sizes of the ebpfos images | `ls -l` | `aot.bzImage` 6,685,696 B; `native.bzImage` 5,006,336 B (+33.5%); `native.btf` 4,778,162 B. |
| M9 | `uml` with `CONFIG_BPF_SYSCALL=y` and `CONFIG_CGROUP_BPF=y` | see section 4.1 | see section 4.1 |

M2, the eBPF options of each released config (`y` or `n`):

| Target | BPF_SYSCALL | BPF_JIT | JIT_ALWAYS_ON | CGROUP_BPF | DEBUG_INFO_BTF | BPF_LSM | BPF_EVENTS / KPROBES |
| --- | --- | --- | --- | --- | --- | --- | --- |
| native-x86_64 | y | **n** | n | y | n | n | y / y |
| native-arm64 | y | y | n | y | n | n | n / n |
| pvm-host | y | **n** | n | y | n | n | y / y |
| pvm-guest | y | y | n | y | n | n | y / y |
| tcg-arm64, tcg-riscv64, tcg-loongarch64, tcg-ppc64le, tcg-s390x | **n** | n | n | **n** | n | n | n / n |
| uml, uml-smp, uml-smp-bbr3 | **n** | n (none on `um`) | n | **n** | n | n | n / n |
| unkernel (UP and SMP) | n (`BPF_CGDEV_ONLY=y`) | n | n | n | n | n | n / n |
| lkl | n | n | n | n | n | n | n / n |

Each target that has `bpf(2)` has `BPF_UNPRIV_DEFAULT_OFF=y`. The `CONFIG_LSM`
string of most targets names `bpf`, but `BPF_LSM` is off, so the name has
no effect.

### 4.1 M9: a UML build with `bpf(2)`

A scratch work directory (`PODOS_WORK=$SCRATCH/kw`, with links to the
pinned LLVM and Zig of `.work/linux/tools`; nothing in `.work/linux` was
changed):

```sh
PODOS_WORK=$W PODOS_DL=$W/dl JOBS=4 kernels/linux/build.sh uml source
PODOS_WORK=$W PODOS_DL=$W/dl JOBS=4 kernels/linux/build.sh uml config
printf 'CONFIG_BPF_SYSCALL=y\nCONFIG_CGROUP_BPF=y\n' > bpf.config
scripts/kconfig/merge_config.sh -m -O $W/build/uml $W/build/uml/.config bpf.config
make ... olddefconfig; make ... -j4 linux   # the make_k arguments of build.sh
```

| Build | Size of `linux` | SHA-256 | Build time (4 jobs) |
| --- | ---: | --- | --- |
| baseline (released config, rebuilt here) | 12,247,792 B | `181b92c5...6323a`, equal to the released `uml-linux` | about 2.5 min |
| with `BPF_SYSCALL` and `CGROUP_BPF` | 13,391,456 B (+1,143,664 B, +9.3%) | `26d6f978...4bdb2` | 2 min 29 s |

The baseline gives the same bytes as the release, so the size delta comes
from the two options only. Kconfig also turns on `BPF_UNPRIV_DEFAULT_OFF`,
`TASKS_TRACE_RCU`, `NET_XGRESS`, `NETFILTER_BPF_LINK`, `NET_SOCK_MSG`,
`BINARY_PRINTF`. The binary stays static (no `PT_INTERP`, no `DT_NEEDED`;
`llvm-readelf -l` and `-d`).

The new binary with the M3 disk and probe: `bpf(2)` loads `socket_filter`,
`xdp` and `cgroup_skb` programs (the interpreter: UML has no JIT), and
`runc run` prints `RUNC-OK` with exit 0. The two options are enough for
runc on the `uml` rung.

### 4.2 Not measured

* The ebpfos `hello` example (publish a `getpgid` component for one cgroup,
  then roll back). `ebpfos vm` needs `/dev/kvm`, which this host has not.
  No fleet test machine was used: a request opens an issue in
  `PodUtils/podos`, which this brief forbids, and the verdict does not
  depend on the result (the project records it). Command for a KVM host:
  `ebpfos --bundle "$BUNDLE" fetch; cd examples/hello; ebpfos --bundle "$BUNDLE" component build syscall.c:__x64_sys_getpgid --catalog catalog.json --out syscall.component; ebpfos --bundle "$BUNDLE" vm --image aot --command 'python3 run.py'`.
* The ebpfos build from source (hours, KVM at build time).
* Docker (as opposed to plain runc) on the `uml` and `tcg-arm64` rungs with
  systemd. Docker calls runc, so the M3 and M5 fault applies; a full
  `docker run` was not run.
* The size and boot-time cost of `bpf(2)` on the `tcg-*` targets, of
  `BPF_JIT` on `native-x86_64`, and of BTF on any target.
* The effect of the missing `RTC_HCTOSYS` on a full systemd boot of
  `tcg-arm64`.

## 5. Proposed entries

### A. The guest kernels of TCG and UML: `bpf(2)` and cgroup BPF for runc and Docker

* **Problem:** `tcg-arm64`, `tcg-riscv64`, `tcg-loongarch64`,
  `tcg-ppc64le`, `tcg-s390x`, `uml`, `uml-smp` and `uml-smp-bbr3` have no
  `CONFIG_BPF_SYSCALL` and no `CONFIG_CGROUP_BPF`. Rootful runc cannot set
  the device rules of a cgroup v2 container, so `runc run` and `docker run`
  fail in the `agent-box` image on these rungs. PodUtils/podvm#716
  (acceptance: "Docker runs inside" on hosts with no KVM) needs it.
* **Premise:** Read: `kernels/linux/fragments/guest.config`, `uml.config`,
  `tcg.config`; the released `*-config` files; the unkernel fragment
  (`CONFIG_BPF_CGDEV_ONLY`, for runc and crun). Measured: M3 and M5 (runc
  fails with ENOSYS from `bpf_prog_query(BPF_CGROUP_DEVICE)`), M4 (runc
  works on `native-x86_64`), M9 (UML with the two options: runc works;
  the static binary grows by 1,143,664 B, +9.3%). Not measured: a full
  `docker run` under systemd; the size and boot cost on `tcg-*`.
* **Approach:** Add `CONFIG_BPF_SYSCALL=y` and `CONFIG_CGROUP_BPF=y` to
  `guest.config` (it serves `tcg-*`, `pvm-guest` and `native-*`; the last
  two have both already) and to `uml.config`. Add `CONFIG_BPF_JIT=y` to
  each `tcg-ARCH.config` (each of the five architectures selects
  `HAVE_EBPF_JIT`); UML has no JIT and uses the interpreter.
  `BPF_UNPRIV_DEFAULT_OFF=y` follows by default. Add a check to the boot
  check (`kernels/linux/boot/init.c`): `bpf(BPF_PROG_QUERY)` on the root
  cgroup with `BPF_CGROUP_DEVICE` must not give ENOSYS. Tell podvm in a
  COORD issue (to podvm) on GitHub #2.
* **Prove:**
  `kernels/linux/build.sh uml all && kernels/linux/build.sh tcg-arm64 all`;
  then boot each with the `agent-box` disk and a probe init that runs
  `runc spec` and `runc --root /run/runc run probe1` (the commands of M3
  and M5): the output must hold `RUNC-OK`. Then
  `images/boot/check.sh agent-box-arm64.ext4 arm64 tcg tcg-arm64-Image DIR`
  and the same for `uml` must still print the verify line.

### B. The host kernels: the BPF JIT, always on

* **Problem:** `native-x86_64` and `pvm-host` have no BPF JIT. Every BPF
  program of systemd, runc, Docker and Incus on a podos host runs in the
  interpreter, which is slower and is a known Spectre v2 gadget. No target
  sets `CONFIG_BPF_JIT_ALWAYS_ON`. `BPF_LSM` and `SCHED_CLASS_EXT` cannot
  be enabled without the JIT.
* **Premise:** Read: `kernels/linux/fragments/host.config` (sets
  `BPF_SYSCALL` and `CGROUP_BPF`, not `BPF_JIT`), `x86_64_defconfig` of
  7.3.7 and `pvm-730` (no BPF lines), `kernel/bpf/Kconfig` (`BPF_JIT` has
  no default). Measured: M2; M4 (`/proc/sys/net/core/bpf_jit_enable` is
  absent on `native-x86_64`). Not measured: the speed or size difference.
* **Approach:** Add `CONFIG_BPF_JIT=y` and `CONFIG_BPF_JIT_ALWAYS_ON=y` to
  `host.config` (it serves `native-*` and `pvm-host`). Consider the same
  two options in `guest.config` for `pvm-guest` and `tcg-*` after entry A.
  The fragment check (exit code 3) then holds them. Extend the boot check:
  `/proc/sys/net/core/bpf_jit_enable` must read `1`.
* **Prove:** `kernels/linux/build.sh native-x86_64 all`,
  `kernels/linux/build.sh pvm-host all`; `grep -E '^CONFIG_BPF_JIT(_ALWAYS_ON)?=y' .work/linux/out/native-x86_64/config`
  gives two lines; the boot check prints `PODOS-BOOT-OK`; on a booted host,
  `cat /proc/sys/net/core/bpf_jit_enable` gives `1`, and `bpftool prog`
  (or `/proc/kallsyms`, `bpf_prog_` symbols) shows JIT programs for the
  cgroups of systemd.

### C. BTF on the host kernels (an owner ruling first)

* **Problem:** No podos kernel has BTF (`/sys/kernel/btf/vmlinux`). CO-RE
  tools, BPF LSM, struct_ops and sched_ext cannot run on a podos host.
  `docs/design.md` says "No audit rules, no debug info", and BTF needs
  DWARF at build time.
* **Premise:** Read: `docs/design.md`, section 3, "Configuration"; the
  released configs (M2: `DEBUG_INFO_NONE=y` or `DEBUG_INFO=n` on each
  target); `kernel/Kconfig.preempt` (`SCHED_CLASS_EXT` depends on
  `BPF_SYSCALL && BPF_JIT && DEBUG_INFO_BTF`). Measured: M4 (no
  `/sys/kernel/btf`). Not measured: the build time, the size of the `.BTF`
  section and of the `.deb`, and whether two builds give the same bytes
  with the pinned `pahole`.
* **Approach:** Ask the owner (`TODO/PROGRESS.md`, "Questions for the
  owner") whether the host kernels (`native-*`, `pvm-host`) may carry BTF.
  If yes: pin `pahole` (the `dwarves` package of the pinned Debian
  snapshot, by SHA-256, as the sysroot packages), set
  `CONFIG_DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT=y` and
  `CONFIG_DEBUG_INFO_BTF=y` in `host.config`, keep the DWARF out of the
  `.deb` (`INSTALL_MOD_STRIP=1` already strips modules), and confirm that
  Kbuild passes the reproducible `pahole` options. Guests stay without BTF.
* **Prove:** two builds on two hosts:
  `kernels/linux/build.sh native-x86_64 all` and compare `SHA256SUMS`;
  `ls -l` of `bzImage` and the `.deb` before and after; on the booted
  kernel, `ls -l /sys/kernel/btf/vmlinux`, and
  `bpftool btf dump file /sys/kernel/btf/vmlinux format c | head` works.

### D. ebpfos: study again when a start condition holds

* **Problem:** ebpfos (per-scope, live-replaceable kernel code) has no use
  in podos today. A later session must not repeat the study without new
  facts.
* **Premise:** This report. Read: ebpfos `cd377b6`, kernel fork
  `c6426300`, release `v0.1.0`. Measured: M6, M7, M8. Not measured: the
  `hello` example under KVM, a build from source.
* **Approach:** Wait for one start condition: (a) a sibling asks for
  per-scope kernel code inside a VM guest; (b) ebpfos moves to Linux 7.3.y
  or later, or supports arm64; (c) ebpfos restores the pending verifier
  checks and makes its build reproducible with a pinned toolchain. Then
  study again from section 2, "What would have to change".
* **Prove:** For (b):
  `curl -qfsS "https://forge.web.pkgforge.dev/github/repos/eunomia-bpf/ebpfos-linux/branches?n=$RANDOM"`
  lists a `ebpfos/v7.3.*` branch, or `git show HEAD:.gitmodules` of ebpfos
  names one. For (c): `docs/design.md` of ebpfos has no "Current state"
  note on removed checks, and `check_component_field_authority` in
  `kernel/bpf/verifier.c` of the fork no longer returns 0.

### E. The `tcg-*` guests: set the system clock from the RTC (outside the ebpfos scope)

* **Problem:** The `tcg-*` targets start from `allnoconfig`. `tcg-arm64`,
  `tcg-riscv64` and `tcg-loongarch64` have an RTC driver (`RTC_DRV_PL031`,
  `RTC_DRV_GOLDFISH`, `RTC_DRV_LOONGSON`) but no `CONFIG_RTC_HCTOSYS`, so
  the kernel does not read it at boot. The guest clock starts at 1970. TLS
  checks, `make` and `git` timestamps go wrong until something sets the
  clock. (`native-arm64` has `RTC_HCTOSYS=y` from `defconfig`; x86, ppc64
  pseries and s390x read a persistent clock in arch code, which was not
  checked here.)
* **Premise:** Measured: M5 (runc logs `time="1970-01-01T00:00:02Z"` on
  `tcg-arm64`). Read: `kernels/linux/fragments/tcg-*.config` (no
  `RTC_HCTOSYS`); `agent-box-arm64.packages.txt` holds no
  `systemd-timesyncd`, `chrony` or `ntpsec`. Not measured: whether systemd
  in the full boot moves the clock (systemd moves it only up to its own
  build epoch), whether podvm sets the guest clock in another way, and the
  clock of `tcg-ppc64le` and `tcg-s390x`.
* **Approach:** Add `CONFIG_RTC_HCTOSYS=y` (with `RTC_HCTOSYS_DEVICE="rtc0"`)
  to `tcg-arm64.config`, `tcg-riscv64.config` and `tcg-loongarch64.config`
  (not to `tcg.config`: `tcg-s390x` has no RTC class, and the fragment
  check would stop its build). Check `tcg-ppc64le` and `tcg-s390x` with
  the same probe. Add a boot check: the year of `time()` is not 1970.
* **Prove:** `kernels/linux/build.sh tcg-arm64 all`; boot with the M5
  command and a probe that prints `date -u +%Y`: it gives the host year.

## 6. Risks of ebpfos

* **Security:** the fork changes `kernel/bpf/verifier.c` by about 7,400
  lines and removes checks for components; 10,711 functions of the image
  are "trusted" with no proof check; scopes are not a security boundary
  (its `docs/concepts.md`). A process with the right to publish can change
  kernel code for its scope. Use is acceptable only where the hypervisor is
  the boundary.
* **License:** GPL-2.0-only (and MIT files). A kernel image from it is a
  separate GPL work, as Linux is. No file may be vendored into the 0BSD
  podos repository.
* **Static linking:** the kernel image is not a program; the runtime is
  Python 3.12 plus a C loader on libbpf with no static build. Shipping it
  as a podos helper would need a static rewrite or a static build of the C
  loader and libbpf.
* **Pinning:** the source has commit pins (gitlinks) and the release
  assets have SHA-256 digests. The toolchain is not pinned (`apt-get` from
  Ubuntu 24.04 with no snapshot, `curl` with no checksum), and the build
  is not shown to be reproducible across hosts.
* **Maturity:** v0.1.0 pre-release, public for four days, one main author,
  agent-driven commits, unstable CLI output.
* **Kernel version:** Linux 7.1.8 only, x86-64 only; the podos series is
  7.3.7. A component builds only against the catalog and BTF of the kernel
  it runs on.
* **Build cost:** about one hour of build and two hours of census per
  configuration, with a KVM guest at build time.
