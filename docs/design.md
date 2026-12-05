# The design of podos

This page fixes the design of the PodUtils distribution (GitHub #1): the
kernel targets, the userland images, their formats, and the trust line
between the two images. `kernels/README.md` describes the kernel targets
that exist. The record (`TODO/`) holds the open work.

## 1. Principles

* One kernel tree family and one userland, built from pinned inputs only:
  each tree, patch, base image and tool is pinned by commit or SHA-256.
* Each artifact builds the same bytes on another host. CI checks this by a
  comparison with a session build (T-012 and T-010 record the known
  differences).
* Every helper binary is static (`scripts/check-static.sh`).
* podos builds artifacts only. podvm runs them, podinit installs them,
  podnode keeps them current.

## 2. The rungs and their artifacts

| Rung of podvm | Kernel artifact | Userland artifact |
| --- | --- | --- |
| `host`, `namespace`, `userland` | the host's kernel | OCI image |
| `machine` with KVM | `kvm-guest` (x86_64, arm64; T-003) | erofs root plus a data disk (ext4) |
| `machine` with PVM | `pvm-guest` (x86_64) on a `pvm-host` host | erofs root plus a data disk |
| `machine` with TCG, own architecture | `pvm-guest` (x86_64), `tcg-arm64` | erofs root plus a data disk |
| `machine` with TCG, foreign architecture | `tcg-riscv64`, `tcg-loongarch64`, `tcg-ppc64le`, `tcg-s390x` | erofs root of that architecture |
| `uml` | `uml` (`ARCH=um`, x86_64; T-004) | erofs root |
| `unkernel` | `unkernel.wasm` (Linux 7.3 on wasm64) | the arm64 erofs images of unkernel; later the podos arm64 erofs root |
| a root host that replaces its kernel | `pvm-host` package (T-010), later the native kernel of T-003 | the host image (podinit `adopt` and `replace`) |

## 3. Kernel trees

| Tree | Targets | Why |
| --- | --- | --- |
| kernel.org stable 7.3.y (tarball, SHA-256) | `tcg-*`, `kvm-guest`, `uml` | the newest stable series; SMP UML needs 6.19 or later |
| `kholia/linux` `pvm-730` (commit) | `pvm-guest`, `pvm-host` | the only PVM tree on a 7.x base; `virt-pvm/linux` `pvm-612` is 6.12 |
| `pithings/unkernel` (commit) and its Linux 7.3.4 series | `unkernel` | the only Linux on wasm with an MMU and `fork` |

A move of the PVM targets to a stable base waits for a PVM tree on that
base. The cost study in GitHub #1 puts a backport of `pvm-730` to 6.18 at
17 files, 22 hunks and 377 lines in conflict.

### Configuration

* A target is a base config (`defconfig`, `allnoconfig` or the tree's
  profile) plus fragments (`kernels/linux/fragments/`). The build fails
  when a fragment option is not in the final `.config`.
* Guests: no modules, an initramfs, the devices of podvm's machine tier
  (`guest.config`).
* Built-in tuning on every target that runs a userland: zswap with zstd
  and zsmalloc, BBR and fq, THP on `madvise`, MGLRU, PSI.
* No audit rules. The kernels carry BTF (`/sys/kernel/btf/vmlinux`) for
  BPF tools; the DWARF that makes it is not shipped (ruling Q3, T-035).
* Mitigations: compiled in on targets that run on real CPUs (`kvm-guest`,
  `pvm-*`); a host turns them off on its command line by its own trust
  decision. Under TCG the emulator is the boundary, and podvm may pass
  `mitigations=off`.
* Things a Kconfig option cannot set (per-namespace TCP sysctls,
  `zswap.max_pool_percent`) go into a unit of the userland, not into
  `CONFIG_CMDLINE`, so that one kernel serves each host.

### UML (T-004)

* SMP UML needs seccomp mode, which upstream calls fit only for trusted
  user space. podos builds two UML profiles from one tree: `uml-smp`
  (seccomp, trusted images only) and `uml` (ptrace, one CPU), which podvm
  runs inside an outer sandbox for untrusted images.
* The UML binary is a host program and must be static
  (`CONFIG_STATIC_LINK=y`, checked by `scripts/check-static.sh`).
* Network: a user-space TCP/IP stack over a Unix socket, as
  `flyinghorse0510/pocket_vm` does, so that no `/dev/net/tun` is needed.

### WebAssembly

The unkernel bundle is viable and is a podos target (T-007). It runs
unmodified arm64 user space on the kwemu JIT. v86 and CheerpX are 32-bit
x86 only, the NOMMU ports cannot `fork`, and container2wasm interprets
under WASI: none of them is a target. Unikernels (Unikraft, Nanos, OSv,
Gramine, Hermit) cannot `fork` and are not targets.

## 4. The userland

### Base

Debian 13 (trixie), from `snapshot.debian.org` at a pinned date, built by
`mmdebstrap` into one deterministic root tree. Debian stays the base until
an owner ruling changes it: a comparison with Arch found that Arch fixes
package freshness only.

### Layers

| Layer | Contents | In image |
| --- | --- | --- |
| `base` | Debian `minbase`, systemd, `ca-certificates`, `curl`, `git`, `iproute2`, `nftables`, `iptables`, `wireguard-tools`, `openssh-server`, `sudo`, `zstd`, `earlyoom`, the TCP defaults per network namespace, SSH host keys made at first boot, `podos-verify` (the cross-rung check) | both |
| `build` | `build-essential`, `pkg-config`, the Rust toolchain pinned by version, `docker.io` with `docker-cli` | both |
| `agent` | the user `agent` (uid 1000, groups `sudo` and `docker`) with password-less sudo inside the box, `/workspace`, a first-boot swapfile for a VM (RAM size, at most 4 GiB and half the free space) | `agent-box` |
| `host` | operator tools, `podssh`, `podnode`, `~/AGENTS.md`, the `pod` sudoers rules, the host tuning units | `host` |

The two leaf layers never share a file. The `agent-box` image holds no
operator key, no `~/AGENTS.md`, no `pod` sudoers file and no tailnet
state. A check in the build refuses an `agent-box` tree that has one of
these paths or a private key (`BEGIN ... PRIVATE KEY`).

The requirements of PodUtils/podvm#716 (throwaway machines) apply to the
`agent-box` image: swap and zswap of its own in a VM, earlyoom, a Rust
toolchain, apt lists, nftables, iptables, WireGuard tools, `docker-cli`
beside `docker.io`.

### Formats

One build makes one deterministic root tar per image and architecture
(sorted names, owner 0, fixed mtime `SOURCE_DATE_EPOCH`, no device nodes).
Each format comes from that tar:

| Format | Tool | Rungs |
| --- | --- | --- |
| OCI image (one layer per podos layer) | a tar writer with fixed metadata, then the OCI layout | container rungs |
| erofs (lz4hc) | `mkfs.erofs --tar=f` with fixed UUID and time | machine, uml, unkernel |
| ext4 | `mke2fs -d` with `E2FSPROGS_FAKE_TIME` and a fixed UUID | the data disk, and a root for rungs without erofs |

An image publishes the SHA-256 of each format. A rebuild must give the same
digests.

## 5. Publishing

* GitHub release assets with `SHA256SUMS`, `SHA256SUMS.sigstore.json`
  (keyless cosign by the workflow) and build provenance.
* OCI images and the kernel artifacts on `ghcr.io/podutils/podos` (T-006).
* One release carries each kernel target and each image format, and the
  cross-rung check: the same image boots on each rung, and
  `podinit verify --json` gives the same result on each.

## 6. Interfaces with the sibling projects

* podvm pins each artifact by URL and SHA-256 (GitHub #2). It passes the
  console and the power-off contract: the guest powers off when its work
  ends, and the kernel must make QEMU stop (the boot check of each target
  holds this).
* podinit installs the host image and the `pvm-host` package
  (`PodUtils/podinit#7`).
* COORD issues of podos carry each change of an interface.
