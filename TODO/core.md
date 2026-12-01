Kernel targets, built-in tuning, multi-format userland images, and release verification for `podos`.

# T-003: Native x86_64 and arm64 KVM kernel targets with built-in tuning defaults (GitHub #1)

**Source:** GitHub #1
**Category:** feature
**Milestone:** M1
**Priority:** P1
**Effort:** L
**Status:** open

## Problem

Host distributions ship differing kernels and modules; for example, Debian 13
ships `zstd` as a module so zswap falls back to `lzo` on first boot unless
the initramfs is patched. GitHub #1 requires one pinned kernel tree that
builds `x86_64` and `arm64` native/KVM microVM kernels with `zstd` and
`zsmalloc` built in for zswap, BBR and `sch_fq` built in, MGLRU enabled, THP
default `madvise`, and the measured `Azathothas/ToolKit#47` kernel/sysctl
defaults baked in rather than applied post-boot.

## Premise

Read GitHub #1 on 2026-12-01. Kernel configs have not been compiled or booted.

## Approach

Pin one kernel source by commit and SHA-256. Author reproducible config
fragments for `x86_64` and `arm64` native/KVM guests with `CONFIG_ZSWAP=y`,
`CONFIG_CRYPTO_ZSTD=y`, `CONFIG_ZSMALLOC=y`, `CONFIG_TCP_CONG_BBR=y`,
`CONFIG_NET_SCH_FQ=y`, MGLRU enabled, and THP `madvise`. Add reproducible
build scripts and a CI boot test verifying `/sys/module/zswap/parameters/compressor`
reports `zstd` on first boot with no initramfs modification.

## Prove

```sh
sh scripts/build-kernel.sh --arch x86_64 --target native --verify-zswap-zstd
sh scripts/build-kernel.sh --arch arm64 --target native --check-config
```

# T-004: PVM host and guest targets and User-Mode Linux ARCH=um target (GitHub #1)

**Source:** GitHub #1
**Category:** feature
**Milestone:** M1
**Priority:** P2
**Effort:** L
**Status:** open

## Problem

Hosts without hardware virtualization cannot use standard KVM, and rootless
hosts cannot replace the host kernel. GitHub #1 requires two additional build
targets from the distribution kernel pipeline:
1. PVM guest (`CONFIG_X86_PIE`, `CONFIG_PVM_GUEST`) and PVM host
   (`CONFIG_KVM_PVM=m`) based on `virt-pvm/linux` branch `pvm-612` so a root
   host that replaces its kernel gains `/dev/kvm` without hardware
   virtualization.
2. User-Mode Linux (`ARCH=um`) for the rootless rung, carrying SMP and
   network fixes (`flyinghorse0510/pocket_vm` style) and built statically.

## Premise

Read GitHub #1 on 2026-12-01. PVM is out of tree and has not been boot-tested
in this repository; UML seccomp/SMP integration is researched in T-002.

## Approach

Pin the PVM kernel base and UML patch series with explicit reproducers under
the vendoring ruling (`docs/decisions.md`, 2026-11-25). Build the PVM host
and guest artifacts and a static `ARCH=um` kernel binary, verify static
linkage (`no PT_INTERP`, `no DT_NEEDED` for the UML binary), and verify boot
on CI runners.

## Prove

```sh
sh scripts/build-kernel.sh --target pvm-guest --check-config
sh scripts/build-kernel.sh --target uml --check-static
```

# T-005: Shared-layer trusted host and untrusted agent-box userland in OCI, erofs, and ext4 formats (GitHub #1)

**Source:** GitHub #1
**Category:** feature
**Milestone:** M2
**Priority:** P1
**Effort:** L
**Status:** open

## Problem

GitHub #1 requires one userland built into two images from shared base
layers: a trusted host image (operator tools, `podssh`, `podnode`,
`~/AGENTS.md` support) and the untrusted `agent-box` image
(`PodUtils/podinit#6`). Both images must share base layers while never
sharing content that crosses the trust boundary. Each image must be emitted
from the same build in OCI format (for container rungs) and erofs/ext4 format
(for VM, UML, and user-space rungs).

## Premise

Read GitHub #1 and `PodUtils/podinit#6` and `#7` on 2026-12-01. No image
recipes exist on 2026-12-01.

## Approach

Define deterministic base layer recipes plus two leaf layers (`host` and
`agent-box`). Add an automated trust-boundary check verifying the `agent-box`
image contains no host operator keys, no `~/AGENTS.md`, and no host `pod`
sudoers files. Export OCI layouts, erofs images, and ext4 images from the
same staged rootfs tree with fixed timestamps (`SOURCE_DATE_EPOCH`) for
reproducible digests.

## Prove

```sh
sh scripts/build-userland.sh --image host --formats oci,erofs,ext4
sh scripts/build-userland.sh --image agent-box --formats oci,erofs,ext4 --check-trust-boundary
```

# T-006: Multi-arch tagged release on ghcr.io with SHA256SUMS, Sigstore attestations, and cross-rung boot proof (GitHub #1)

**Source:** GitHub #1
**Category:** release
**Milestone:** M3
**Priority:** P1
**Effort:** M
**Status:** open

## Problem

GitHub #1 acceptance criteria require that one tagged release publishes all
kernel targets and image formats on `ghcr.io/podutils/podos` (and GitHub
Releases) in the form of `PodUtils/podcrates#236` (per-architecture
artifacts, `SHA256SUMS`, Cosign `SHA256SUMS.sigstore.json`, provenance
attestations, reproducible builds), and proves that the same userland boots
on native, KVM, UML, and TCG rungs with identical `podinit verify --json`
results.

## Premise

Read GitHub #1 and `docs/decisions.md` (rulings "Releases" and "ghcr.io") on
2026-12-01. Depends on T-003, T-004, T-005, and coordination with
`PodUtils/podvm` and `PodUtils/podinit`.

## Approach

Implement the tagged release workflow to build, hash, Cosign-sign
`SHA256SUMS`, attest provenance, and push OCI indices and assets to
`ghcr.io/podutils/podos`. Add cross-rung smoke tests booting the same built
userland on native/host, KVM, UML, and TCG rungs and comparing
`podinit verify --json` output across rungs.

## Prove

```sh
sh scripts/verify-release.sh --check-sums --check-attestation --check-rungs native,kvm,uml,tcg
```
