Kernel targets, built-in tuning, multi-format userland images, and release verification for `podos`.

# T-003: Native x86_64 and arm64 KVM kernel targets with built-in tuning defaults (GitHub #1)

**Source:** GitHub #1
**Category:** feature
**Milestone:** M1
**Priority:** P1
**Effort:** L
**Status:** done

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
kernels/linux/build.sh native-x86_64 all
kernels/linux/build.sh native-arm64 all
```

## Done

2026-12-02. Targets `native-x86_64` and `native-arm64`
(`kernels/linux/targets/`): Linux 7.3.7, `defconfig` plus
`kvm_guest.config`, `host.config`, `host-ARCH.config`, `guest.config` and
`native.config`; a host kernel package with modules (`linux-image` and
`linux-headers`, release `7.3.7-podos`) whose guest devices are built in,
so the same image boots directly as a guest of podvm's machine tier. The
boot check of every target now reads the tuning: on both native targets,
in CI run 46889588635 and (x86_64) on the session host, zswap was on
with `zstd` at first boot with no initramfs change, the congestion
control `bbr`, the qdisc `fq`, THP `[madvise]` and MGLRU on. CI and the
local build gave the same `native-x86_64` `bzImage` (`63747ca6...`) and
config; patch `linux-7.3.7/0003` gives the packages a fixed changelog date
(as `pvm-730/0002` does for `pvm-host`).

# T-004: PVM host and guest targets and User-Mode Linux ARCH=um target (GitHub #1)

**Source:** GitHub #1
**Category:** feature
**Milestone:** M1
**Priority:** P2
**Effort:** L
**Status:** done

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

The PVM targets moved to T-008 (`pvm-guest`) and T-010 (`pvm-host`), on
`kholia/linux` `pvm-730` (7.3.6) instead of `pvm-612`, for GitHub #2. This
entry keeps the `ARCH=um` target; it adds a `kernels/linux/targets/` file
for it.

## Prove

```sh
kernels/linux/build.sh uml all
kernels/linux/build.sh uml-smp all
```

## Done

2026-12-02. The PVM part moved to T-008 and T-010 (done). Targets `uml`
and `uml-smp` (`kernels/linux/targets/`): Linux 7.3.7 `ARCH=um` with
`uml.config` (static link, hostfs, ubd, the vector network driver, the file
systems of podvm's images, namespaces, seccomp, Landlock, the tuning
without THP); `uml-smp` adds SMP for seccomp mode. Patch
`linux-7.3.7/0002` lets the vector driver link statically, so the guest
reaches a user-space network stack on a `bess` Unix socket with no
`/dev/net/tun`. Both binaries passed `scripts/check-static.sh` and the boot
check (run as a process with a `bess` peer: the file systems, hostfs,
`vec0`, the tuning) in CI run 46894846366 and on the session host;
`uml-smp` ran with `ncpus=2 seccomp=on`. The UML binary is a host
program: it is 10 MB, static. T-013 fixed the clang build of the seccomp
stub, so both targets build with the pinned clang. The clang `uml` binary
differs between CI and the session host (T-014).

# T-005: Shared-layer trusted host and untrusted agent-box userland in OCI, erofs, and ext4 formats (GitHub #1)

**Source:** GitHub #1
**Category:** feature
**Milestone:** M2
**Priority:** P1
**Effort:** L
**Status:** done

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
sudo images/build.sh host amd64 all        # trust check, smoke test, all formats
sudo images/build.sh agent-box amd64 all   # the same; the agent-box trust rules
```

## Done

2026-12-02. `images/` (`images/README.md`) builds `agent-box` and `host`
for amd64 and arm64 from Debian 13 at the pinned snapshot: shared layers
`base` and `build`, leaf layers `agent` and `host`. One root gives the OCI
tar (one gzip layer per podos layer), erofs (lz4hc) and ext4 (published as
`ext4.zst`). `tools/trustcheck.py` checks the trust rules of each image
(no SSH host key, machine id, `authorized_keys`, tailnet state; for
`agent-box` no `AGENTS.md`, operator sudoers rule, podssh, podnode or PEM
private key). Each build runs the trust check, `tools/ocicheck.py` and a
smoke test of the tools in a chroot. Reproducible: the OCI tar, the erofs
image and the decompressed ext4 of `agent-box` amd64 are byte-identical
between CI (release run 46945563444) and the session host, after the fixed
`resolv.conf` of the base layer. Release `podos-20261202-3faa81e` holds
the eight image files of each image and architecture.

# T-006: Multi-arch tagged release on ghcr.io with SHA256SUMS, Sigstore attestations, and cross-rung boot proof (GitHub #1)

**Source:** GitHub #1
**Category:** release
**Milestone:** M3
**Priority:** P1
**Effort:** M
**Status:** done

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
scripts/verify-release.sh TAG --all   # signature, SHA256SUMS, the rung lines
gh attestation verify --repo PodUtils/podos --signer-workflow PodUtils/podos/.github/workflows/release.yml .work/release/TAG/agent-box-amd64.BUILDINFO.txt
```

## Done

2026-12-02. `.github/workflows/release.yml` builds every kernel target, the
unkernel bundle and both images from one commit. It runs the cross-rung
check (`images/boot/check.sh`, `images/boot/compare.py`) and publishes one
GitHub release with `SHA256SUMS`, its keyless cosign signature
(`SHA256SUMS.sigstore.json`) and build provenance for each asset. It also
pushes `ghcr.io/podutils/podos/agent-box` and `.../host` (tags `debian13`,
`debian13-amd64`, `debian13-arm64` and the release tag; one index for both
architectures). Release `podos-20261202-3faa81e` (run 46945563444):
`scripts/verify-release.sh` passed (the signature holds for release.yml at
main, 40 files match `SHA256SUMS`). The verify line of each image agrees on
four amd64 rungs (container on the host kernel, KVM, TCG and UML, with no
failed unit) and on the arm64 TCG rung. `gh attestation verify` passed. The
verify line comes from `/usr/lib/podos/verify` in the image;
`podinit verify --json` of PodUtils/podinit can take its place without a
change of the check.

# T-007: The unkernel bundle built by podos with the podvm patch series (GitHub #2)

**Source:** GitHub #2
**Category:** feature
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

podvm adds an `unkernel` rung (PodUtils/podvm#717, COORD-276 of podvm):
Linux 7.3 compiled to wasm64 with kwemu, an AArch64 CPU in Zig with a JIT
to wasm (`pithings/unkernel`, MIT and GPL-2.0-only). podos must build
`unkernel.wasm` and the arm64 distro images (`alpine.erofs`,
`debian.erofs`) from a pinned upstream commit, reproducibly, and carry
these patches: `negtimeout=0` in `KW9P_OPTIONS` (the 1 s negative-dentry
lag of 9p); the SMP, cgroup2, netfilter and OOM-reclaim changes of
`johnhenry/unkernel-kernels` `vad23026`; and each kwemu patch that podvm
sends. The upstream build needs Zig 0.16, Node 24, clang 21 or newer with
the wasm target, and a patched wasm-ld (LLVM 22). Publish `unkernel.wasm`,
the images and `SHA256SUMS` in a release of podos.

## Premise

Read `pithings/unkernel:.agents/toolchain.md`,
`pithings/unkernel:kernel/README.md`, `pithings/unkernel:kernel/build.sh`
and `pithings/unkernel:guest/README.md` at `f06079e9` on 2026-12-02. Read
the `vad23026` and `vad23026-poll32` recipes of `johnhenry/unkernel-kernels`.
Upstream already carries `metatimeout` for 9p; `negtimeout=0` turns off the
negative dentries that `metatimeout=1000` keeps for 1 s. `vad23026` has
no tick patch; `vad23026-poll32` adds the poll once per 32 calls and
supersedes it. Not measured: the 9p lag with and without the patch.

## Approach

`kernels/unkernel/build.sh` fetches the pinned toolchain
(`kernels/toolchain.env`), clones upstream at `kernels/unkernel/pin.env`,
applies `kernels/unkernel/patches/unkernel/` with `git am`, adds
`kernels/unkernel/patches/linux/` to upstream's kernel series, merges
`kernels/unkernel/fragments/podos.config` into the UP and SMP kernels
through `KW_EXTRA_FRAGS`, runs upstream `kernel/build.sh all`, and writes
the artifacts with `SHA256SUMS`. `.github/workflows/kernels.yml` runs the
same script.

## Prove

```sh
kernels/unkernel/build.sh all
kernels/unkernel/build.sh smoke
grep -a 'negtimeout=0' .work/unkernel/src/vendor/build/initramfs/base.cpio
grep '^CONFIG_HAVE_EFFICIENT_UNALIGNED_ACCESS=y' .work/unkernel/out/config-up
grep '^CONFIG_LOCALVERSION="-podos"' .work/unkernel/out/config-up .work/unkernel/out/config-smp
grep '^CONFIG_CPUSETS=y' .work/unkernel/out/config-up
(cd .work/unkernel/out && sha256sum -c SHA256SUMS)
```

## Done

2026-12-02. Release `kernels-20261202-656c3b3` (https://github.com/PodUtils/podos/releases/tag/kernels-20261202-656c3b3), built by CI run 46855916098 at commit
`656c3b3`: `unkernel.wasm` `b033f6ab...`, `alpine.erofs` `fe5516e8...`,
`debian.erofs` `3287d779...`, `distros.json`, the UP and SMP configs, and
`smoke.txt`. The Prove commands passed on the session host
(`PODOS_WORK=/workspace/cache/unkernel`, `KW_VK=0 KW_VA=0`, see
`docs/hosted-sessions.md`): `negtimeout=0` is in `base.cpio`; both configs
have `CONFIG_LOCALVERSION="-podos"`, `CONFIG_CPUSETS=y` and
`CONFIG_HAVE_EFFICIENT_UNALIGNED_ACCESS=y`; `irq.c` has `KW_RESCHED_POLL 32`.
The smoke test passed in CI, on the local build, and on the downloaded
release assets: `uname -r` is `7.3.4-podos+`; a load through a pointer with
top byte 0x2a reads the value (the bundle of CI run 46837883647, without the
TBI patch, gets SIGSEGV); a file that the host makes shows in the guest
after 0.5 to 10 ms. The two distro images are byte-identical between CI
and the local build. A/B of `HAVE_EFFICIENT_UNALIGNED_ACCESS` (cold read
of `/usr`, 147 MB, from `debian.erofs`, UP kernel, 6 interleaved boots
each, host under load): with 772 to 993 ms (median 850 ms), without 844 to
954 ms (median 883 ms); the difference is inside the noise. Patch 0005
(T-011) came after this release and does not change the image bytes.

# T-008: The pvm-guest kernel target for podvm's machine tier (GitHub #2)

**Source:** GitHub #2
**Category:** feature
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

podvm's pinned machine kernel (Alpine `6.12.110-virt`) is not a PVM guest.
PodUtils/podvm#717 asks for an x86_64 `pvm-guest` kernel: base
`kholia/linux` `pvm-730` (7.3.6), `virt_pvm_full_guest.config` plus
`VIRTIO_MMIO`, `VIRTIO_MMIO_CMDLINE_DEVICES`, `SERIAL_8250(_CONSOLE)`,
`SERIO_I8042`, `KEYBOARD_ATKBD`, `VIRTIO_CONSOLE`, `BLK_DEV_INITRD`,
modules off, and the devices of podvm's machine tier (9p over virtio,
virtio-blk, virtio-net, vsock).

## Premise

The owner built and booted this kernel on 2026-12-01 under PVM, TCG,
Cloud Hypervisor, stock Firecracker v1.18.0 and QEMU with qboot
(PodUtils/podvm#715). A build took 472 s on 4 vCPUs. podos builds it with
clang 22 (LLVM=1), not with gcc as the owner did.

## Approach

`kernels/linux/targets/pvm-guest.env` with `kernels/linux/fragments/guest.config`
and `kernels/linux/fragments/pvm-guest.config`. `kernels/linux/build.sh`
checks each fragment option in `.config` and boots the image under QEMU
TCG with the static `/init` of `kernels/linux/boot/init.c`.

## Prove

```sh
kernels/linux/build.sh pvm-guest all
```

## Done

2026-12-02. Release `kernels-20261202-656c3b3` (https://github.com/PodUtils/podos/releases/tag/kernels-20261202-656c3b3): `pvm-guest-vmlinux` `702ff53e...`,
`pvm-guest-bzImage` `5bbdb70d...` (release `7.3.6`). `kernels/linux/build.sh
pvm-guest all` passed in CI and on the session host: every fragment option
is in `.config`, and under QEMU TCG (`-M pc -cpu max`) `/init` found 9p,
ext4, overlay, squashfs, erofs, tmpfs, fuse, cgroup2 and the virtio blk,
net, 9p, console and vsock drivers, and powered off in 4 s. `vmlinux` and
`bzImage` are byte-identical between CI and the local build. Not run here:
a boot under PVM, Firecracker or Cloud Hypervisor (the owner's
measurements in PodUtils/podvm#715 cover the same config).

# T-009: TCG guest kernels for riscv64, loongarch64, ppc64le, s390x and arm64 (GitHub #2)

**Source:** GitHub #2
**Category:** feature
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

PodUtils/podvm#717 asks for kernels for foreign guests of the machine tier
under TCG: `riscv64`, `loongarch64`, `ppc64le`, `s390x`, and `arm64` in
place of podvm's unpinned `PODVM_MACHINE_KERNEL_ARM64`. Under TCG each
emulated instruction costs, so the config leaves out what only real
hardware needs: no audit, mitigations off by default, no debug info, and
the devices of the `pvm-guest` target.

## Premise

podvm at `c7499f8e` runs `amd64` and `arm64` guests only
(`PodUtils/podvm:crates/podvm/src/machine/guest/arch.rs`): QEMU `virt` with
console `ttyAMA0` for arm64, virtio-pci devices, 9p, virtio-serial ports.
Linux 7.3.7 lets a fragment turn `CPU_MITIGATIONS` off on x86 only. Not
measured: boot time under TCG.

## Approach

One target per architecture on Linux 7.3.7 from kernel.org (SHA-256
pinned): `allnoconfig` with `guest.config`, `tcg.config` and
`tcg-ARCH.config` as `KCONFIG_ALLCONFIG`, the config check, and a QEMU
boot check on the machine podvm would use (`virt`, `virt`, `virt`,
`pseries`, `s390-ccw-virtio`).

## Prove

```sh
for t in tcg-arm64 tcg-riscv64 tcg-loongarch64 tcg-ppc64le tcg-s390x; do kernels/linux/build.sh "$t" all; done
```

## Done

2026-12-02. Release `kernels-20261202-656c3b3` (https://github.com/PodUtils/podos/releases/tag/kernels-20261202-656c3b3): `tcg-arm64-Image` `10a08dcd...`,
`tcg-riscv64-Image` `8696410d...`, `tcg-loongarch64-vmlinux` `8f390a0e...`,
`tcg-ppc64le-vmlinux` `0034a398...`, `tcg-s390x-bzImage` `901c3eb8...`.
Each target passed the config check and the QEMU TCG boot check in CI
and on the session host; each guest powered off by itself (riscv64 under
1 s, loongarch64 1 s, ppc64le 7 s). The boot check found and the fragments
fixed: riscv64 `RISCV_ISA_FALLBACK` and `FPU`; ppc64le
`PPC_OF_BOOT_TRAMPOLINE`, `ALTIVEC` and `VSX`; loongarch64 `CPU_HAS_LSX`,
`CPU_HAS_LASX` and the syscon power-off. QEMU 8.2 boots no LoongArch
kernel directly, so the check builds `qemu-system-loongarch64` 11.1.3
(a local build script, since replaced by the podos QEMU, T-021). Four images are byte-identical
between CI and the local build; the loongarch64 `vmlinux` differs in its
build ID note only (40 bytes in `.notes`).

# T-010: The pvm-host kernel package with the security notes (GitHub #2)

**Source:** GitHub #2
**Category:** feature
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

PodUtils/podvm#717 asks for a `pvm-host` kernel package with
`CONFIG_KVM_PVM=m` and the one-branch patch of
`arch/x86/include/asm/kvm_types.h` (PodUtils/podvm#715), and a record of
the open security questions before it runs hostile code: no CPU-buffer
clearing on PVM guest entry (found by grep), no TSA or VMSCAPE mitigation
in the cocoonstack 6.12.33 kernel, and a host `WARNING` from a guest whose
firmware never enters PVM mode.

## Premise

The owner built `pvm-730` with the Debian config trimmed by
`localmodconfig` to the modules of five hosts, plus a fragment, and booted
it on an Intel and an AMD host (PodUtils/podos#1). That config depends on
the lsmod of the fleet and is not in a repository. podos starts from
`x86_64_defconfig` and `kvm_guest.config` instead. Not measured: a boot of
the podos package on a fleet host.

## Approach

`kernels/linux/targets/pvm-host.env`: the patch in
`kernels/linux/patches/pvm-74/`, `kernels/linux/fragments/pvm-host.config`,
the config check, a QEMU TCG boot that loads `kvm-pvm.ko` and its
dependencies and checks `/dev/kvm`, and `bindeb-pkg`.
`kernels/linux/PVM-SECURITY.md` holds the security notes.

## Prove

```sh
kernels/linux/build.sh pvm-host all
ls .work/linux/out/pvm-host/linux-image-*.deb
```

## Done

2026-12-02. Release `kernels-20261202-656c3b3` (https://github.com/PodUtils/podos/releases/tag/kernels-20261202-656c3b3):
`linux-image-7.3.6-podos-pvm_7.3.6-podos-pvm-1_amd64.deb` `f7f956e9...`,
`linux-headers-7.3.6-podos-pvm_7.3.6-podos-pvm-1_amd64.deb` `8bb82b37...`,
`pvm-host-bzImage` `7de4aa59...`. `kernels/linux/build.sh pvm-host all`
passed in CI and on the session host: the config check (with
`KVM_PVM=m`, `MITIGATION_TSA=y`, `MITIGATION_VMSCAPE=y`), and under QEMU
TCG with `pti=off` `kvm-pvm.ko` and its dependencies loaded and
`/dev/kvm` appeared. The image package holds `kvm.ko`, `kvm-intel.ko`,
`kvm-amd.ko` and `kvm-pvm.ko`. `kernels/linux/PVM-SECURITY.md` holds the
open security questions. `bzImage` is byte-identical between CI and the
local build; the packages differed in their changelog date and the
config's rustc line, which `25c709c` removes (patch
`pvm-730/0002`). CI run 46865735975 at `25c709c` and a local build then
gave the same config, `bzImage` and image package. The headers package
still differs: it carries host tools (`fixdep`, `modpost`, `objtool`)
linked against the C library of the build host, and the generated
`cpufeaturemasks.h` differs in its text. Not run here: a boot of the package on a fleet host and a
PVM guest under it.

# T-011: The patched mkfs.erofs of unkernel crashes now and then while it builds a distro image (GitHub #2)

**Source:** GitHub #2
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

The unkernel build makes its distro images with a patched `mkfs.erofs`
(erofs-utils 1.9.4 plus `guest/tools/erofs-utils-patches/` of
`pithings/unkernel`). On the session host, `mkfs.erofs` stopped with
SIGSEGV in 2 of 4 runs of `kernel/build.sh distro alpine`
(`guest/lib/image.sh`, `distro_erofs`). When the first pass
(`--MZ-front=1`) crashes after it prints the size of the metadata zone,
the build goes on; when the second pass crashes, the build fails. A
release build that meets the crash fails and must run again.

## Premise

Seen on 2026-12-02 on a 4-vCPU host under load (two kernel builds at the
same time). Not seen in CI run 46837883647. Not measured: the rate on a
quiet host, and the faulting function.

## Approach

Build erofs-utils with `-g -fsanitize=address`, run the two
`mkfs.erofs` passes of `distro_erofs` on the kept `alpine.tar` in a loop,
and find the fault. Fix it in a patch of the podos series
(`kernels/unkernel/patches/unkernel/`), under the vendoring ruling, with
the loop as its reproducer.

## Prove

```sh
# On a 4-vCPU host, after kernel/build.sh distro alpine (keeps alpine.tar):
m=vendor/toolchain/erofs-utils/bin/mkfs.erofs
a="--quiet --tar=f -L kwroot -U fba0c6ec-c318-4dc4-8de3-8a060823376d -T 1793870364 --mkfs-time --preserve-mtime -zzstd,level=15 -C131072 -Efragments --sort=tar --nofrag-first=15 --MZ"
for j in 1 2 3 4; do (for i in $(seq 25); do $m --workers=1 $a --MZ-front=$((i % 2 ? 1 : 15)) o$j.erofs vendor/build/distro/alpine.tar; [ $? -lt 128 ] || echo SEGV; done) & done; wait
kernel/build.sh distro && sha256sum vendor/build/distro/*.erofs
```

## Done

2026-12-02. The commands above, on the session host: with four workers
(the default) 43 of 100 runs crashed with SIGSEGV; with `--workers=1` none
of 100 crashed. One worker gives a byte-identical image (`2b910aca...` for
the second pass of both). Patch
`kernels/unkernel/patches/unkernel/0005-image.sh-build-the-erofs-images-with-one-compression.patch`
adds `--workers=1` to each `mkfs.erofs` call of `guest/lib/image.sh`. A
full `kernel/build.sh distro` with the patch gave the same images as
before: `alpine.erofs` `fe5516e8...` (id `alpine-3.24.4-bdb141120bd29586`)
and `debian.erofs` `3287d779...` (id `debian-13.7-d52108f96c62d403`, the
same as CI run 46837883647). The fault inside the threaded compression of
erofs-utils is not located; the patch removes the crash from the build,
and its reproducer above decides when it can go.

# T-012: The build ID of the tcg-loongarch64 vmlinux depends on the build path (GitHub #2)

**Source:** GitHub #2
**Category:** defect
**Milestone:** M1
**Priority:** P3
**Effort:** S
**Status:** done

## Problem

Three builds of `tcg-loongarch64` from the same inputs at three build
paths (CI, `/workspace/cache/linux`, `/workspace/cache/lw2`) gave three
`vmlinux` files. They differ in 40 bytes only: the 20-byte GNU build ID in
`.notes` and its copy in `.data`. Even `vmlinux.unstripped`, the direct
output of the link, differs in those bytes only. The `vmlinux` of
`pvm-guest` (x86_64) and of `tcg-ppc64le` is byte-identical between the
same CI and local paths, so the cause is in the LoongArch build
(`CONFIG_ARCH_VMLINUX_NEEDS_RELOCS`: `--emit-relocs --discard-none`, or a
post-link step), not in the toolchain pins.

## Premise

Measured on 2026-12-02: the SHA-256 of the three files and a byte compare
(`cmp -l`) mapped to the section table. Not found: the input of the hash
that carries the path.

## Approach

Link `vmlinux` at two paths with `--build-id=sha1` and with a fixed
`--build-id=0x...`, compare the linker inputs (`vmlinux.o`, the kallsyms
objects, `.tmp_vmlinux*`) to find the path-dependent one, and remove the
path (for example a prefix map in `KCFLAGS` or `KAFLAGS`) in
`kernels/linux/build.sh` or a fragment.

## Prove

```sh
PODOS_WORK=/tmp/a kernels/linux/build.sh tcg-loongarch64 all
PODOS_WORK=/tmp/b kernels/linux/build.sh tcg-loongarch64 all
cmp /tmp/a/out/tcg-loongarch64/vmlinux /tmp/b/out/tcg-loongarch64/vmlinux
```

## Done

2026-12-02. The cause: `arch/loongarch/vdso/Makefile` compiles the vDSO
with `-g` and `-Wa,-gdwarf-2`, and links `vdso.so.dbg` with `--build-id`
before `objcopy -S` strips the DWARF, which holds the absolute source and
build directories. The vDSO build ID went into `vmlinux`, and with it the
build ID of `vmlinux`. Patch
`kernels/linux/patches/linux-7.4/0001-loongarch-vdso-build-without-debug-info.patch`
drops both flags (`kernels/linux/targets/tcg-loongarch64.env`). The Prove
commands, with the work directories `/workspace/cache/lwa` and
`/workspace/cache/lwb`: both builds passed the boot check, and both
`vmlinux` files are `ea03b471...`.

# T-013: The UML seccomp stub built by clang 22 crashes the first user process (GitHub #1)

**Source:** GitHub #1
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

A UML kernel (Linux 7.3.7, `ARCH=um`, x86_64) built with the pinned clang
22.1.8 boots in ptrace mode, but in seccomp mode (`seccomp=on`, which SMP
UML needs) `/init` dies at once:
`init[1]: segfault at 0 ip 00007f7fffe5de60 sp 0000000000000000 error 200`,
then `Attempted to kill init`. The same `.config` built with gcc 13.3
boots in seccomp mode with two CPUs and passes the boot check. So the
`uml-smp` target builds with the gcc of the host (`TOOLCHAIN=gcc`), which
the pins of podos do not cover.

## Premise

Measured on 2026-12-02 on the session host (Linux 6.18 in a Firecracker
guest): the clang `uml` binary with `seccomp=on`, the clang `uml-smp`
binary with `ncpus=1` and `ncpus=2`, and the gcc `uml-smp` binary with
`ncpus=2`. Not measured: another host kernel, and which object of
`arch/um/kernel/skas/` (the stub, `stub_exe`) differs.

## Approach

Build `arch/um/kernel/skas/stub_exe` and `stub.o` with clang and with gcc,
swap them one at a time into the clang build, and find the object that
breaks the seccomp path (the ip is in the stub page, the sp is 0: a stub
entered with a wrong stack). Fix it with a patch of `linux-7.3.7/` (for
example the flags of the stub), then set `uml-smp` back to the pinned
clang.

Narrowed on 2026-12-02: a clang build with the `stub_exe` of a gcc build
still crashes, so `stub_exe` is not the faulty object. The stub page
(`.__syscall_stub` of `arch/um/kernel/skas/stub.o`) differs: clang's
`stub_signal_interrupt` is 778 bytes, gcc's 753; neither uses SSE
registers (`-mno-sse` holds). Next: link gcc's `stub.o` into the clang build
(kbuild rebuilds it on a changed command line, so replace it after the
build and relink), then compare the two `stub_signal_interrupt` bodies,
which restore the registers of the user process (the crash has sp 0).

## Prove

```sh
kernels/linux/build.sh uml-smp all
llvm-objdump -d --section=.__syscall_stub .work/linux/build/uml-smp/arch/um/kernel/skas/stub.o
```

## Done

2026-12-02. Cause: `stub_signal_restorer()` (`arch/um/kernel/skas/stub.c`)
must enter `rt_sigreturn` with the stack pointer at the signal frame. With
`CONFIG_FRAME_POINTER=y`, clang 22 starts it with `push %rbp`, so the host
kernel read the frame 8 bytes off and restored wrong registers (sp 0).
Patch `linux-7.3.7/0004` builds `stub.o` with `-fomit-frame-pointer`; the
restorer is now `mov $0xf,%eax; syscall`. `uml` and `uml-smp` take the
patch, and `uml-smp` builds with the pinned clang again (no
`TOOLCHAIN=gcc`). On the session host the clang `uml-smp` binary passed the
boot check with `ncpus=2 seccomp=on`, and the clang `uml` binary ran `/init`
and its checks with `seccomp=on`. The cross-host difference of the clang UML
binary moved to T-014.

# T-014: The clang UML binary differs between CI and the session host (GitHub #1)

**Source:** GitHub #1
**Category:** defect
**Milestone:** M1
**Priority:** P3
**Effort:** S
**Status:** done

## Problem

The static UML binary of target `uml`, built by the pinned clang from the
same commit, has one hash in CI and another on the session host. The other
kernel targets are byte-identical across hosts. A UML binary links with the
`ld` and the static glibc of the build host, which the pins of podos do not
cover.

## Premise

Measured on 2026-12-02: CI run 46894846366 against a build on the session
host (both Ubuntu 24.04; the session host has glibc 2.39-0ubuntu8.12, and the runner can have another update of it). Measured again with
patch 0004 (release run 46945563444): `uml` `2050e40e...` in CI,
`ade13cf9...` locally. The kernel sections (`.ltext`, `.init.text`,
`.data`) have equal sizes; `.text` (the libc part) is 10 KB larger in CI,
and `.notes`, `.got` and `.eh_frame` differ in size. So the static glibc of
the build host is the cause; the kernel sections differ only by the moved
addresses.

## Approach

Link against a pinned static C library: `SYSROOT=debian13` in the target
file makes `build.sh` unpack `libc6-dev`, `linux-libc-dev` and
`libgcc-14-dev` of the Debian snapshot of `images/pin.env` (pins in
`kernels/toolchain.env`) and pass `CC="clang --sysroot=..."`. `BUILDINFO.txt`
names the packages.

Applied on 2026-12-02 to `uml` and `uml-smp`: clang resolves `libc.a` and
`crtbeginT.o` from the sysroot, and both binaries passed the boot check
(`uml` `63ad2322...`, `uml-smp` `b3a304ad...` on the session host). The
link stays with the GNU ld of the host: with `-fuse-ld=lld`, ld.lld
refuses the RELRO layout of the UML linker script, and with
`-z norelro` it puts segments of different permissions on one page (the
script places the sections with no page alignment), so the binary
crashes at once.

## Prove

```sh
kernels/linux/build.sh uml all
sha256sum .work/linux/out/uml/linux   # equal to the hash in CI
```

## Done

2026-12-02. With the pinned sysroot, `uml` (`63ad2322...`) and `uml-smp`
(`b3a304ad...`) are byte-identical between CI run 46973941109 (commit
`e393c69`) and the session host. Both passed `scripts/check-static.sh` and
the boot check in CI and locally. The GNU ld of the host still links them;
the two hosts (Ubuntu 24.04) gave the same bytes with it.

# T-015: unkernel.wasm differs between two builds of the same inputs (GitHub #2)

**Source:** GitHub #2
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

`unkernel.wasm` of release `kernels-20261202-656c3b3` and of release
`podos-20261202-3faa81e` differ in 178 bytes, though the kernel inputs are
the same (equal configs; patch `0005` changes only the erofs image step).
The bytes are the lld identity in the kernel banner:
`LLD 22.1.8 (https://github.com/llvm/llvm-project.git 89ecc33a...)` against
`... cd0f74c8...`. So podvm cannot check a new build of the bundle against
a release.

## Premise

Measured on 2026-12-02 with `cmp -l` of the two release assets. The
`build_toolchain` step of upstream `kernel/build.sh` clones `llvmorg-22.1.8`
(commit checked) and applies `kernel/patches/llvm` with `git am`; the new
commits carry the time of the build, and `LLVM_APPEND_VC_REV` (on by
default) puts the hash of HEAD in the lld version.

## Approach

Patch `patches/unkernel/0006` sets `-DLLVM_APPEND_VC_REV=OFF` on the lld
build. Then the banner reads `LLD 22.1.8` for each build. Two CI builds of
the same commit (`kernels.yml`, unkernel only) must give the same
`unkernel.wasm`; a hosted session cannot compare, because it builds
without the Vulkan and VA-API drivers.

Applied on 2026-12-02: a local build with the patch gives the banner
`... LLD 22.1.8) #c130593c4fe6 ...` with no hash, and the smoke test
passed.

## Prove

```sh
KW_VK=0 KW_VA=0 kernels/unkernel/build.sh all
strings .work/unkernel/out/unkernel.wasm | grep -m1 'Linux version'   # LLD 22.1.8 with no hash
```

## Done

2026-12-02. Two CI builds of the unkernel at different times, runs
46970807080 (commit `9da21b2`) and 46982001858 (commit `7fcd140`, the same
unkernel inputs), give the same `unkernel.wasm`
(`e21e6882c0283d3d7ebfe848a47103a2aebe2c98661bfbd0c4b90653aa9c0059`) and
the same `distros.json` as release `podos-20261202-3faa81e`. The banner
reads `LLD 22.1.8` with no hash.

# T-016: The unkernel bundle with kw.cache= of kwemu (GitHub #2)

**Source:** GitHub #2
**Category:** feature
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

PodUtils/podvm#717 (amended 2026-12-02 19:05 UTC, phase 2) asks for a
bundle with podvm's kwemu patch 0004: `kw.cache=` chooses the cache sizes of
kwemu at boot (ABI 5). With `kw.cache=build` podvm measured an xz 5.8.4
configure and make at 511 s against 650 s. 0004 needs 0002. 0001 and 0003
are optional; 0005 is not for merge.

## Premise

Read the patches on branch `wip/qemu-patches` of PodUtils/podvm on
2026-12-02. They apply on top of the podos series. 0004 also adds a
`vendor` symbolic link to a path of the podvm host, which would replace the
vendor tree of the build.

## Approach

Carry 0002 and 0004 as `patches/unkernel/0007` and `0008`, without the
`vendor` hunk. Extend `smoke/smoke.sh` with a second boot that adds
`kw.cache=build` and checks the sizes that the kernel reports. Leave out
0001 and 0003: the bundle that podvm runs does not need them. Publish the
bundle in the next release.

Applied on 2026-12-02: a local build (`KW_VK=0 KW_VA=0`) passed every
smoke check, with `kw.cache=build: pass` (the kernel reports 2^15 sets,
896K ops, 256K tenured).

## Prove

```sh
KW_VK=0 KW_VA=0 kernels/unkernel/build.sh all   # smoke: kw.cache=build: pass
```

## Done

2026-12-03. Release `podos-20261203-8be3e85` (run 46996226963) holds the
bundle: `unkernel.wasm`
`fd5d8756e24d4cefb052221e18088bb0837e98b0b85929e56ada6c9e2647ce75`,
`distros.json` `db8afda8...` (`abi` 5), the same `alpine.erofs` and
`debian.erofs`. Its smoke test in CI passed `kw.cache=build`.
`scripts/verify-release.sh` passed on the release.

# T-017: A manifest per kernel target and the UML mode line (GitHub #4)

**Source:** GitHub #4
**Category:** feature
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

PodUtils/podvm#728 (COORD-283 of podvm) asks for each kernel target: a
manifest (`artifact.json`) with the role and SHA-256 of each file, whether
the binary is static and the vCPU limit, pinned by its own SHA-256 in
`SHA256SUMS`; and for UML a fixed kernel-log line with the user-space mode,
which the init of a guest reads from `/dev/kmsg` before a payload starts.

## Premise

Read PodUtils/podvm#728 on 2026-12-03. A UML 7.3.7 kernel chooses its mode
in `os_early_checks()` before printk works and reports it on the stderr of
the host process only.

## Approach

`kernels/linux/artifact.py` writes `artifact.json` in the dist step (schema
`podos-artifact-1`; roles `kernel`, `kernel_elf`, `kconfig`, `package`,
`buildinfo`); the release names it `TARGET-artifact.json`. Patch
`linux-7.3.7/0005` prints `UML userspace mode: MODE, ncpus N` from an early
initcall; the boot check of `uml` and `uml-smp` requires the line.
`kernels/README.md` documents both.

Applied on 2026-12-03: `uml` printed `UML userspace mode: ptrace, ncpus 1`
and `uml-smp` printed `UML userspace mode: seccomp, ncpus 2`; both passed
the boot check, and the manifests are right (`uml-smp`: `linking` static,
`vcpus_max` 8).

## Prove

```sh
kernels/linux/build.sh uml-smp all   # boot check: kernel log: UML userspace mode: seccomp, ncpus 2
scripts/verify-release.sh TAG        # TARGET-artifact.json in SHA256SUMS
```

## Done

2026-12-03. Release `podos-20261203-ac8389b` (run 47028425485) holds `TARGET-artifact.json` of each Linux target and
of LKL, each listed in `SHA256SUMS` (signed). `uml-smp-artifact.json`
(`9ea7bdf4...`) and `uml-smp-linux` (`76af2c71...`) are byte-identical to
the build on the session host. The boot checks of `uml` and `uml-smp` in
CI required the mode line. `scripts/verify-release.sh` passed (55 files).

# T-018: An opt-in uml-smp variant with BBRv3 (GitHub #4)

**Source:** GitHub #4
**Category:** feature
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** done

## Problem

PodUtils/podvm#728 asks, as an option, for a variant of `uml-smp` with
BBRv3 from `google/bbr` branch `bbr-v3-2026-09-16-01` (its own module
`bbr3`, `CONFIG_TCP_CONG_BBR3`, so `bbr` stays BBR v1), with an origin
header, for podvm to measure on a constrained host before any default
change (call C4).

## Premise

Read on 2026-12-03: the branch is based on Linux 7.1.0-rc5; podos targets
use Linux 7.3.7. The kit of PodUtils/podvm#728 carries hand ports with no
origin header, which podvm asks not to take.

## Approach

Take the BBRv3 commits of the pinned branch commit as patches of
`linux-7.3.7/`, each with an origin header and a reproducer; port the hunks
that do not apply. Add target `uml-smp-bbr3` (fragments of `uml-smp` plus
`CONFIG_TCP_CONG_BBR3=y`, default stays `bbr`), and a boot check that
`net.ipv4.tcp_available_congestion_control` lists `bbr3`.

Applied on 2026-12-03: the 13 kernel commits of the branch
(`c1c3d01e3a90..5dee74110da3`) apply to Linux 7.3.7; `0009` needed a new
context line in `tcp_disconnect()`. `uml-smp-bbr3` passed the boot check
on the session host (`bbr3` in `tcp_available_congestion_control`, mode
line `seccomp, ncpus 2`).

## Prove

```sh
kernels/linux/build.sh uml-smp-bbr3 all
```

## Done

2026-12-03. Release `podos-20261203-ac8389b` (run 47028425485) holds `uml-smp-bbr3-linux` (`a208643c...`) and its
manifest. Its boot check in CI found `bbr3` in
`tcp_available_congestion_control` and the seccomp mode line. The default
of every other target stays `bbr` (BBR v1). podvm measures it before any
default change (call C4).

# T-019: A static LKL library for musl (GitHub #4)

**Source:** GitHub #4
**Category:** feature
**Milestone:** M1
**Priority:** P3
**Effort:** M
**Status:** done

## Problem

PodUtils/podvm#728 measured a Linux Kernel Library (LKL) build of the kit:
a rewritten `getpid` at 148.65 ns with `HZ=100`. The kit ships
`liblkl.so` (glibc), which a static podvm cannot load. podvm asks, if podos
builds LKL: a static `liblkl.a` with its headers, built for musl, `HZ=100`,
with the source fetch verified before extraction.

## Premise

Read on 2026-12-03. Upstream LKL (`lkl/linux`) is a separate tree; its
`tools/lkl` builds `liblkl.a`. Not measured here.

## Approach

Pin an `lkl/linux` commit. Build `ARCH=lkl` with the pinned LLVM for
`x86_64-linux-musl` against a musl sysroot (Debian `musl-dev` of the
pinned snapshot, compiler-rt of the LLVM release), `HZ=100`, and ship
`liblkl.a`, the headers and an `artifact.json` (linking `static`). A smoke
test links a static musl program that boots LKL and calls `getpid`.

Applied on 2026-12-03: `kernels/lkl/build.sh` with `lkl/linux` at
`6a9ae43d` (Linux 6.18.0) and two patches for musl (the LLVM target, and
`sys/types.h` in `lkl.h`). The smoke program, linked static against the
stripped `liblkl.a` (20 MB) and the released headers, booted LKL and
printed `lkl-getpid 1`. `kernels.yml` builds it (input `lkl`), and
`release.yml` publishes it. Not measured: the syscall-rewrite path of the
kit (148.65 ns); a plain `lkl_sys_getpid` took 0.8 to 8.9 us on the
session host under load.

## Prove

```sh
kernels/lkl/build.sh all   # smoke: a static musl program boots LKL
```

## Done

2026-12-03. Release `podos-20261203-ac8389b` (run 47028425485) holds `lkl-liblkl.a` (`bdf9d298...`),
`lkl-headers.tar.gz`, `lkl-config`, `lkl-BUILDINFO.txt` and
`lkl-artifact.json`; every file is byte-identical between CI and the
session host. The CI smoke test passed. Reproducibility needed a build
without debug info (the build ID of `lkl.o` hashed it) and `RUSTC` naming
no tool. `gh attestation verify` passed on `lkl-artifact.json`.

# T-020: A post-quantum co-signature of the release SHA256SUMS

**Source:** PodUtils/podcrates#294 (a cross-project audit of the owner's
account, 2026-12-03)
**Category:** release
**Milestone:** M3
**Priority:** P2
**Effort:** S
**Status:** open

## Problem

PodUtils/podcrates#294 asks for a post-quantum co-signature of each
release `SHA256SUMS` (`SHA256SUMS.pqsig`, SLH-DSA-SHA2-128s or ML-DSA-87)
beside the keyless Sigstore signature, in the release workflows of
static-pkgs and podos. podcrates adds the verification to `pod-release`
(`PodUtils/podcrates@T-830`) and wires the co-signing into the workflows of PodUtils.

## Premise

Read on 2026-12-03. The same audit asks for ChaCha20-Poly1305, AES and
WireGuard in the podos kernels: release `podos-20261203-ac8389b` already
builds WireGuard and `CRYPTO_LIB_CHACHA20POLY1305` into every target and
`CRYPTO_LIB_AES_ARCH` into the native targets; the AEAD template
`CRYPTO_CHACHA20POLY1305` serves only IPsec and kTLS, which no target
uses. So only the co-signature is left.

## Approach

When `pod-release` verifies `SHA256SUMS.pqsig`, take its signing step (or
its reusable workflow, pinned by tag) into the publish job of
`release.yml`, publish `SHA256SUMS.pqsig` and its public key, and verify
it in `scripts/verify-release.sh`.

## Prove

```sh
scripts/verify-release.sh TAG   # the Sigstore signature and the PQ co-signature hold
```

## Start condition

A tagged release of PodUtils/podcrates whose `pod-release` verifies
`SHA256SUMS.pqsig`, and a signing key that the release workflow can use
without a secret in a file of this repository.

# T-021: Static QEMU built by podos: system and user-mode emulators, qemu-img, firmware (GitHub #5)

**Source:** GitHub #5
**Category:** feature
**Milestone:** M1
**Priority:** P1
**Effort:** L
**Status:** done

## Problem

The owner ruled on 2026-12-03 that every hypervisor of PodUtils is built
in and belongs to podos. QEMU 11.1.3 (the system emulators of podvm's
machine tier, the user-mode emulators of its emulate tier, `qemu-img` and
the firmware data) comes today from PodUtils/static-pkgs (`pkgs/qemu`,
release `qemu-11.1.3.1`). The podos boot checks use the QEMU of the host,
and a local build for loongarch64.

## Premise

Read `pkgs/qemu` of PodUtils/static-pkgs at `abb0387` on 2026-12-03
(0BSD; the recipe comes from `hermeticbuild/qemu-prebuilt`, MIT, whose
notice it keeps). It builds static-pie with musl in a pinned Alpine image,
checks the tarball by SHA-256 and signature and against the tag, builds
glib, libaio and libslirp from pinned sources, and records each file of
the link. Its Alpine build packages come from `apk upgrade` and are not
pinned; `components.txt` records them.

## Approach

Take the recipe into `hypervisors/qemu/` of podos with its notices. Keep
the targets and assets of static-pkgs, so consumers change only the
release URL. Pin the Alpine packages, or record why they cannot be pinned.
Build amd64 and arm64 on native runners in a workflow that `release.yml`
calls, run the checks of the recipe (static, `--version`, KVM in
`-accel help`, a boot of each system emulator with its firmware), and
then use the podos QEMU in the boot checks of the kernel targets.

Started on 2026-12-03: `hypervisors/qemu/` holds the port (`pin.env`,
`build.sh`, `container.sh`, `check.sh`, `linked.py`, `link-inputs.py`, the
release key and the notice), and `.github/workflows/hypervisors.yml` builds
amd64 and arm64. The Alpine build packages stay unpinned (Alpine keeps only
the newest build); `components.txt` records them. A hosted session cannot
run the container build (it has no network in a container), so CI is the
proof. Next: a green run of `hypervisors.yml`, then `release.yml`
publishes the assets, then the boot checks use them.

## Prove

```sh
hypervisors/qemu/build.sh amd64   # static binaries, the checks of the recipe
scripts/verify-release.sh TAG --hypervisors   # the hypervisor assets in SHA256SUMS
```

## Done

2026-12-04. Release `podos-20261204-36fdae2` (run 47286592854) holds the
static QEMU 11.1.3 for amd64 and arm64 hosts; `scripts/verify-release.sh
podos-20261204-36fdae2 --all --hypervisors` passed, and the amd64 binaries
are `static-pie linked`. The boot checks of the kernel targets and the
cross-rung check of the images now use that QEMU
(`kernels/linux/boot/qemu.sh`, pins in `kernels/linux/boot/qemu.env`); the
workflows install no QEMU. On the session host, with the QEMU of the host
blocked, the boot checks of `tcg-loongarch64`, `pvm-guest`, `tcg-s390x`,
`tcg-riscv64`, `tcg-ppc64le` and `tcg-arm64` passed with the six podos
system emulators, and `images/boot/check.sh` passed the tcg rung of
`agent-box` for amd64 and arm64. `scripts/check-pins.sh` passed with the 14
new pins. The arm64 host path and the kvm rung run only in CI.

# T-022: The QEMU variants qemu-pcache and qemu-pcid built by podos (GitHub #7)

**Source:** GitHub #7
**Category:** feature
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

PodUtils/static-pkgs also builds two patched QEMU variants: `qemu-pcache`
(14 patches: a persistent translation cache for the user-mode emulators)
and `qemu-pcid` (one patch: PCID in TCG). Under the ruling of 2026-12-03
they belong to podos.

## Premise

Read `pkgs/qemu-pcache` and `pkgs/qemu-pcid` of static-pkgs at `abb0387`:
each is a patch series on the build of `pkgs/qemu`, with its own checks.

## Approach

After T-021, add each variant as a patch set of `hypervisors/qemu/` with
the patches and checks of static-pkgs, and publish its assets under the
same names.

PodUtils/podvm#739 (COORD-292, answered in GitHub #7) asks podos to build
and release both from its patches (branch `wip/qemu-patches` at `48dc84f1`;
the same bytes as the recipes of static-pkgs).

Started on 2026-12-03: `hypervisors/qemu/variants/` holds the patches,
`pcache.env` and `pcid.env`, and `check-pcache.sh` and `check-pcid.sh`
(ported from static-pkgs). `build.sh` takes `PODOS_QEMU_VARIANT`, and
`check.sh` checks only the binaries and firmware of the build. The archives
are named `qemu-NAME-REST`. `hypervisors.yml` builds pcache on amd64 and
pcid on amd64 and arm64 (job `qemu-variant`). Next: the green run, then the
release.

## Prove

```sh
PODOS_QEMU_VARIANT=pcache hypervisors/qemu/build.sh amd64
PODOS_QEMU_VARIANT=pcid hypervisors/qemu/build.sh amd64
```

## Done

2026-12-04. Release `podos-20261204-36fdae2` (run 47286592854, commit `36fdae2`) holds
`qemu-pcache` (nine user-mode targets, amd64 hosts) and `qemu-pcid`
(`qemu-system-x86_64`, amd64 and arm64 hosts) with `img` and `data`
archives and each patch as a source asset. The jobs `qemu-variant` of
`hypervisors.yml` built each one and passed `check.sh` with
`check-pcache.sh` (the same output with no cache, an empty cache, the warm
cache and `QEMU_PCACHE_VERIFY=1`) and `check-pcid.sh` (`pcid` true under
TCG, false in the control build). `scripts/verify-release.sh podos-20261204-36fdae2
--all --hypervisors` passed. GitHub #7 holds the tag.

# T-023: Cloud Hypervisor built from source by podos (GitHub #5)

**Source:** GitHub #5
**Category:** feature
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

Under the ruling of 2026-12-03 Cloud Hypervisor belongs to podos.
PodUtils/static-pkgs mirrors the static binary of upstream (v55.0) by
SHA-256; it does not build it.

## Premise

Read `pkgs/cloud-hypervisor` of static-pkgs at `abb0387` on 2026-12-03.
Cloud Hypervisor is Rust (Apache-2.0 AND BSD-3-Clause), and its upstream
builds a static musl binary.

## Approach

Build the pinned tag from source with a pinned Rust toolchain for
`x86_64-unknown-linux-musl` and `aarch64-unknown-linux-musl`, static, with
`--locked`; check `--version` and the static check; boot the `pvm-guest`
or `native-x86_64` kernel of podos under it where `/dev/kvm` exists; and
publish it with an `artifact.json`.

Started on 2026-12-03: `hypervisors/cloud-hypervisor/` builds v55.0 with
Rust 1.99.1, the pinned clang for the C code of `ring` against `musl-dev`
of the pinned snapshot (pins moved to `kernels/toolchain.env`, shared with
LKL), and the pinned `ld.lld`; arm64 is a cross build. On the session host
both architectures built static, and the amd64 `cloud-hypervisor` and
`ch-remote` report v55.0. `hypervisors.yml` builds both and checks each on
its own host (with a boot of `pvm-guest-vmlinux` under KVM on amd64). Next:
the green run, then the release.

## Prove

```sh
hypervisors/cloud-hypervisor/build.sh amd64   # static binary, --version
```

## Done

2026-12-04. Release `podos-20261204-36fdae2` (run 47286592854, commit `36fdae2`) holds
`cloud-hypervisor-55.0-linux-amd64.tar.gz` and `-arm64.tar.gz`
(`cloud-hypervisor`, `ch-remote`), the source `cloud-hypervisor-55.0.tar.xz`
and a `BUILDINFO.txt` per architecture. The jobs `cloud-hypervisor` and
`cloud-hypervisor-check` of `hypervisors.yml` passed on both hosts (on
amd64 with a boot of `pvm-guest-vmlinux` under KVM). The amd64 binaries
are `static-pie linked` and report `cloud-hypervisor v55.0` on the session
host. `scripts/verify-release.sh podos-20261204-36fdae2 --all --hypervisors` passed.
The `artifact.json` of the Approach is not in the release: T-028 takes it.

# T-024: Firecracker built from source by podos (GitHub #5)

**Source:** GitHub #5
**Category:** feature
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** done

## Problem

Firecracker is a hypervisor (a virtual machine monitor), so under the
ruling of 2026-12-03 it belongs to podos. `catalog/tools.toml` of
PodUtils/static-pkgs lists it as wanted (asked by its survey T-015), and
the `pvm-guest` target of podos boots under it (GitHub #1).

## Premise

Read `catalog/tools.toml` of static-pkgs at `ac2ddc6` on 2026-12-03:
`firecracker` is wanted, with no package. Firecracker is Rust
(Apache-2.0), and upstream builds static musl binaries for x86_64 and
aarch64.

## Approach

Build the pinned tag from source as `hypervisors/cloud-hypervisor/` does
(pinned Rust, the musl sysroot, ld.lld, arm64 as a cross build), with
`firecracker` and `jailer`; check each on its host, and on amd64 with KVM
boot `pvm-guest-vmlinux` (virtio-mmio, 8250, i8042) to the root mount.

Started on 2026-12-03: `hypervisors/firecracker/` builds v1.18.0 (commit
`eaf83bb7`) with Rust 1.97.0 of the tag. It needed the uapi headers in the
musl sysroot (now `ensure_musl_sysroot` of `kernels/lib.sh`, shared with
Cloud Hypervisor), the libclang of the pinned LLVM for bindgen
(`ensure_libclang`), and a pinned static `libseccomp` for the build script.
On the session host both architectures built static, and the amd64
`firecracker` and `jailer` report v1.18.0. `hypervisors.yml` builds and
checks both. Next: the green run, then the release.

## Prove

```sh
hypervisors/firecracker/build.sh amd64
hypervisors/firecracker/check.sh DIR amd64
```

## Done

2026-12-04. Release `podos-20261204-36fdae2` (run 47286592854, commit `36fdae2`) holds
`firecracker-1.18.0-linux-amd64.tar.gz` and `-arm64.tar.gz` (`firecracker`,
`jailer`), the source `firecracker-1.18.0.tar.xz` and a `BUILDINFO.txt` per
architecture. The jobs `firecracker` and `firecracker-check` of
`hypervisors.yml` passed on both hosts. The amd64 binaries are
`static-pie linked` and report `Firecracker v1.18.0` on the session host.
`scripts/verify-release.sh podos-20261204-36fdae2 --all --hypervisors` passed.

# T-025: virtiofs in every guest kernel target (GitHub #7)

**Source:** GitHub #7
**Category:** feature
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

PodUtils/podvm#739 (ask 3) asks which target is the kernel of a podvm guest
under KVM and under TCG, with virtio-blk, virtio-net, virtio-console,
vsock, and 9p or virtiofs. Only `pvm-guest` had virtiofs.

## Premise

Read the configs of release `podos-20261203-ac8389b` on 2026-12-03:
`pvm-guest` sets `VIRTIO_FS=y` (from `virt_pvm_full_guest.config`); the
`tcg-*` and `native-*` targets have every other driver but not virtiofs.

## Approach

Set `CONFIG_VIRTIO_FS=y` in `guest.config` (every guest and native target)
and require the file system `virtiofs` in the boot check (`init.c`).
GitHub #7 gives the table of the targets.

Applied on 2026-12-03: `tcg-riscv64` built with `VIRTIO_FS=y` and passed
the boot check on the session host. Left: the release.

## Prove

```sh
kernels/linux/build.sh tcg-riscv64 all   # the boot check needs virtiofs
```

## Done

2026-12-04. Release `podos-20261204-36fdae2` (run 47286592854, commit `36fdae2`): the
`TARGET-config` asset of `pvm-guest`, each `tcg-*`, `native-x86_64` and
`native-arm64` has `CONFIG_VIRTIO_FS=y`, and the boot check of each target
in `kernels.yml` (which requires the file system `virtiofs`) passed.
GitHub #7 holds the tag.

# T-026: A static LKL runner (GitHub #8)

**Source:** GitHub #8
**Category:** feature
**Milestone:** M1
**Priority:** P3
**Effort:** M
**Status:** open

## Problem

PodUtils/podcrates#296 (call C1120 of podcrates) gives the LKL runner of
PodUtils/podvm#729 (ask 3) to podos with LKL: a program that loads an
x86-64 ELF, rewrites its syscall sites to calls of `lkl_syscall`, and traps
the rest with seccomp. The runner of the kit is dynamic (glibc,
libcapstone.so.5); the owner's rule needs a static one.

## Premise

Read PodUtils/podvm#729 on 2026-12-03: podvm keeps LKL as a record only (no
processes: fork and execve give ENOSYS) and writes no runner. No project
asks to use a runner now.

## Approach

A static runner for musl that links the `liblkl.a` of podos (T-019) and a
static decoder, with a smoke test that runs a static program and compares
its output with a run on the host.

## Prove

```sh
kernels/lkl/runner/build.sh all   # a static runner runs a static program
```

## Start condition

A project of PodUtils asks to use the runner (a COORD issue to podos).

# T-027: PCI on tcg-loongarch64 and no 8250 IRQ probe in pvm-guest (PodUtils/podvm#747)

**Source:** PodUtils/podvm#747 (COORD-300 of podvm, to podos)
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

podvm's machine tier boots `tcg-loongarch64` from the device tree (QEMU
`-kernel`). The kernel has no `CONFIG_PCI_HOST_GENERIC`, so it finds no
PCI device: no network, no 9p, no balloon, no virtio console. Ask 2
(optional): `pvm-guest` has `CONFIG_SERIAL_8250_DETECT_IRQ=y`, which
writes to legacy UART ports while it probes.

## Premise

Read PodUtils/podvm#747 on 2026-12-03. The release
`podos-20261203-ac8389b` has `CONFIG_PCI=y`, `CONFIG_OF=y` and
`CONFIG_PCI_LOONGSON=y` in `tcg-loongarch64-config`, and no
`CONFIG_PCI_HOST_GENERIC`. Its `pvm-guest-config` has
`CONFIG_SERIAL_8250_DETECT_IRQ=y` (from `x86_64_defconfig`).

## Approach

Add `CONFIG_PCI_HOST_GENERIC=y` to
`kernels/linux/fragments/tcg-loongarch64.config`. Add
`# CONFIG_SERIAL_8250_DETECT_IRQ is not set` to
`kernels/linux/fragments/pvm-guest.config`. Extend the boot check of
`tcg-loongarch64` with a virtio-pci device that the guest must list in
`/sys/bus/pci/devices`. Answer with a COORD issue (to podvm) and ship in
the next release.

Done on 2026-12-04: `tcg-loongarch64` and `pvm-guest` built with `build.sh
TARGET all` on the session host; both boot checks passed. The
`tcg-loongarch64` config has `CONFIG_PCI_HOST_GENERIC=y` (with
`PCI_ECAM` and `PCI_HOST_COMMON`; no other fragment option was
necessary). Its console shows `pci-host-generic 20000000.pcie: PCI host
bridge to bus 0000:00` and `/init` printed `podos-boot: pci: 3 devices, 2
virtio`. The `pvm-guest` config has `# CONFIG_SERIAL_8250_DETECT_IRQ is
not set`.
Next: a release that holds both targets, then the COORD answer to
podvm.

## Prove

```sh
kernels/linux/build.sh tcg-loongarch64 && kernels/linux/boot/check.sh tcg-loongarch64
grep -x 'CONFIG_PCI_HOST_GENERIC=y' .work/linux/tcg-loongarch64/out/config
kernels/linux/build.sh pvm-guest && ! grep -q '^CONFIG_SERIAL_8250_DETECT_IRQ=y' .work/linux/pvm-guest/out/config
```

## Done

2026-12-04. Release `podos-20261204-36fdae2` (run 47286592854, commit `36fdae2`):
`tcg-loongarch64-config` has `CONFIG_PCI_HOST_GENERIC=y`, `pvm-guest-config`
has no `CONFIG_SERIAL_8250_DETECT_IRQ=y`, and the boot check of each target
passed in CI (on the session host: `pci-host-generic 20000000.pcie: PCI host
bridge to bus 0000:00`, `podos-boot: pci: 3 devices, 2 virtio`).
`scripts/verify-release.sh podos-20261204-36fdae2 --all --hypervisors` passed. GitHub #13
(COORD-008 to podvm) answers PodUtils/podvm#747.

# T-028: A manifest for each hypervisor asset

**Source:** T-023
**Category:** feature
**Milestone:** M3
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

The Approach of T-023 asks to publish Cloud Hypervisor with an
`artifact.json`. Each kernel target and LKL have a `TARGET-artifact.json`
(schema `podos-artifact-1`), but QEMU, its variants, Cloud Hypervisor and
Firecracker have only a `BUILDINFO.txt`. A consumer (`pod-services` of
podcrates, PodUtils/podos#8) must then parse asset names to find a binary.

## Premise

Read `SHA256SUMS` of release `podos-20261204-36fdae2` on 2026-12-04: no
`*-artifact.json` for a hypervisor; `cloud-hypervisor-ARCH-BUILDINFO.txt`
and `firecracker-ARCH-BUILDINFO.txt` exist. `kernels/linux/artifact.py`
writes the kernel manifests.

## Approach

Write one `NAME-artifact.json` per hypervisor and host architecture
(`qemu`, `qemu-pcache`, `qemu-pcid`, `cloud-hypervisor`, `firecracker`),
with the fields of `podos-artifact-1` that apply (`files` with `role`
`binary`, `data`, `source`, `buildinfo`; `linking` `static`). Generate them
in `hypervisors/release-assets.sh` or a small script beside
`kernels/linux/artifact.py`, and describe the roles in
`hypervisors/README.md`. Tell podcrates on GitHub #8.

Done on 2026-12-04: `hypervisors/artifact.py` writes the 9 manifests of
the assets of `podos-20261204-36fdae2` (qemu and qemu-pcid for amd64 and
arm64, qemu-pcache for amd64, cloud-hypervisor and firecracker for both).
A missing source asset exits 1, a directory with no build exits 1, a
wrong call exits 64. The publish job of `release.yml` runs it, and
`scripts/verify-release.sh --hypervisors` requires the 9 manifests.
Next: a release that holds them, then amend GitHub #8.

## Prove

```sh
hypervisors/artifact.py DIR TAG && python3 -m json.tool DIR/cloud-hypervisor-amd64-artifact.json
scripts/verify-release.sh TAG --hypervisors   # the manifests in SHA256SUMS
```

## Done

2026-12-04, release `podos-20261204-30d303b` (run 47324027902 of `release.yml`, commit `30d303b`). `hypervisors/artifact.py` wrote 12 manifests in the
publish job: `qemu`, `qemu-pcid`, `cloud-hypervisor`, `firecracker` and
`arm64emu-user` for amd64 and arm64, `qemu-pcache` for amd64, and `r64m`
for arm64. `scripts/verify-release.sh podos-20261204-30d303b --all --hypervisors`
passed (30 hypervisor assets of 30, the 12 manifests included), and
`sha256sum -c --ignore-missing SHA256SUMS` passed on the 12 manifests.
GitHub #16 (COORD-010) announces the new items of `podos-artifact-1` to
podcrates; GitHub #8 names the release.

# T-029: A static r64m for arm64 hosts (PodUtils/podvm#750)

**Source:** PodUtils/podvm#750 (COORD-303 of podvm, to podos), GitHub #14
**Category:** feature
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

PodUtils/podvm@T-2126 adds r64m (`y6ui3i/r64m`, Rust, MIT), a translator of x86-64
code on arm64 hosts, as a choice of its emulate and userns rungs in place
of `qemu-x86_64`. Emulators belong to podos (GitHub #5). podvm asks for a
static binary for an arm64 Linux host (musl, no `PT_INTERP`), its SHA-256
in `SHA256SUMS` of a podos release, and the upstream commit and the build
flags in the artifact JSON.

## Premise

Read PodUtils/podvm#750 on 2026-12-04. `y6ui3i/r64m`: MIT, default branch
`main` at `e81e6e350f2d2ae2f48ddd0bac1338e25331308a` (2026-12-04), tags
`v0.2.0-alpha.1` and `v0.1.0`. Not built or measured yet. podvm measured
2.32 times (a make build) and 2.51 times (`cc1 -O2`) the speed of
qemu-user on Graviton3 (its benchmark R093).

## Approach

Add a directory hypervisors/r64m as `hypervisors/cloud-hypervisor/` does: a pin of
a tag or commit, the pinned Rust toolchain, `aarch64-unknown-linux-musl`
built static (a cross build from x86_64, `--locked`), a static check (no
`PT_INTERP`, no `DT_NEEDED`), `--version` or a run of a small static
x86-64 program under it on an arm64 runner, and a manifest with the
upstream commit and the build flags (`hypervisors/artifact.py`). Build it
in `hypervisors.yml`; `release.yml` publishes it. Answer in a COORD issue
(to podvm) with the tag.

Done on 2026-12-04: `hypervisors/r64m/` pins the tag `v0.2.0-alpha.1`
(`d728705`; it holds R093, and `main` was 120 commits ahead) and Rust
1.97.1 of its `rust-toolchain.toml`. `build.sh arm64` gives a static
AArch64 `r64m` (no `PT_INTERP`, no `DT_NEEDED`) with `cargo --locked` and
the `Cargo.lock` of the tag. Under the static `qemu-aarch64` of
`podos-20261204-36fdae2` on the x86_64 session host
(`R64M_CHECK_EMULATOR`), `check.sh` ran the x86-64 `qemu-img` of that
release under r64m by the interpreter and by the JIT, with the output of
the arm64 `qemu-img`. `hypervisors/artifact.py` writes
`r64m-arm64-artifact.json` with `upstream`, `commit` and `build_flags`;
`hypervisors.yml` builds it and checks it on `ubuntu-24.04-arm`.
Next: a release that holds it, then answer GitHub #14.

## Prove

```sh
hypervisors/r64m/build.sh arm64 OUT && file OUT/r64m   # static, aarch64
scripts/verify-release.sh TAG --hypervisors           # r64m in SHA256SUMS
```

## Done

2026-12-04, release `podos-20261204-30d303b` (run 47324027902 of `release.yml`, commit `30d303b`). `scripts/verify-release.sh podos-20261204-30d303b --all --hypervisors`
passed (30 hypervisor assets of 30 in `SHA256SUMS`). The release holds
`r64m-0.2.0-alpha.1-linux-arm64.tar.gz` (SHA-256 `056128bf...`), its
source archive, `r64m-arm64-BUILDINFO.txt` and `r64m-arm64-artifact.json`
(commit `d728705`). `bin/r64m` has no `PT_INTERP` and no `DT_NEEDED`
(`readelf -lW`, `readelf -dW`). The jobs `r64m` and `r64m-check` of
`hypervisors.yml` passed in the run. GitHub #14 gives the assets to podvm.

# T-030: A static arm64emu-user for x86_64 and arm64 hosts (PodUtils/podvm#750)

**Source:** PodUtils/podvm#750 (COORD-303 of podvm, to podos), GitHub #14
**Category:** feature
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

podvm asks for static builds of arm64emu-user (`sylirre/arm64emu-user`,
C11, Apache-2.0, the program `arm64chroot`), an arm64 user-mode emulator
with its own containment of paths, for x86_64 and arm64 Linux hosts
(`make CC=... -static arm64chroot`). It is not a default of podvm; it
serves a host that denies both syscall user dispatch and user namespaces.

## Premise

Read PodUtils/podvm#750 on 2026-12-04. `sylirre/arm64emu-user`:
Apache-2.0, `main` at `90fe88ca71794d29eecddc4b8925d68b79a2c342`
(2026-10-14), the commit podvm measured (experiment 505), tags up to
`v1.6.0`. Not built here yet.

## Approach

Add a directory hypervisors/arm64emu-user: a pin of the commit, a static build with
the pinned clang and the musl sysroot of `kernels/lib.sh`
(`ensure_musl_sysroot`) for x86_64 and aarch64, a static check, a run of
`arm64chroot` on a small static aarch64 program on each host, and a
manifest with the commit and the flags. Build it in `hypervisors.yml`;
`release.yml` publishes it with its licence and source.

Done on 2026-12-04: `hypervisors/arm64emu-user/` pins `90fe88c` (version
`1.6.0-178-g90fe88c`, from `git describe`). `build.sh amd64` uses the
pinned clang with the musl sysroot and the compiler-rt of the LLVM release
(`-mcx16` for the 16-byte atomics); `build.sh arm64` uses `zig cc`, because
the LLVM release has no compiler-rt for aarch64. Both binaries are static.
On the x86_64 session host `check.sh DIR amd64` passed: `arm64chroot` ran
the arm64 `qemu-img` of `podos-20261204-36fdae2` by the interpreter and by
the JIT with the output of the amd64 `qemu-img`. The arm64 build ran
`qemu-img --version` under the static `qemu-aarch64` of that release.
`artifact.py` writes `arm64emu-user-ARCH-artifact.json`; `hypervisors.yml`
builds both and checks each on its host. The arm64 build now uses the
pinned clang with the musl sysroot and a compiler-rt built from
llvm-project, not `zig cc` (T-031).
Next: a release that holds it, then answer GitHub #14.

## Prove

```sh
hypervisors/arm64emu-user/build.sh amd64 OUT && file OUT/arm64chroot   # static
scripts/verify-release.sh TAG --hypervisors                            # in SHA256SUMS
```

## Done

2026-12-04, release `podos-20261204-30d303b` (run 47324027902 of `release.yml`, commit `30d303b`). `scripts/verify-release.sh podos-20261204-30d303b --all --hypervisors`
passed. The release holds `arm64emu-user-1.6.0-178-g90fe88c-linux-amd64.tar.gz`
(SHA-256 `8f2f8ad9...`) and `...-linux-arm64.tar.gz` (SHA-256
`96eff0ba...`), the source archive, a BUILDINFO and a manifest for each
architecture. `bin/arm64chroot` has no `PT_INTERP` and no `DT_NEEDED`. The
arm64 BUILDINFO names the pinned clang 22.1.8 (`ca7933e`) and the built
compiler-rt (T-031). The jobs `arm64emu-user` and `arm64emu-user-check` of
`hypervisors.yml` passed in the run. GitHub #14 gives the assets to podvm.

# T-031: The pinned LLVM cannot link a static aarch64 musl C program

**Source:** T-030
**Category:** defect
**Milestone:** M1
**Priority:** P3
**Effort:** S
**Status:** done

## Problem

The LLVM release of `kernels/toolchain.env` has the compiler-rt builtins
and `clang_rt.crtbegin.o` and `crtend.o` only for x86_64. A static link of
an aarch64 musl C program with the pinned clang and the sysroot of
`ensure_musl_sysroot` fails ("cannot open crtbeginT.o", "-lgcc"). So the
arm64 build of arm64emu-user (T-030) uses `zig cc` with the musl and
compiler-rt of Zig, not the one toolchain of the Approach of T-030.

## Premise

On 2026-12-04 the directory `lib/clang/22/lib/` of the pinned LLVM in the
session cache held only `x86_64-unknown-linux-gnu`. The amd64 build of
arm64emu-user links with the pinned clang, the musl sysroot and those
builtins.

## Approach

Add a helper to `kernels/lib.sh` that builds the compiler-rt builtins and
the crt objects for aarch64 from llvm-project at the pinned LLVM version
(a git fetch of `compiler-rt` only) with the pinned clang, once per cache.
Then build arm64emu-user for arm64 with clang and the musl sysroot, and
drop `zig cc` from its recipe.

## Prove

```sh
hypervisors/arm64emu-user/build.sh arm64 OUT   # clang, not zig cc (BUILDINFO.txt)
hypervisors/arm64emu-user/check.sh OUT arm64   # on an arm64 host
```

## Done

2026-12-04, commit fd0dde3. `kernels/toolchain.env` pins `LLVM_COMMIT`
`ca7933e`, the commit of the tag `llvmorg-22.1.8` (`clang --version`
prints it). `ensure_compiler_rt DIR ARCH` (`kernels/lib.sh`) makes a clang
resource directory `DIR/clang-rt-ARCH`. For arm64 it fetches the tag by a
sparse git fetch (about 31 MB), checks the commit, and builds
`compiler-rt/lib/builtins` with the crt objects for
`aarch64-unknown-linux-musl` with cmake and ninja, the pinned clang and
the aarch64 musl sysroot (`-ffile-prefix-map` for the source and build
paths). For amd64 it copies the compiler-rt of the LLVM release. A stamp
holds the inputs. `hypervisors/arm64emu-user/build.sh` uses it for both
architectures; `zig cc` is no longer used. `hypervisors.yml` installs
`cmake` and `ninja-build` for the arm64 build.

Evidence on the x86_64 session host:

- `build.sh arm64 OUT`: BUILDINFO `CC='LLVM/bin/clang
  --target=aarch64-linux-musl --sysroot=SYSROOT -resource-dir RESOURCE'`,
  `LDFLAGS='-static -s -fuse-ld=lld -rtlib=compiler-rt -unwindlib=none'`,
  and the SHA-256 of the three compiler-rt files. `file` shows "ARM
  aarch64, statically linked, stripped"; `llvm-readelf -l` shows no INTERP.
- Two builds, the second with a new fetch and build of compiler-rt, gave
  the same SHA256SUMS (`linux-arm64.tar.gz` `96eff0ba...`).
- Under the static `qemu-aarch64` of `podos-20261204-36fdae2`,
  `arm64chroot --version` printed `Version: 1.6.0`, and the workload of
  `hypervisors/guest.sh` with the arm64 `qemu-img` in a root directory
  gave the output of the amd64 `qemu-img`, by the interpreter and by the
  JIT (`-j`).
- `build.sh amd64` gave the same `linux-amd64.tar.gz` as before
  (`8f2f8ad9...`), and `check.sh OUT amd64` passed.
- `sh scripts/check.sh all` passed.

# T-032: FIFO and socket nodes on kw9p (GitHub #18)

**Source:** PodUtils/podvm#763 (COORD-311 of podvm, to podos), GitHub #18
**Category:** defect
**Milestone:** M1
**Priority:** P3
**Effort:** M
**Status:** open

## Problem

podvm (COORD-311): "In the unkernel tier, `mkfifo` in `/tmp` on the 9p
root fails (`make: jobserver mkfifo: /tmp/GMfifoNNN: Not supported`).
make falls back, but a program that needs a FIFO on the root fails."

## Premise

Read: `js/core/9p.ts` of the pinned upstream (`f06079e`, with the podos
patches) answers each `Tmknod` with `EOPNOTSUPP`. The `Fs` interface of
`js/core/fs.ts` has regular files, directories and symbolic links only.
Measured on 2026-12-04 with `unkernel.wasm` and `debian.erofs` of release
`podos-20261204-30d303b`, Node 24.22.3 and the pinned `js/cli.ts`: the
standard boot mounts a tmpfs on `/tmp`, and `mkfifo /tmp/f` passes;
`mkfifo` on a kw9p share fails with "Operation not supported". podvm runs
the JS host of the npm package, not the patched host of podos, so a
podos patch does not reach podvm's tier. Not measured: the cost of FIFO
nodes in the 9p server.

## Approach

GitHub #18 gives podvm the remedy of its side: a tmpfs on `/tmp` when the
root is on 9p. If podvm needs FIFO or socket nodes outside `/tmp`, patch
`js/core/9p.ts`: keep each node of `Tmknod` (`S_IFIFO`, `S_IFSOCK`) in a
table of the server by path, with its mode, owner and times; report it in
`Twalk`, `Tgetattr` and `Treaddir`; move it on `Trenameat` and remove it
on `Tunlinkat`. The guest kernel makes the pipe or the socket itself
(`init_special_inode`). Add the patch with the next number in
`kernels/unkernel/patches/unkernel/` and a reproducer row, and agree with
podvm on how it gets the patched host.

## Prove

```sh
node js/cli.ts --kernel unkernel.wasm --distro debian.erofs --user root \
  --mount DIR:/mnt/share --input 'mkfifo /mnt/share/f && echo FIFO-9P-OK; poweroff -f'
```

The patched host prints `FIFO-9P-OK`; the host of the pin prints
"Operation not supported".

## Start condition

podvm names a program that needs a FIFO or a socket on kw9p outside
`/tmp` on GitHub #18.

# T-033: bpf(2) and cgroup BPF in the TCG and UML guest kernels

**Source:** the study of `eunomia-bpf/ebpfos` (`docs/research/ebpfos.md`)
**Category:** feature
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** done

## Problem

`tcg-arm64`, `tcg-riscv64`, `tcg-loongarch64`, `tcg-ppc64le`,
`tcg-s390x`, `uml`, `uml-smp` and `uml-smp-bbr3` have no
`CONFIG_BPF_SYSCALL` and no `CONFIG_CGROUP_BPF`. Rootful runc cannot set
the device rules of a cgroup v2 container, so `runc run` and `docker run`
fail in the `agent-box` image on these rungs. `PodUtils/podvm#716`
expects Docker to run inside a podvm machine on hosts with no KVM.

## Premise

Read: the released `*-config` files of `podos-20261204-30d303b`
(`BPF_SYSCALL` is not set on `uml` and `tcg-*`; set on `native-*`,
`pvm-guest` and `pvm-host`). Measured (`docs/research/ebpfos.md`, M3, M5,
M9): runc fails with ENOSYS from `bpf_prog_query(BPF_CGROUP_DEVICE)` on
`uml` and `tcg-arm64`, and works on `native-x86_64`; a `uml` build with
the two options runs runc, stays static, and grows by 1,143,664 bytes
(+9.3 %). Not measured: a full `docker run` under systemd; the size and
boot time on `tcg-*`.

## Approach

Add `CONFIG_BPF_SYSCALL=y` and `CONFIG_CGROUP_BPF=y` to the fragments of
the `tcg-*` and UML targets, and `CONFIG_BPF_JIT=y` to each
`tcg-ARCH.config` (UML has no JIT). Add a boot check in
`kernels/linux/boot/init.c`: `bpf(BPF_PROG_QUERY)` on the root cgroup
with `BPF_CGROUP_DEVICE` does not give ENOSYS. Tell podvm on GitHub #2.

## Prove

```sh
kernels/linux/build.sh uml all
kernels/linux/build.sh tcg-arm64 all
```

The boot check passes, and `grep -E '^CONFIG_(BPF_SYSCALL|CGROUP_BPF)=y'`
gives two lines in each config. In the `agent-box` image,
`runc --root /run/runc run probe1` prints `RUNC-OK` on both targets.

## Done

2026-12-05, commit `ae5726b`. `guest.config` (the `tcg-*`, `pvm-guest` and
`native-*` targets) and `uml.config` set `BPF_SYSCALL` and `CGROUP_BPF`;
`guest.config` also sets `BPF_JIT` and `BPF_JIT_ALWAYS_ON`. The boot check
(`kernels/linux/boot/init.c`) calls `bpf(BPF_PROG_QUERY)` with
`BPF_CGROUP_DEVICE` on the root cgroup. `kernels/linux/build.sh TARGET all`
passed on the session host for each of the 12 targets (`PODOS-BOOT-OK`;
the `.deb` targets after `apt-get install debhelper rsync`). Not run: a
full `docker run` in the `agent-box` image on these kernels.

# T-034: The BPF JIT, always on, in the host kernels

**Source:** the study of `eunomia-bpf/ebpfos` (`docs/research/ebpfos.md`)
**Category:** feature
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

`native-x86_64` and `pvm-host` have no BPF JIT. Each BPF program of
systemd, runc and Docker on a podos host runs in the interpreter, which
is slower and is a known Spectre v2 gadget. No target sets
`CONFIG_BPF_JIT_ALWAYS_ON`.

## Premise

Read: the released configs (`BPF_JIT` is not set on `native-x86_64` and
`pvm-host`; set on `native-arm64` and `pvm-guest`); `kernel/bpf/Kconfig`
(`BPF_JIT` has no default). Measured (`docs/research/ebpfos.md`, M4):
`/proc/sys/net/core/bpf_jit_enable` is absent on `native-x86_64`. Not
measured: the change of speed and size.

## Approach

Add `CONFIG_BPF_JIT=y` and `CONFIG_BPF_JIT_ALWAYS_ON=y` to the host
fragment (`native-*`, `pvm-host`). The fragment check then holds them.
Add a boot check: `/proc/sys/net/core/bpf_jit_enable` reads `1`.

## Prove

```sh
kernels/linux/build.sh native-x86_64 all
kernels/linux/build.sh pvm-host all
```

`grep -E '^CONFIG_BPF_JIT(_ALWAYS_ON)?=y'` gives two lines in each config,
and the boot check passes.

## Done

2026-12-05, commit `ae5726b`. `host.config` and `guest.config` set `BPF_JIT` and
`BPF_JIT_ALWAYS_ON`. The boot check needs `bpf_jit_enable` 1 on each
target but UML. `kernels/linux/build.sh native-x86_64 all`,
`pvm-host all` and `native-arm64 all` passed on the session host
(`PODOS-BOOT-OK`, the `.deb` packages built).

# T-035: BTF in the kernels

**Source:** the study of `eunomia-bpf/ebpfos` (`docs/research/ebpfos.md`)
**Category:** feature
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** done

## Problem

No podos kernel has BTF (`/sys/kernel/btf/vmlinux`). CO-RE tools, BPF
LSM, struct_ops and sched_ext cannot run on a podos host. `docs/design.md`
says "no debug info", and BTF needs DWARF at build time.

## Premise

Read: `docs/design.md`; the released configs (no `DEBUG_INFO_BTF` on any
target); `SCHED_CLASS_EXT` depends on `BPF_SYSCALL`, `BPF_JIT` and
`DEBUG_INFO_BTF`. Measured (`docs/research/ebpfos.md`, M4): no
`/sys/kernel/btf` on `native-x86_64`. Not measured: the build time, the
size, and whether two builds give the same bytes with a pinned `pahole`.

## Approach

Pin `pahole` by commit and build it static, or take the `dwarves` package
of the pinned Debian snapshot by SHA-256, whichever gives the same bytes
in two builds. Set `CONFIG_DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT=y` and
`CONFIG_DEBUG_INFO_BTF=y` on each target that can carry BTF, and keep the
DWARF out of each shipped file. On BTF, add `CONFIG_SCHED_CLASS_EXT=y` and
`CONFIG_BPF_LSM=y` with `bpf` in the default `CONFIG_LSM` list. Add a boot
check: `/sys/kernel/btf/vmlinux` exists. T-034 and T-033 come first.

## Decision

The owner ruled on Q3 (2026-12-05, `docs/decisions.md`): the kernels carry
BTF. A missing kernel feature that a consumer needs is a defect of podos.

## Prove

```sh
kernels/linux/build.sh native-x86_64 all   # on two hosts: the same SHA256SUMS
```

On the booted kernel, `bpftool btf dump file /sys/kernel/btf/vmlinux format c | head`
works.

## Done

2026-12-05, commit `ecb93b3`. `kernels/linux/fragments/btf.config` (each
Linux target) sets `DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT` and
`DEBUG_INFO_BTF`; `bpf-ext.config` (each target but `uml*`) sets
`SCHED_CLASS_EXT` and `BPF_LSM` with securityfs, kprobes and BPF events.
`kernels/toolchain.env` pins pahole 1.32 by SHA-256; `kernels/lib.sh`
builds it with the patch of `kernels/patches/pahole/` (pahole 1.32 has no parameter
registers for PPC64 and RISC-V and drops most functions from their BTF).
`build.sh` strips the DWARF from each shipped ELF file, ships no `-dbg`
package, maps the source and build directories in the DWARF to fixed
names (else the build ID of `vmlinux` depends on the build path), and
links `vmlinux` again when pahole changes. The boot check needs
`/sys/kernel/btf/vmlinux` on each target, and `/sys/kernel/sched_ext` and
`bpf` in `/sys/kernel/security/lsm` on each target but UML. The kfunc
sets of BBR and sched_ext register only with valid BTF, so the BBR and
sched_ext checks also prove the BTF. `kernels/linux/build.sh TARGET all`
passed on the session host for each of the 12 targets. Two builds of
`tcg-arm64` and of `native-x86_64` at two work directories gave the same
`SHA256SUMS` (but `BUILDINFO.txt`). On `tcg-loongarch64`, pahole leaves out the conntrack kfuncs
`bpf_skb_ct_lookup` and `bpf_skb_ct_alloc` (a parameter is not in its ABI
register); `resolve_btfids` warns. On `uml*`, `resolve_btfids` warns that the x86
syscall wrappers `__x64_sys_exit` and `__x64_sys_exit_group` of a BTF id
list are absent: UML has no such wrappers. Not run: `bpftool` on a booted kernel,
a build on a second host.

# T-036: A second study of ebpfos

**Source:** the study of `eunomia-bpf/ebpfos` (`docs/research/ebpfos.md`)
**Category:** research
**Milestone:** M3
**Priority:** P3
**Effort:** S
**Status:** open

## Problem

`eunomia-bpf/ebpfos` (per-scope, live-replaceable kernel code compiled to
eBPF) has no use in podos or a sibling today. A later session must not
repeat the study without new facts.

## Premise

Read: ebpfos `cd377b6`, the kernel fork `c6426300`, release `v0.1.0`
(`docs/research/ebpfos.md`): x86-64 only, Linux 7.1.8, verifier checks
switched off, not an isolation boundary, a toolchain with no pins,
GPL-2.0-only, a pre-release. Measured (M6 to M8): its image boots under
the podos QEMU with TCG, 1.39 times slower to the prompt than its native
build. Not measured: the `hello` example under KVM, a build from source.

## Approach

When the start condition holds, study again from section 2 of
`docs/research/ebpfos.md` ("What would have to change").

## Prove

```sh
curl -qfsS "https://forge.web.pkgforge.dev/github/repos/eunomia-bpf/ebpfos-linux/branches?n=$RANDOM"
```

The list holds a branch for Linux 7.3 or later, or a sibling names its
need on a COORD issue.

## Start condition

One of: a sibling asks for per-scope kernel code inside a VM guest;
ebpfos moves to Linux 7.3 or later or supports arm64; ebpfos restores
its verifier checks and pins its toolchain.

# T-037: The system clock from the RTC in the tcg-* guests

**Source:** the study of `eunomia-bpf/ebpfos` (`docs/research/ebpfos.md`)
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

`tcg-arm64`, `tcg-riscv64` and `tcg-loongarch64` have an RTC driver but
no `CONFIG_RTC_HCTOSYS`, so the kernel does not read the RTC at boot. The
guest clock starts at 1970: TLS checks and the timestamps of `make` and
`git` go wrong.

## Premise

Read: the released configs (`RTC_HCTOSYS` is set on `native-arm64` only);
the `agent-box` package list holds no time-sync package. Measured
(`docs/research/ebpfos.md`, M5): runc logs `1970-01-01T00:00:02Z` on
`tcg-arm64`. Not measured: the clock of `tcg-ppc64le` and `tcg-s390x`,
and whether systemd moves it.

## Approach

Add `CONFIG_RTC_HCTOSYS=y` and `CONFIG_RTC_HCTOSYS_DEVICE="rtc0"` to
`tcg-arm64.config`, `tcg-riscv64.config` and `tcg-loongarch64.config`.
Add a boot check: the year of `time()` is not 1970. Check `tcg-ppc64le`
and `tcg-s390x` with the same boot check.

## Prove

```sh
kernels/linux/build.sh tcg-arm64 all   # the boot check passes: the year is not 1970
```

## Done

2026-12-05, commit `ae5726b`. `tcg-arm64.config` and `tcg-riscv64.config` set
`RTC_HCTOSYS`. The boot check needs a clock after 1970 on each target.
`kernels/linux/build.sh TARGET all` passed for `tcg-arm64`,
`tcg-riscv64`, `tcg-ppc64le` and `tcg-s390x` (the last two read the clock
in arch code) and for each other target. `tcg-loongarch64` skips the
check (`/no-rtc`): with `RTC_HCTOSYS` the driver cannot read the RTC, and
a kernel patch that turns the counter on hangs the guest. T-039 holds the
fix.

# T-038: The operator items of the host image layer (GitHub #3)

**Source:** GitHub #3 (COORD-002 to podinit, question 3)
**Category:** feature
**Milestone:** M2
**Priority:** P3
**Effort:** M
**Status:** open

## Problem

The design of the `host` image named its layer as operator tools,
podssh, podnode, `~/AGENTS.md`, the `pod` sudoers rules and the host
tuning units. The layer holds `podssh` only. GitHub #3 asks podinit
whether `adopt` installs the other items or the image must carry them.

## Premise

Read on 2026-12-05: `images/hooks/customize.sh` (case `host`) installs
`podssh` and writes `/etc/podos-image`; `images/layers/host.list` lists
no package; `images/tools/trustcheck.py` refuses those items in
`agent-box`. `docs/design.md` states that the layer holds `podssh` only.
Not measured: what podinit `adopt` installs.

## Approach

When podinit answers question 3 on GitHub #3: if the image must carry
them, add a pinned `podnode`, the `pod` user with its sudoers rules and
the host tuning units to the `host` layer, keep each out of `agent-box`
(`trustcheck.py`), and update `docs/design.md` and `images/README.md`.

## Prove

```sh
sudo images/build.sh host amd64
python3 -I images/tools/trustcheck.py ROOT   # agent-box still passes
```

The `host` root holds each item (`podnode --version`, the `pod` sudoers
file).

## Start condition

podinit answers question 3 on GitHub #3.

# T-039: The clock of tcg-loongarch64 from the ls7a RTC of QEMU

**Source:** T-037 (the boot check of `tcg-loongarch64`)
**Category:** defect
**Milestone:** M1
**Priority:** P3
**Effort:** M
**Status:** done

## Problem

`tcg-loongarch64` starts with the clock at 1970. With `RTC_HCTOSYS` the
kernel logs "hctosys: unable to read the hardware clock": the
`rtc-loongson` driver reads the TOY counter only when it is on, and only
firmware turns it on. A kernel patch that turns it on at probe hangs the
guest: an interrupt storm, `rcu_sched self-detected stall` in
`handle_softirqs`.

## Premise

Read: `drivers/rtc/rtc-loongson.c` of Linux 7.3.7 (`read_time` returns
-EINVAL while `TOY_ENABLE` and `OSC_ENABLE` are off; `set_time` turns them
on); `hw/rtc/ls7a_rtc.c` of QEMU 11.1.3 (`ls7a_toy_start` arms the three
match timers from `toymatch`, which is 0 after reset, so they expire at
once; `toy_timer_cb` calls `qemu_irq_raise`; the file has no
`qemu_irq_lower`). Measured on 2026-12-05: the patch below gives the
stall about 0.2 s into the boot; without it the clock check reads 1970.
Not measured: a board with firmware.

## Approach

1. A QEMU patch of `hw/rtc/ls7a_rtc.c` in `hypervisors/qemu/`: lower the
   interrupt when the guest writes a match register or turns the counter
   off, and arm a match timer only for a match value that is not 0.
2. A kernel patch `linux-7.3.7/0006` for `tcg-loongarch64`: in
   `loongson_rtc_probe`, before `devm_rtc_register_device`, call
   `loongson_rtc_set_enabled` when `loongson_rtc_get_enabled` is false.
3. After a release holds the patched QEMU, move
   `kernels/linux/boot/qemu.env` to it, set `RTC_HCTOSYS` in
   `tcg-loongarch64.config`, and remove `no_rtc` from
   `kernels/linux/boot/check.sh`.

## Prove

```sh
kernels/linux/build.sh tcg-loongarch64 all   # PODOS-BOOT-OK with the clock check
```

## Done

2026-12-05. Step 1: the patch of `hypervisors/qemu/patches/` (`PKG_BASE_PATCHES` in
`hypervisors/qemu/pin.env`, applied before the patches of a variant) arms
a match timer only for a match value that is not 0, lowers the IRQ when
the guest writes a match register or stops a counter, and maps an
unimplemented device on the PM block of the LS7A, 0x100 below the RTC: the
driver reads `PM1_EN` there in `loongson_rtc_read_alarm`, and without the
map the read gives an address error. Measured on the session host: a
dynamic `qemu-system-loongarch64` of the pinned tarball with this patch,
in place of the released emulator, booted `tcg-loongarch64` with kernel
patch `0006`, `RTC_HCTOSYS` and the clock check (`PODOS-BOOT-OK`, "setting
system clock to 2026-12-05T07:35:50 UTC"). Not run: the static build
(`hypervisors/qemu/build.sh` needs docker). Release
`podos-20261205-1ba8863` holds the static QEMU with this patch. Steps 2
and 3: `tcg-loongarch64` applies kernel patch `0006` and sets
`RTC_HCTOSYS`, `kernels/linux/boot/qemu.env` names that release, and the
boot check of `tcg-loongarch64` checks the clock. Measured on the session
host with the released emulator: `kernels/linux/build.sh tcg-loongarch64
all` gave `PODOS-BOOT-OK` and "setting system clock to 2026-12-05T10:18:19
UTC".

# T-040: Static host tools in the linux-headers packages

**Source:** the comparison of release `podos-20261205-1ba8863` with a local build of `native-x86_64`
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** done

## Problem

The `linux-headers-*` package of each kernel target holds host programs
of the kernel build: fixdep, modpost, kallsyms, sorttable, asn1_compiler,
tracepoint-update, objtool and resolve_btfids. They are dynamic programs
(`PT_INTERP` `/lib64/ld-linux-x86-64.so.2`) linked against the libc and
the C runtime objects of the build host. This breaks the rule that each
shipped program is static. The package is also not the same on two
hosts: the bzImage and the linux-image package of CI and of the session
host are the same, the headers package is not.

## Premise

Measured on 2026-12-05: `linux-headers-7.3.7-podos_7.3.7-podos-1_amd64.deb`
of the release has sha256 `dda08b6d...`, the local build `8698c6e6...`.
The eight programs above differ. Their `.comment` sections name GCC
14.2.0 (CI runner) and GCC 13.3.0 (session host): the C runtime objects
of the host toolchain. The ninth difference,
`arch/x86/include/generated/asm/cpufeaturemasks.h`, came from the walk
order of an awk array; kernel patch `0007` (`pvm-730/0003`) fixes it.

## Approach

1. Build the host programs with the pinned LLVM and a pinned static musl
   sysroot: `HOSTCC`, `HOSTLD` and `HOSTLDFLAGS=-static` in `make_k` of
   `kernels/linux/build.sh`.
2. objtool and resolve_btfids need libelf and zlib: build them static
   into that sysroot from pinned tarballs (`kernels/toolchain.env`), as
   `ensure_pahole` does for pahole.
3. Make `scripts/check.sh` fail when a program in a built headers package
   has `PT_INTERP` or `DT_NEEDED`.

## Prove

```sh
kernels/linux/build.sh native-x86_64 all
# each ELF program in the headers package: no PT_INTERP, no DT_NEEDED;
# the package of CI and of a local build have the same sha256
```

## Done

Partial, 2026-12-05. Kernel patch `0008` (`pvm-730/0004`) makes
`install-extmod-build` rebuild every host program of the headers package,
objtool and resolve_btfids too, with `EXTMOD_HOSTCC`. `kernels/linux/build.sh`
sets it to `host_cc` of `kernels/lib.sh`: the pinned clang with the musl
sysroot plus static zlib and libelf (`ensure_host_sysroot`), for the
architecture of the target, not of the build host. The deb step fails
when an ELF file of the headers package is not static. Measured on the
session host: `kernels/linux/build.sh native-x86_64 all` passed, the 8
programs pass `scripts/check-static.sh`, and the bzImage and the image
package keep their sha256 (`65f204bf...`, `ccd67d8b...`).

2026-12-08: the `native-arm64` cross build stopped in `binary-headers`
with `.extmod-tools/tools/bpf/resolve_btfids/libbpf/staticobjs//fixdep:
Exec format error` (also CI run 47983435195). The tools build runs its
own fixdep, and `EXTMOD_HOSTCC` built it for the target. Patch `0008`
(`pvm-730/0004`) now gives the tools build a wrapper as HOSTCC: it
builds `fixdep.c` and `fixdep-in.o` with the HOSTCC of kbuild (for the
build host; this fixdep is not in the package) and all else with
`EXTMOD_HOSTCC`. `HOSTARCH=$SRCARCH` gives the uapi headers of the
target to objtool and resolve_btfids. Measured on the session host:

* `kernels/linux/build.sh pvm-host all` passed (boot check, `kvm-pvm.ko`
  loaded). `scripts/check-static.sh` passed on 9 programs:
  mdp, modpost, tracepoint-update, sorttable, kallsyms, asn1_compiler,
  fixdep, objtool and resolve_btfids.
  `linux-headers-7.3.6-podos-pvm_7.3.6-podos-pvm-1_amd64.deb`: sha256
  `e01d90ddf41e3bbedd6443735627eda27f5b80ee2d6601737f01372c5836cece`.
* `kernels/linux/build.sh native-arm64 all` from an empty build tree
  passed. `scripts/check-static.sh` passed on 7 aarch64 programs (the
  list above without mdp and objtool; arm64 has no objtool).
  `linux-headers-7.3.7-podos_7.3.7-podos-1_arm64.deb`: sha256
  `9bd3b786f983af383c0263a7413e73fadd4692c7f5654882c07eee7ae62cf899`.
  An earlier build of the same tree on the same host gave the same
  sha256 for the headers package and for `Image` (`cac52000...`).

Remains: compare the headers packages of the next release (CI) with
these local builds of `native-x86_64`, `native-arm64` and `pvm-host`.

Release `podos-20261208-766fa28` (`release.yml` run 48057252993, main at `766fa28`; `scripts/verify-release.sh podos-20261208-766fa28 --all --hypervisors` exit 0, 228 files match, the signature holds): `scripts/check-static.sh` passed on each ELF program of the released headers packages of `native-x86_64` (8), `native-arm64` (7) and `pvm-host` (9). The released headers packages differ from the local builds: `native-arm64` `603896df...` (local `9bd3b786...`), `pvm-host` `889e9136...` (local `e01d90dd...`); `native-x86_64` `928cbe13...`. The static part is proven. The same bytes on two hosts remain.

2026-12-08, the cause of the difference. The released `native-x86_64`
headers package and a local build of `main` (the kernel inputs of
`native-x86_64` are the same as at `766fa28`) differ only in
`tools/objtool/objtool` and `tools/bpf/resolve_btfids/resolve_btfids`,
and in `DEBIAN/md5sums`, which follows from them. The file list, the
modes, the times, the other 7622 files and the linux-image package
(`7e426a52...`) are the same. The `assert()` calls of libelf hold
`__FILE__`, the absolute path of the libelf build directory of
`ensure_host_sysroot` (CI:
`/home/runner/work/_temp/linux/tools/sysroot-host-amd64.tmp.build/eu/libelf/elf_begin.c`).
Each program that links libelf holds 8 such strings, and their length
changes the layout of the string sections. The released `pvm-host`
(objtool, resolve_btfids) and `native-arm64` (resolve_btfids) packages
hold the same CI paths. The fix: `ensure_host_sysroot` builds zlib and
libelf with `-ffile-prefix-map=BUILD=/build` and
`-ffile-prefix-map=TOOLS=/podos/tools` (stamp `recipe 2`, so each host
builds the sysroot again). Measured on the session host:

* `kernels/linux/build.sh native-x86_64 dist` after the fix, and then
  `kernels/linux/build.sh native-x86_64 all` from empty `src`, `build`,
  `tools` and `out` directories, give the same sums: headers package
  `b227c54260ca591615111b11e4f12b17ea4d008cba085b57e318923ec2afbcd3`,
  linux-image package `7e426a52...` (the same as the release), bzImage
  `afe844ac...`. No path of the build host is in an ELF program of the
  package.
* `ensure_host_sysroot` in a second tools directory at another path gives
  the same `libelf.a` (`29218af6...`) and `libz.a` (`d3698770...`).

Remains: the next release. The lead runs, for each of `native-x86_64`,
`native-arm64` and `pvm-host`, `kernels/linux/build.sh TARGET all` from
the release commit and compares the sha256 of the local
`linux-headers-*.deb` with the sha256 of the asset of the same name in
the `SHA256SUMS` of the release. For `native-x86_64` from a tree with
the kernel inputs of `main` at this fix, the expected sum is
`b227c542...` above. If the sums differ, unpack both packages
(`dpkg-deb -R`), compare the sha256 list of each file, and run
`strings -a` on each differing ELF program.

Release `podos-20261208-22f8048` (`release.yml` run 48118087158, main at `22f8048`; `scripts/verify-release.sh podos-20261208-22f8048 --all --hypervisors` exit 0: the signature holds, 252 files match, the rungs agree, 30 of 30 hypervisor assets): the CI headers packages have the same sums as in `podos-20261208-766fa28` (`928cbe13...`, `603896df...`, `889e9136...`), so two CI runs agree. The libelf path fix (`87a04bf`) is not in this release; the next release must give `b227c542...` for `native-x86_64` to match a local build.

Release `podos-20261209-ab843ee` (`release.yml` run 48211170396, main at `ab843ee`; `scripts/verify-release.sh podos-20261209-ab843ee --all --hypervisors` exit 0: the signature holds, 252 files match, the rungs of each image agree, `sets.py` 0 faults): the `native-x86_64` headers package of CI has sha256 `b227c54260ca591615111b11e4f12b17ea4d008cba085b57e318923ec2afbcd3`, the same as the local build after the libelf path fix: CI and a local host give the same bytes. `native-arm64` `369959a8...` and `pvm-host` `b8929a3e...` are the reference sums for the next comparison. Each host program of the packages is static.

# T-041: The EROFS Zstd decoder in the UML and guest kernels (GitHub #24)

**Source:** GitHub #24 (Azathothas)
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

The published `uml-smp-bbr3-linux` of `podos-20261205-1ba8863` cannot
mount the published `alpine.erofs` of the same release. The kernel logs
`erofs (device ubda): algorithm 3 isn't enabled on this kernel`, and
`mount -t erofs` fails with `Operation not supported`. Algorithm 3 is
EROFS Zstd. The issue asks: enable the decoder where the release declares
the pair, and measure the cost in size and boot time; or publish a
compatible image and declare the old pair unsupported. Do not substitute
a different image and call the pair passing. Add a bounded release check
that mounts the actual published compressed image, reads `/etc/os-release`
and runs a command from it. Keep the LZ4 path as a control. Add an
incompatible negative fixture with a named diagnostic and no leaked UML
process. An entry in `/proc/filesystems` does not prove a decoder. Record
the compression of each image and the decoders of each kernel per tuple
(T-044).

## Premise

Measured on 2026-12-08 in the configs of `podos-20261205-1ba8863`:
`EROFS_FS_ZIP=y` and `EROFS_FS_ZIP_ZSTD` not set on all 11 targets with
EROFS (`native-*`, `pvm-guest`, `tcg-*`, `uml*`). `EROFS_FS_ZIP_LZMA=y` on
`native-*`, `pvm-guest` and `uml*`, not set on `tcg-*`.
`EROFS_FS_ZIP_DEFLATE` is not set on any target. `pvm-host` has no EROFS
(T-047). `kernels/linux/fragments/guest.config` and
`kernels/linux/fragments/uml.config` set only `EROFS_FS` and
`EROFS_FS_ZIP`. The images of the release use two algorithms:
`images/build.sh` makes `IMAGE-ARCH.erofs` with `-zlz4hc`; the unkernel
distro images (`alpine.erofs`, `debian.erofs`, made by
`pithings/unkernel:guest/lib/image.sh` at the pin of
`kernels/unkernel/pin.env`) use `KW_EROFS_COMPRESS=zstd,level=15`.
`images/boot/check.sh` boots UML from the ext4 image, and
`kernels/linux/boot/init.c` only reads `/proc/filesystems`: no release
check mounts an erofs image on a Linux target. Not measured: the size and
boot cost of the decoder, and the runtime result on targets other than
`uml-smp-bbr3`.

## Approach

1. Set `CONFIG_EROFS_FS_ZIP_ZSTD=y` in `guest.config` and `uml.config`
   (`check_config` of `kernels/linux/build.sh` then locks it). Set
   `EROFS_FS_ZIP_LZMA=y` on `tcg-*` too, so each EROFS target decodes
   LZ4, LZMA and Zstd. Leave DEFLATE off: no published image uses it.
2. Record the bzImage and UML size before and after in BUILDINFO.
3. Add a mount check for UML: an initramfs `/init` mounts the published
   `alpine.erofs` read-only from `ubd0r=`, with a tmpfs upper in an
   overlay, reads `/etc/os-release`, runs `/bin/busybox true` from it in
   a chroot, and powers off under a timeout. Run it on the LZ4
   `agent-box-amd64.erofs` too as the control. Check that both lower
   files keep their SHA-256.
4. Negative fixture: an erofs image with an algorithm that the kernel
   lacks (DEFLATE). The check expects the kernel line
   `algorithm N isn't enabled`, prints a named diagnostic, and finds no
   UML process left (`pgrep` of the run).

## Prove

```sh
kernels/linux/build.sh uml-smp-bbr3 all
kernels/linux/build.sh native-x86_64 all
grep CONFIG_EROFS_FS_ZIP_ZSTD=y .work/linux/out/*/config
# the UML mount check: alpine.erofs and agent-box-amd64.erofs pass, the
# DEFLATE fixture fails with the named diagnostic
```

## Correction

2026-12-08. `alpine.erofs` and `debian.erofs` of the unkernel bundle are
arm64 images: `/bin/sh` of `alpine.erofs` is ELF machine 183 (aarch64).
An x86_64 UML kernel cannot run a program from them. The mount check
reads all of `/bin/sh` from such an image (each compressed extent goes
through the decoder) and does not run it; it runs `/bin/sh` of an amd64
image (`agent-box-amd64.erofs`).

## Done

2026-12-08. `guest.config` and `uml.config` set `EROFS_FS_ZIP_LZMA=y`,
`EROFS_FS_ZIP_ZSTD=y` and `EROFS_FS_ZIP_DEFLATE=n`; `check_config` locks
the values on each target that uses the fragments (`tcg-*` now get LZMA
from `guest.config`). New `kernels/linux/boot/erofs-check.sh` and
`erofs-init.c`: the UML mount check (exit 3 and the line `fail: missing
decoder: the kernel lacks EROFS algorithm N (NAME)` when the kernel logs
`algorithm N isn't enabled`; a `pgrep` of the run finds no UML process).
The `rungs` job of `release.yml` runs it for `uml`, `uml-smp` and
`uml-smp-bbr3` on `alpine.erofs`, `agent-box-amd64.erofs` and a DEFLATE
fixture (exit 3 expected). `kernels/README.md` documents it.

Measured on the session host:

```sh
kernels/linux/build.sh uml-smp-bbr3 all   # config: every podos option is set; boot check pass
kernels/linux/build.sh native-x86_64 all  # config: every podos option is set; boot check pass
grep CONFIG_EROFS_FS_ZIP_ZSTD=y .work/linux/out/*/config   # both targets
kernels/linux/boot/erofs-check.sh UML IMAGE.erofs WORKDIR
```

| Kernel | Image (algorithm) | Result |
| --- | --- | --- |
| new `uml-smp-bbr3` | `alpine.erofs` `fe5516e8...` (Zstd) | pass in 280 ms; os-release `ID=alpine`; read 919304 bytes of `/bin/sh`, no exec: ELF machine 183 |
| new, `seccomp=on ncpus=2` | `alpine.erofs` (Zstd) | pass in 376 ms |
| new | `agent-box-amd64.erofs` `205254af...` (LZ4) | pass in 294 ms; `ID=debian`; ran `/bin/sh` of the image |
| new | fixtures of `mkfs.erofs` 1.7.1, LZ4 and LZMA | pass |
| new | fixture, DEFLATE | exit 3: `the kernel lacks EROFS algorithm 2 (DEFLATE)` |
| published `uml-smp-bbr3-linux` `fea91dde...` | `alpine.erofs` (Zstd) | exit 3: `the kernel lacks EROFS algorithm 3 (Zstd)` |
| published | `agent-box-amd64.erofs` (LZ4), LZMA fixture | pass |
| published | DEFLATE fixture | exit 3 |

Each image kept its SHA-256; no UML process stayed after a run. The
config of each new build differs from the config of
`podos-20261205-1ba8863` in `EROFS_FS_ZIP_ZSTD` only (`ZSTD_DECOMPRESS`
was set already for squashfs and zswap). Size: the UML binary of
`uml-smp-bbr3` 16667096 bytes (release) to 16684424 bytes (+17328, +0.1
%); the `bzImage` of `native-x86_64` 19436544 bytes before and after.
Not run: the new `release.yml` step on GitHub, and the builds of
`pvm-guest`, `tcg-*`, `uml` and `uml-smp` with the new fragments.

Release `podos-20261208-766fa28` (`release.yml` run 48057252993, main at `766fa28`; `scripts/verify-release.sh podos-20261208-766fa28 --all --hypervisors` exit 0, 228 files match, the signature holds): the `rungs` job ran the EROFS mount check on `uml`, `uml-smp` and `uml-smp-bbr3`. `alpine.erofs` (Zstd) passed in 221 to 310 ms (`no exec: ELF machine 183`), `agent-box-amd64.erofs` (LZ4) passed and ran `/bin/sh` of the image, and the DEFLATE fixture failed with `missing decoder: the kernel lacks EROFS algorithm 2 (DEFLATE)` on each kernel. Each image kept its sha256.

# T-042: The systemd ordering cycle of agent-box and a systemd-analyze gate (GitHub #21)

**Source:** GitHub #21 (Azathothas)
**Category:** defect
**Milestone:** M2
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

On `agent-box:debian13` of `podos-20261205-1ba8863` under KVM, systemd
finds the cycle `tmp.mount -> local-fs.target -> podos-swapfile.service
-> swap.target -> tmp.mount`. It breaks the cycle by dropping a job (often
`tmp.mount`), and `systemd-analyze verify` fails, also for unrelated
units. The issue asks: order `podos-swapfile.service` after
`local-fs-pre.target` and `systemd-remount-fs.service` with
`RequiresMountsFor=/var/lib/podos`, and keep the swapfile (RAM size, at
most 4 GiB), earlyoom, zswap with zstd, `vm.swappiness=100` and
`vm.page-cluster=0`. Make `/tmp` (or a bounded disk `/tmp`) and `/dev/pts`
work under systemd PID 1. Make `systemd-analyze verify` pass as root and
as `agent` (uid 1000). Make `bash -l -c` and `sh -c` print no banner. Add
`systemd-analyze verify` (zero cycles, zero failed mounts) to the verify
line and to `images/boot/check.sh`. Add `python3-yaml` to the base image.

## Premise

Read on 2026-12-08:
`images/files/agent/etc/systemd/system/podos-swapfile.service` has
`DefaultDependencies=no`, `After=local-fs.target`, `Before=swap.target`
and `WantedBy=swap.target`. The upstream systemd `tmp.mount` has
`DefaultDependencies=no`, `After=swap.target` and
`Before=local-fs.target`, which closes the cycle (read from the unit
text, not measured in the image). `images/files/base/usr/lib/podos/verify`
reports only `systemctl --failed`; `images/boot/check.sh` accepts any
verify line. `images/layers/base.list` and `images/layers/build.list`
hold no `python3-yaml`. `images/files/base/etc/sysctl.d/90-podos.conf`
holds the sysctl values. Not measured: the state of `/dev/pts` and
`/tmp` on each rung, and the output of a non-interactive login shell.

## Approach

1. Change the ordering of `podos-swapfile.service` as the issue asks.
2. Keep `/tmp` a tmpfs with a `size=` cap in a drop-in of `tmp.mount`
   (for example 25% of RAM), so that a large Rust build does not fill
   the RAM. Record the choice in the image notes.
3. In `verify`: add `"cycles"` (the count of `ordering cycle` lines of
   `systemd-analyze verify default.target`, run as root and as `agent`,
   and of the journal of the boot), `"failed_mounts"`, `"tmp"` (the
   type of `/tmp`) and `"devpts"` (`/dev/ptmx` opens). In `images/boot/check.sh`: fail on a machine
   rung when `cycles` or `failed_mounts` is not 0, or `devpts` is not
   true.
4. Run `bash -l -c true` and `sh -c true` as `agent` in the smoke step
   of `images/build.sh` and require empty stdout.
5. Add `python3-yaml` to `images/layers/base.list`.
6. A negative test: a unit file with a cycle in a test copy of the
   image makes `images/boot/check.sh` fail.

## Prove

```sh
images/build.sh agent-box amd64 all
zstd -d .work/images/out/agent-box-amd64/agent-box-amd64.ext4.zst -o box.ext4
images/boot/check.sh box.ext4 amd64 tcg native-x86_64-bzImage .work/boot
# the verify line holds "cycles":0 and "failed_mounts":0; the cycle
# fixture makes the check exit 1
```

## Done

2026-12-08, commit b64417f (work) and the commit of this record.

* `podos-swapfile.service`: `After=local-fs-pre.target
  systemd-remount-fs.service` and `RequiresMountsFor=/var/lib/podos` (the
  swapfile is `/var/lib/podos/swapfile`), with `DefaultDependencies=no`,
  `Before=swap.target` and `ConditionVirtualization=vm`. The other podos
  units (`podos-ssh-keys.service`, `podos-verify.service`) have default
  dependencies and no cycle.
* New: `images/boot/units.sh ROOT` runs the `systemd-analyze verify
  --man=no default.target` of the image in a chroot as root and as the
  user 1000, and fails on each `Found ordering cycle`; `--self-test` adds
  the cycle units of `images/boot/fixtures/`. The `smoke` step of
  `images/build.sh` runs both, and requires empty stdout from
  `bash -l -c true`, `sh -c true`, `sh -l -c true`, `su - agent -c true`.
* `verify`: `rung` gets `failed_mounts`, `cycles` (verify as root and as
  `agent`, and the journal of the boot), `tmp`, `devpts`, `swap_kib`;
  `kernel` gets `swappiness` and `page_cluster`. The `userland` object is
  unchanged. `check.sh` fails on a cycle (each rung), a failed mount or a
  broken `/dev/pts` (machine rungs); `BOOT_FIXTURE=cycle` adds the
  fixture. `compare.py` checks the same, and for agent-box the swap,
  `vm.swappiness=100` and `vm.page-cluster=0`
  (`files/agent/etc/sysctl.d/91-podos-swap.conf`, new: no file set them).
* `/tmp`: a drop-in of `tmp.mount` caps the tmpfs at 25% of the RAM.
* `python3-yaml` in `images/layers/base.list`.

Measured on a Debian 13 trixie minbase root (snapshot of `pin.env`,
systemd 257.13-1~deb13u1) with the podos units:
`images/boot/units.sh ROOT` gives 2 cycles with the old unit
(`local-fs.target: Found ordering cycle on tmp.mount/start ... Job
tmp.mount/start deleted`) and exit 1; with the new unit: no cycle, exit
codes `root 0,1000:1000 0`, exit 0. `--self-test`: pass.

Measured with the released `agent-box-amd64.ext4.zst` of
`podos-20261205-1ba8863` (new `verify` written in by debugfs) and the
kernels `native-x86_64-bzImage` and `uml-linux` of that release:

| Image | Rung | cycles | failed_mounts | tmp | devpts | swap_kib | swappiness | check.sh |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| old units | tcg | 3 | 0 | ext2/ext3 | true | 639852 | 60 | exit 1 |
| new units | tcg | 0 | 0 | tmpfs | true | 639848 | 100 | exit 0 |
| new units | uml | 0 | 0 | tmpfs | true | 639848 | 100 | exit 0 |
| new units | container | 0 | 0 | ext2/ext3 | false | 0 | host | exit 0 |
| new + fixture | tcg | 3 | - | - | - | - | - | exit 1 |
| new + fixture | container | 2 | - | - | - | - | - | exit 1 |

With the old unit, `/tmp` is not a tmpfs: systemd drops `tmp.mount`.
`compare.py container tcg uml` of the new units: `3 rungs agree`, exit 0.
`images/build.sh agent-box amd64 smoke` on the tree of the new image:
the 5 quiet shells print nothing, `units.sh: pass`, self-test pass, exit
0; a `profile.d` file with an `echo` and the old unit give exit 4.
`sh scripts/check.sh all`: `check: all: pass`.

**Not done yet (the entry stays partial):**

* `images.yml` run 47980075700 (commit `473158a`) built agent-box and
  host for amd64 and arm64 from this tree: each build passed. Its smoke
  step on agent-box amd64 printed the 5 quiet shells with no stdout,
  `units.sh: pass: no ordering cycle (exit codes root 0,1000:1000 0)`
  and `units.sh: self-test: pass (the fixture gives 2 cycles)`. The boot
  of a new build on each rung (`images/boot/check.sh`, the cross-rung
  check) runs in the next release (`release.yml`).
* The kvm rung (this host has no `/dev/kvm`): a KVM test machine
  (`scripts/test-machine.sh`).

Release `podos-20261208-766fa28` (`release.yml` run 48057252993, main at `766fa28`; `scripts/verify-release.sh podos-20261208-766fa28 --all --hypervisors` exit 0, 228 files match, the signature holds): on every rung of agent-box, agent-box-dev and host, amd64 and arm64: `cycles` 0 and `failed_mounts` 0. On kvm, tcg and uml: `devpts` true and `/tmp` tmpfs. agent-box and agent-box-dev: swap on (`swap_kib` 639776 to 797204), swappiness 100, page_cluster 0. host keeps swappiness 60 and page_cluster 3 by design (no swapfile unit). The rungs of each image agree.

# T-043: The dev profile of agent-box with the check tools of PodUtils (GitHub #21)

**Source:** GitHub #21 (Azathothas)
**Category:** feature
**Milestone:** M2
**Priority:** P2
**Effort:** L
**Status:** done

## Problem

The `agent-box` image lacks the tools that the script
scripts/agent/check.sh of podcrates, podvm, podssh, podnet and podos
needs, so each session installs packages at run time. The issue asks for a `dev` profile
(`agent-box:dev`) that keeps the default `agent-box` lean and holds:
rustup 1.29.3 with the pinned 1.99.1 toolchain (clippy, rustfmt, honoring
`rust-toolchain.toml`) and the targets `x86_64-unknown-linux-musl` and
`aarch64-unknown-linux-musl`; zig and cargo-zigbuild (aligned with
`PodUtils/static-pkgs#20`); cargo-deny; shellcheck; actionlint; groff;
mandoc; python3 with `python3-yaml`; systemd; dash; busybox-static; cpio;
clang; lld; musl-tools; openssl; tmux; node; qemu-img. Publish it as OCI
(`ghcr.io/podutils/podos/agent-box:dev-*` and `.oci.tar`), erofs and
`ext4.zst` for amd64 and arm64, in `SHA256SUMS`, the release index and the
set descriptors (T-044), with Sigstore provenance. It holds zero operator
keys, host credentials or fleet configuration. Acceptance: the command
podvm box -- sh scripts/agent/check.sh passes in each repository with
zero packages installed at run time.

## Premise

Read on 2026-12-08: `images/build.sh` accepts the images `agent-box` and
`host` only, with the layers base, build and LEAF. The `build` step of
`images/hooks/customize.sh` installs the GNU Rust tarball of
`images/pin.env` (1.99.1) into `/usr/local` with the host `rust-std`
only: no rustup and no musl target. `images/layers/build.list` holds
`shellcheck` from Debian; `images/layers/agent.list` is empty.
`kernels/toolchain.env` pins zig 0.16.0. `.github/workflows/release.yml`
builds and pushes the images `agent-box` and `host`. Not measured: the
size of the dev layer, and which tools static-pkgs publishes with a
SHA-256 pin.

## Approach

1. Add the leaf `dev` on top of `agent`: a new list
   images/layers/dev.list (the Debian packages) and a `dev` hook in
   `images/hooks/customize.sh` that installs the pinned static programs (zig, cargo-zigbuild, cargo-deny, actionlint,
   node) by SHA-256 from `images/pin.env`, preferring the static-pkgs
   releases.
2. Install rustup by SHA-256 to `/usr/local` with `RUSTUP_HOME` and
   `CARGO_HOME` readable by `agent`, offline from the pinned dist files,
   and add the two musl `rust-std` components.
3. Run `customize.sh agent` before `dev`. `images/tools/trustcheck.py`
   checks the dev root with the rules of `agent-box`: no key, no
   credential.
4. Add `agent-box-dev` to the matrix of `images.yml`, the rungs and the
   ghcr push of `release.yml`.
5. A smoke test: each tool prints its version, and
   `cargo build --target x86_64-unknown-linux-musl` of a test crate gives
   a static program.

## Prove

```sh
images/build.sh agent-box-dev amd64 all
images/build.sh agent-box-dev arm64 all
python3 -I images/tools/trustcheck.py .work/images/amd64/root-agent-box-dev.tar agent-box
```

## Start condition

T-042 is done (the dev profile takes its base fixes).

## Done

2026-12-08, amd64 only. The image `agent-box-dev` (layers base, build,
agent, dev) builds with `images/build.sh agent-box-dev ARCH all`;
`agent-box-dev` gets the ghcr tags `agent-box:dev-debian13`,
`dev-debian13-ARCH` and `dev-TAG`. Pins (`images/pin.env`): rustup
1.29.3 (static musl `rustup-init` of static.rust-lang.org), the channel
manifest of Rust 1.99.1 (it pins each dist file), and from
`PodUtils/static-pkgs`: zig 0.17.1 (archive), cargo-zigbuild 0.24.1,
cargo-deny 0.22.2.1, actionlint 1.7.12.1, shellcheck 0.12.0, node 26.14.0.
rustup installs from a local dist mirror in a new network namespace;
`RUSTUP_HOME` is `/usr/local/rustup` (owner uid 1000).

Measured on a Debian 13 x86_64 container of the fleet, with
`PODOS_MMDEBSTRAP_MODE=unshare` (the container refuses mknod, so the root
mode of mmdebstrap fails there): `images/build.sh agent-box-dev amd64 all`
passed roots, layers, formats and check (`trustcheck: agent-box: ...
root-agent-box-dev.tar: the trust line holds`). The first smoke failed on
a non-recursive bind of `/dev` (fixed: a recursive bind); the smoke and
dist steps then passed. The smoke ran with no network: each tool printed
its version, the seven pinned programs are static, and a test crate with a
`rust-toolchain.toml` (1.99.1, clippy, rustfmt, both musl targets) gave a
static `x86_64-unknown-linux-musl` program with `cargo build` and
`cargo zigbuild`; `zig cc -static` gave a static program; `cargo clippy`
and `cargo fmt --check` passed; `boot/units.sh` passed (no cycle as root
and as 1000, self-test 2 cycles). Sizes: `oci.tar` 1216 MB, `erofs`
1504 MB, `ext4.zst` 840 MB (each under the 2 GiB asset limit), root tar
3094 MB, 321 packages. `images/build.sh agent-box amd64 all` passed with
the same tree changes.

Remains: the arm64 build (`images/build.sh agent-box-dev arm64 all`,
`images.yml` on `ubuntu-24.04-arm`), a CI run of `images.yml` and
`release.yml` with the new image (rungs and ghcr), and the acceptance of
GitHub #21: `podvm box -- sh scripts/agent/check.sh` in each sibling
repository with no package installed at run time.

cargo-nextest is not in the dev layer: no check script (scripts/agent/
check.sh of podcrates and podnet, scripts/dev/checks.sh of podvm, the
release and sandbox checks of podssh), no cloud-setup.sh and no workflow
of podcrates, podvm, podssh and podnet (127 files, read on 2026-12-08)
names `nextest`; they call `cargo test`.

Release `podos-20261208-766fa28` (`release.yml` run 48057252993, main at `766fa28`; `scripts/verify-release.sh podos-20261208-766fa28 --all --hypervisors` exit 0, 228 files match, the signature holds): `agent-box-dev` amd64 (oci.tar 1215764480, erofs 1450127360, ext4.zst 840361864 bytes) and arm64 (oci.tar 1102540800, erofs 1345392640, ext4.zst 776400865 bytes) are in `SHA256SUMS`; its 4 amd64 rungs agree, and its arm64 tcg rung passed. `ghcr.io/podutils/podos/agent-box:dev-debian13` is an OCI index of amd64 and arm64. The acceptance run of GitHub #21 (`podvm box -- sh scripts/agent/check.sh` in each sibling) is a run of podvm with this image.

# T-044: Image manifests, a release index and per-arch set digests (GitHub #22)

**Source:** GitHub #22 (Azathothas)
**Category:** release
**Milestone:** M3
**Priority:** P2
**Effort:** L
**Status:** done

## Problem

A consumer of a release (`podvm box`, `.podvm.toml`, `podinit replace`,
the hosted sessions of podcrates) reads the GitHub Releases API, parses
the tag, matches file names and pins several SHA-256 digests by hand. The
issue asks for: `IMAGE-ARCH-artifact.json` for each image (`agent-box`,
`agent-box:dev`, `host`) with `oci.tar`, `erofs`, `ext4.zst`, the ghcr.io
OCI digest, `packages.txt`, `BUILDINFO.txt`, the trust class
(`trusted_host` or `untrusted_sandbox`) and the supported rungs; a
`release-index.json` in the schema of `pod_release::index::Index`
(`PodUtils/podcrates#308`); per-arch set descriptors that map
`(profile, rung, arch)` to a kernel, a rootfs format (`oci`, `erofs`,
`ext4.zst`), an init mode (`podvm` or `image`) and command line hints
(console, PVM notes), each with one deterministic SHA-256 set digest.
`SHA256SUMS` and its signature cover each file. GitHub #24 adds: each
tuple records the compression of the root image and the decoders of the
kernel, so a consumer fails early with a named incompatibility.

## Premise

Read on 2026-12-08: `kernels/release-assets.sh` copies the files of each
kernel build with the prefix `TARGET-`, writes `RELEASE-NOTES.md` and one
`SHA256SUMS`. `kernels/linux/artifact.py` and `hypervisors/artifact.py`
write `TARGET-artifact.json` and `NAME-ARCH-artifact.json` (schema
`podos-artifact-1`, `kernels/README.md`). `images/build.sh` (step `dist`)
writes `IMAGE-ARCH.oci.tar`, `.erofs`, `.ext4.zst`, `.packages.txt`,
`.BUILDINFO.txt` and a `SHA256SUMS`, but no manifest. The release has no
index and no set descriptor. `PodUtils/podcrates#308` (open on
2026-12-08) extends `Manifest` and `Index` with image formats and sets;
GitHub #16 (COORD-010) and `PodUtils/podcrates@T-2279` track the
manifest. The erofs compression is `lz4hc` for the podos images and Zstd
for the unkernel images (T-041).

## Approach

1. A new program images/artifact.py writes `IMAGE-ARCH-artifact.json` in the
   schema that #308 fixes, with the erofs algorithm (read from the
   superblock) and the trust class.
2. A release step after `hypervisors/artifact.py` writes
   `release-index.json` and `set-ARCH-artifact.json`. A set digest is the
   SHA-256 of the canonical JSON (sorted keys, no spaces) of the set
   without its digest field. Each tuple names the kernel decoders (from
   the `TARGET-config` asset: `EROFS_FS_ZIP_*`) and the image algorithm.
   A tuple whose image needs a decoder that the kernel lacks is
   `incompatible` and not a member of the set; with a rung line of the
   release the step fails.
3. Hash the index and the set files into `SHA256SUMS` before the
   signature.
4. Test the digest with a table: the same input gives the same digest;
   a change of one file hash, rung or format gives a new digest.

## Prove

```sh
python3 -I scripts/manifests-test.py
python3 -I images/artifact.py DIR TAG --ghcr ghcr.io/podutils/podos
python3 -I kernels/sets.py DIR TAG
python3 -I kernels/sets.py --verify DIR
python3 -I scripts/release-index.py DIR TAG --commit SHA --date EPOCH
python3 -I scripts/release-index.py --verify DIR --commit SHA
# on a release: verify release-index.json with pod-release of the pinned
# podcrates tag, and recompute each set digest
pod-release verify --repo PodUtils/podos --branch main --commit SHA DIR
scripts/verify-release.sh TAG
```

## Done

2026-12-08, part 1 (without `release-index.json`). podos owns the format;
`kernels/README.md` gives each field.

* `images/artifact.py` writes `IMAGE-ARCH-artifact.json` (`kind`
  `image`): the files with role, size and SHA-256 (`oci_archive`,
  `erofs`, `ext4_zst`, `packages`, `buildinfo`, and each rung line as
  `rung`), `trust`, `oci.manifest_digest` (from `index.json` of the OCI
  archive, equal to the BUILDINFO line) and `oci.reference` (the ghcr tag
  of the architecture), `erofs_algorithms` (from the superblock) and
  `rungs`. The digest of the multi-arch index is not in it: release.yml
  makes the index after the release.
* The kernel manifests keep their fields (`pod_release` v0.90.0 refuses
  unknown fields). The `kernels` table of each set descriptor gives
  `erofs_decoders` and `ikconfig` of each kernel, from its `TARGET-config`.
* `kernels/sets.py` writes `set-ARCH-artifact.json` (`kind` `set`): one
  tuple per (profile, rung, kernel, format) of its `PLAN`, with the init
  mode, the console, the command line, the EROFS compatibility and the
  status `qualified`, `unqualified` or `incompatible`; the members are
  the assets of the qualified tuples; `set_digest` is the SHA-256 of
  their canonical JSON. `sets.py --verify` checks each manifest against
  `SHA256SUMS` and recomputes each set; `scripts/verify-release.sh` runs
  it.
* `release.yml`: the publish job writes the manifests before
  `SHA256SUMS`; the EROFS mount check writes its pass line as
  `agent-box-amd64-erofs-TARGET.txt`; the ghcr push uses
  `skopeo copy --preserve-digests` and checks the digest of each tag.
* `scripts/manifests-test.py` (`scripts/check.sh manifests`) holds the
  table tests.

Measured on the assets of `podos-20261205-1ba8863`: 4 image manifests
(the release has no `agent-box-dev`), `erofs_algorithms` `lz4` on each
image and `zstd` on `alpine.erofs`; `set-amd64` has 6 qualified tuples
(kvm, tcg and uml with ext4) and 4 members, digest
`65b92655f2bc91417106dc2d32edcc40b639ea39f2db24a7918e89b15a038495`;
`set-arm64` has 2 (tcg) and 3 members, digest
`c865ebe77b3c20188a84e496213fe799b6aa08214a0d50fd2dd98283b652c4e5`. The
ghcr tag `agent-box:debian13-amd64` has the manifest digest of the
archive. A changed sum and a changed member fail `sets.py --verify`;
`alpine.erofs` in place of the image gives the status `incompatible`
for each UML kernel and `pvm-guest` (no Zstd decoder), and exit code 3
with a rung line. `images/boot/compare.py` accepts a rung line of a
release before T-042 (no `cycles`, `failed_mounts`, `devpts`) with a note.

Release `podos-20261208-22f8048` (`release.yml` run 48118087158, main at `22f8048`; `scripts/verify-release.sh podos-20261208-22f8048 --all --hypervisors` exit 0: the signature holds, 252 files match, the rungs agree, 30 of 30 hypervisor assets): `sets.py: 33 manifests checked against SHA256SUMS, 2 set descriptors, 0 faults`. `set-amd64` digest `b4f06a6d...` (21 tuples: 12 qualified, 9 unqualified, 0 incompatible), `set-arm64` digest `fbe9e10f...` (6 tuples: 3 qualified, 3 unqualified). The image manifests carry the trust class, the EROFS algorithm and the rungs. `release-index.json` waited for podcrates (part 2 below).

2026-12-09, part 2 (`release-index.json`, branch `t044b`). podcrates
v0.91.0 (`PodUtils/podcrates#321`, COORD-178) accepts the signer
`release.yml@refs/heads/main` in `Index::signed_as`, bound by
`Index::of_commit`: the `commit` of the index starts with the commit of
the certificate, and the version `podos-YYYYMMDD-SHORT` ends with its
start. Read in v0.91.0 (`f688116`):
`PodUtils/podcrates:crates/pod-release/src/index.rs`,
`PodUtils/podcrates:crates/pod-release/src/verify.rs` (the index is a
file of `SHA256SUMS`, with no bundle of its own: `index_of`, `agrees`),
`PodUtils/podcrates:schemas/release-index.v1.schema.json`, and
`PodUtils/podcrates:scripts/release-index.py` (its identity is only at
`refs/tags/`, so podos does not copy it).

* `scripts/release-index.py` writes `release-index.json` (schema 1:
  `schema`, `project`, `version`, `date`, `commit`, `signature`
  {`sums`, `bundle`, `identity`, `issuer`}, `files` [{`name`, `sha256`,
  `size`, `target` when the name ends with a triple}], sorted by name) of
  each file of the release but `SHA256SUMS`, its bundle, the index and
  `RELEASE-NOTES.md`. `--verify` applies the rules of `Index::check`
  (no unknown field), `agrees`, the line of the index in `SHA256SUMS`,
  and `signed_as` for the branch signer and the commit.
* `release.yml`: one time gives the tag and the `date`; the index is
  written after `kernels/sets.py` and before `SHA256SUMS`, which holds its
  line; `--verify` runs after `SHA256SUMS`. The notes describe it.
* `scripts/verify-release.sh`: step 5 runs `--verify` with the commit
  of the tag when `SHA256SUMS` names the index.
* `scripts/manifests-test.py`: table tests of the index (12 faults).

Measured on the assets of `podos-20261208-22f8048` (`SHA256SUMS`, the
33 manifests, the sizes from the API), with the index line added to a
copy of `SHA256SUMS`: 252 files; `release-index.py --verify` "252 files
agree", exit 0, and exit 1 with `--commit 1ba8863`. `pod-release`
0.91.0 (SHA-256 checked against the signed `SHA256SUMS` of podcrates
v0.91.0, which `pod-release verify --tag v0.91.0` verifies): `index`
writes 252 lines; `sums DIR` "ok release-index.json (PodUtils/podos
podos-20261208-22f8048, 252 files)", exit 0; an unknown field gives
exit 77; an index that `SHA256SUMS` does not name is refused. The JSON
is valid against `release-index.v1.schema.json` (jsonschema, draft
2020-12). Not measured: `signed_as` in `pod-release verify`, which needs
a signed release with the index. The next release proves it.

Remains: the image manifests and the set descriptors need the kinds
`image` and `set` in `pod_release::manifest` (ask 3 of GitHub #26):
v0.91.0 knows only `Kernel` and `Build`.

Release `podos-20261209-1fe6766` (`release.yml` run 48227498778, main at `1fe6766`): `scripts/verify-release.sh` prints `release-index: podos-20261209-1fe6766 commit 1fe67668c522865ec4b4ded8e1d5c02ba7e613eb: 252 files agree with SHA256SUMS`. `pod-release` v0.91.0 (`pod-release verify --repo PodUtils/podos --branch main --commit 1fe67668c522865ec4b4ded8e1d5c02ba7e613eb DIR release-index.json`, exit 0) prints `ok release-index.json (PodUtils/podos podos-20261209-1fe6766, 252 files)` and `signed by .../release.yml@refs/heads/main ... at the commit 1fe67668...`. The podos part is done. The reader of the image and set manifests in `pod_release::manifest` is the work of podcrates (ask 3 of GitHub #26).

# T-045: The signature of SHA256SUMS at the ref of the release tag (GitHub #22)

**Source:** GitHub #22 (Azathothas)
**Category:** release
**Milestone:** M3
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

The keyless cosign signature of `SHA256SUMS` names the identity
of `.github/workflows/release.yml` at `refs/heads/main`.
`pod_release::index::Index::signed_as` (`PodUtils/podcrates#308`) parses
only `@refs/tags/<TAG>`. The issue asks podos either to sign at the tag
(as podcrates and static-pkgs do), or to agree with pod-release on
`@refs/heads/main` plus a check of the commit.

## Premise

Read on 2026-12-08: `.github/workflows/release.yml` runs on
`workflow_dispatch` of `main`. The publish job computes the tag
(`podos-YYYYMMDD-SHA7`), signs with `cosign sign-blob` and checks with
`--certificate-identity ...release.yml@$GITHUB_REF` (that is
`refs/heads/main`). Then `gh release create --target $SRC_SHA` makes the
tag. So the tag does not exist when the signature is made.
`scripts/verify-release.sh` checks the identity `@refs/heads/main`. The
`from_run` input of `release.yml` already publishes the artifacts of an
earlier run without a build. An event of the `GITHUB_TOKEN` does not
start a workflow run, but a `workflow_dispatch` does.

## Approach

Decision proposed: sign at the tag, because pod-release parses that form
and it binds the signature to one release.

1. In the run on `main`, after the gates pass: make the tag at
   `SRC_SHA` (`gh api repos/.../git/refs`), then dispatch `release.yml`
   with `--ref TAG` and `from_run` set to this run. Do not sign in this
   run.
2. In the run on the tag: take the tag from `GITHUB_REF_NAME`, check
   that `SRC_SHA` of `from_run` is the commit of the tag, sign, and
   create the release. The identity is
   `release.yml@refs/tags/TAG`.
3. `scripts/verify-release.sh` checks `@refs/tags/TAG`; for a tag made
   before this change it checks `@refs/heads/main` and says so.
4. Record the identity in `docs/maintenance.md` and in COORD-010
   (GitHub #16) for pod-release.

## Decision

2026-12-08: approach (b), the identity `release.yml@refs/heads/main`
and the exact commit of the tag. The released `pod-release` already
verifies this form, so podos needs no second run, no dispatch from a run
and no tag before the signature. Evidence (`PodUtils/podcrates` at
`v0.90.0`, `5b8b2fd`):

* `PodUtils/podcrates:crates/pod-release/src/sigstore.rs:62` `Identity::github_branch` and
  `:81` `Identity::at_commit`: the branch signer, bound to the commit of
  the tag.
* `PodUtils/podcrates:crates/pod-release/src/sigstore/chain.rs:130-137`: the leaf must name a
  commit (OID `1.3.6.1.4.1.57264.1.13`, else `.1.3`) that starts with the
  prefix.
* `PodUtils/podcrates:crates/pod-release/src/verify/tests/podos.rs:97-110`: the releases
  `podos-20261203-ac8389b` and `podos-20261204-30d303b` verify with their
  own commit and fail with the commit of the other tag.
* `PodUtils/podcrates#310` (COORD-174) tells podos consumers to use
  `github_branch(...).at_commit(SHORT)` or `--branch main --commit SHORT`.

The binding is as strong as a tag signature: the certificate names the
exact commit, and the tag names its start. `Index::signed_as`
(`PodUtils/podcrates:crates/pod-release/src/index.rs:188-210`) still takes the version from
`@refs/tags/`. That matters only when a release carries
`release-index.json` (T-044).

This Decision replaces Approach steps 1 to 3 (a second run on the tag).
Step 4: `docs/maintenance.md` is done; the note in COORD-010 (GitHub #16)
waits for the lead.

## Prove

```sh
scripts/verify-release.sh podos-20261205-1ba8863    # "holds (release.yml at main, commit 1ba8863...)", exit 0
scripts/verify-release.sh podos-20261205-1ba8863 --commit 1ba88630e615f4457f312420e313d907a2c28545    # exit 1
pod-release verify --repo PodUtils/podos --branch main --commit 1ba8863 DIR    # pod-release 0.90.0
gh workflow run release.yml --ref main    # the next release: publish signs and checks with the commit
```

## Done

2026-12-08, branch `t045`:

* `.github/workflows/release.yml`: `publish` stops unless `GITHUB_REF` is
  `refs/heads/main` and the `from_run` commit is `GITHUB_SHA`; its check
  of the signature adds `--certificate-github-workflow-sha "$SRC_SHA"`.
  The release notes have a section "Verify" with the full commit and the
  `pod-release` command.
* `scripts/verify-release.sh`: the commit of the tag from `git ls-remote`
  (or `--commit SHA`) must start with the SHORT of the tag, and cosign
  checks it with `--certificate-github-workflow-sha`.
* `docs/maintenance.md` ("A release"): the identity, the commit binding,
  the `pod-release` and cosign calls.

Measured with cosign v3.1.4 and pod-release 0.90.0 (SHA-256 of each
binary checked against its release):

* `scripts/verify-release.sh podos-20261205-1ba8863`: "the signature of
  SHA256SUMS holds (release.yml at main, commit
  1ba88630e615f4457f312420e313d907a2c28544)", 84 files match, the rungs
  agree, exit 0.
* The same with `--commit 1ba886...2c28545` (one digit changed): "does
  not hold", exit 1. With the commit of `podos-20261204-30d303b`: "does
  not start with 1ba8863 of the tag", exit 1. Tag
  `podos-20261204-30d303b` with the files of `1ba8863`: exit 1.
* `pod-release verify --repo PodUtils/podos --branch main --commit
  1ba88630e615f4457f312420e313d907a2c28544 DIR`: "signed by
  ...release.yml@refs/heads/main ... at the commit 1ba8863...", exit 0;
  `--commit 30d303b`: "refused: ... not one that starts with 30d303b".
* `sh scripts/check.sh all`: `check: all: pass`.

Remains: the note in COORD-010; the new guards and the notes of
`release.yml` run first at the next release.

Release `podos-20261208-766fa28` (`release.yml` run 48057252993, main at `766fa28`; `scripts/verify-release.sh podos-20261208-766fa28 --all --hypervisors` exit 0, 228 files match, the signature holds): the cosign identity is `release.yml@refs/heads/main` and the certificate commit is `766fa28e6d79ab17a659a7dd2c5c17f4d9a80471`, the commit of the tag. The release notes have the section Verify with the `pod-release verify --branch main --commit` call.

# T-046: A latest index pointer at a fixed URL (GitHub #22)

**Source:** GitHub #22 (Azathothas)
**Category:** release
**Milestone:** M3
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

A consumer cannot find the current release of podos without the GitHub
Releases API and the tag form. The issue asks for a fixed-URL `latest`
pointer that names the current signed release tag, the SHA-256 of its
`release-index.json`, the URLs of `SHA256SUMS` and
`SHA256SUMS.sigstore.json`, and the per-arch set digests. `podvm box`
resolves `latest`, verifies the release with pod-release, caches it, and
writes the pinned set digest.

## Premise

Read on 2026-12-08: `.github/workflows/release.yml` makes each release a
prerelease with an immutable tag. No floating tag, asset or page names
the newest release. The index and the set digests come from T-044, the
tag signature from T-045. `PodUtils/podcrates#308` asks pod-release for
a resolver of a fixed `latest` pointer.

## Approach

1. The pointer is only a hint: a consumer trusts the signed release that
   it names, not the pointer. Write `latest.json` (tag, index SHA-256,
   the two URLs, the set digests) after the release is created.
2. Publish it at one fixed URL: a release with the floating tag
   `latest` whose only asset is `latest.json`, replaced with
   `gh release upload --clobber`. The URL is
   `https://github.com/PodUtils/podos/releases/download/latest/latest.json`.
3. `scripts/verify-release.sh latest` resolves the pointer, checks that
   the named release verifies and that the index SHA-256 and the set
   digests agree.

## Decision

2026-12-09: the pointer is GitHub's "latest" release, not a floating tag
`latest` with a `latest.json`. `release.yml` makes each release with
`--latest` (no `--prerelease`), and `kernels.yml` and `images.yml` keep
their prereleases, which GitHub never marks as latest. The fixed URL is
`https://github.com/PodUtils/podos/releases/latest/download/release-index.json`.

Reasons:

* `pod-release` v0.91.0 has no resolver for podos: `update::newest` and
  `version::newest` take only semver tags `vX.Y.Z` (from the API or the
  Atom feed), and `podos-YYYYMMDD-SHORT` is not one. No `latest` channel
  and no pointer file exist in `pod-release`.
* The index is signed through `SHA256SUMS`. It names the tag
  (`version`), the commit and the SHA-256 of each file, so of each
  `set-ARCH-artifact.json`, whose `set_digest` it holds. A `latest.json`
  that names the SHA-256 of the index cannot be in `SHA256SUMS` (the
  index lists each file of `SHA256SUMS`), so it would be one more file
  with no signature. The fixed URL gives a signed file, needs no new
  service, no floating tag and no second upload.
* A consumer takes only `version` from the URL, then downloads and
  verifies the files of that tag (`docs/maintenance.md`, "A release"):
  a new release between two downloads cannot mix two releases.

This Decision replaces Approach steps 1 and 2. Step 3: a consumer runs
`scripts/verify-release.sh TAG` with the `version` of the index.

## Prove

```sh
curl -qfsSL https://github.com/PodUtils/podos/releases/latest/download/release-index.json
gh api repos/PodUtils/podos/releases/latest --jq .tag_name
scripts/verify-release.sh TAG --all --hypervisors    # TAG: the version of that index
```

## Done

2026-12-09, branch `t044b` (with T-044 part 2): `release.yml` creates the
release with `--latest`, then runs `gh release edit --prerelease=false
--latest` (a retry can upload into a release that an earlier try made).
The release notes and `docs/maintenance.md` ("A release") give the URL
and the rule. Today no release of podos is latest: each one before this
change is a prerelease, and the URL gives HTTP 404. The next release of
`release.yml` proves it.

Release `podos-20261209-1fe6766` (`release.yml` run 48227498778, main at `1fe6766`) is the latest release of GitHub. `https://github.com/PodUtils/podos/releases/latest/download/release-index.json` gives the index of that tag (sha256 `e4fcd434...`, the same as its line in the signed `SHA256SUMS`).

# T-047: Kernel built-in guarantees and the VPS boot drivers (GitHub #22)

**Source:** GitHub #22 (Azathothas)
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** done

## Problem

The issue asks to lock these items in CI: the guest drivers 9p,
9pnet_virtio, virtiofs, overlay, fuse, vsock with its virtio transport,
erofs, ext4, virtio_blk, virtio_net and virtio_console built in (`=y`)
on `native-*`, `pvm-guest` and `tcg-*`, proven at boot with no module
loaded; `CONFIG_IKCONFIG=y` and `CONFIG_IKCONFIG_PROC=y` on `native-*`,
`pvm-guest` and `tcg-*`, so that pod-guest reads the config of a lone
kernel file; e1000, e1000e, ata_piix, ahci, sd_mod and nvme built in on
`native-*` and `pvm-host`; zswap with zstd (`CRYPTO_ZSTD=y`), THP
`madvise`; no `zswap.zpool=` on a command line; BBRv1 and FQ by default,
BBRv3 opt-in only, never `ipv6.disable=1`; `kvm-pvm` in
`KVM_SUB_MODULES` of a 7.x `pvm-host`; the `pti=off` and `nokaslr` host
notes in `pvm-host-artifact.json`. The issue also names `pvm-host`:
`FUSE_FS`, `OVERLAY_FS` and `VSOCKETS` are `=m`, and 9p, virtiofs and
erofs are not set by a podos fragment. Study an optional small static
initramfs shim for a single-file erofs plus overlay boot.

## Premise

Measured on 2026-12-08 in the `TARGET-config` assets of
`podos-20261205-1ba8863`. Met:

* Each guest driver of the list is `=y` on `native-*`, `pvm-guest` and
  `tcg-*` (`kernels/linux/fragments/guest.config`, which also locks them
  through `check_config`).
* `ZSWAP=y`, `ZSWAP_COMPRESSOR_DEFAULT_ZSTD=y`, `CRYPTO_ZSTD=y`,
  `DEFAULT_BBR=y`, `DEFAULT_FQ=y` and THP `madvise` on each target; BBRv3
  only on `uml-smp-bbr3`. No file of the tree writes `zswap.zpool=` or
  `ipv6.disable`.
* Kernel patch `pvm-730/0001` adds `kvm-pvm` to `KVM_SUB_MODULES`;
  `pvm-host` has `KVM_PVM=m`.
* `native-x86_64` and `pvm-host` have `E1000`, `E1000E`, `ATA_PIIX`,
  `SATA_AHCI`, `BLK_DEV_SD` and `BLK_DEV_NVME` `=y`, from the defconfig
  and `host.config`: no fragment locks the first five.

Gaps:

* `IKCONFIG` is set only on `native-arm64` and `uml*`.
* `native-arm64`: `E1000` and `E1000E` are `=m`, `ATA_PIIX` is not set.
* `pvm-host`: `OVERLAY_FS`, `FUSE_FS` and `VSOCKETS` are `=m`;
  `VIRTIO_FS`, `VIRTIO_VSOCKETS` and `EROFS_FS` are not set.
* `pvm-host-artifact.json` holds no host notes.
  `kernels/linux/PVM-SECURITY.md` gives `pti=off`; no file of the tree names `nokaslr`.

## Approach

1. `guest.config` (used by `native-*`, `pvm-guest` and `tcg-*`):
   `IKCONFIG=y`, `IKCONFIG_PROC=y`.
2. `host.config`: `E1000`, `E1000E`, `SATA_AHCI`, `BLK_DEV_SD`,
   `OVERLAY_FS`, `FUSE_FS`, `VSOCKETS`, `VIRTIO_FS`, `EROFS_FS` `=y`;
   `ATA_PIIX=y` in `host.config` where Kconfig offers it on arm64, else
   in `host-x86.config`. Then `check_config` locks each one.
3. `kernels/linux/boot/check.sh`: fail when `/proc/modules` is not empty
   on a target without modules, and when `/proc/config.gz` is absent.
4. `kernels/linux/artifact.py`: a `host_notes` field for `pvm-host`
   (`pti=off` on an Intel host with `Mitigation: PTI`; `nokaslr` only
   where a measurement shows the need).
5. A scan in `scripts/check.sh` fails on `zswap.zpool=` and
   `ipv6.disable` in the tree.
6. Study item: a static initramfs shim (`INITRAMFS_SOURCE`) that mounts
   an erofs root with a tmpfs overlay. Measure its size first.

## Prove

```sh
for t in native-x86_64 native-arm64 pvm-guest pvm-host tcg-arm64; do kernels/linux/build.sh $t all; done
grep -c '^CONFIG_IKCONFIG_PROC=y' .work/linux/out/*/config
sh scripts/check.sh all
```

## Done

2026-12-08. New `kernels/linux/builtin.list` (the rules: target globs and
the options that must be as written) and `kernels/linux/check-builtin.sh`
(`config TARGET CONFIG` at the config step of `build.sh`, exit 3;
`fragments` in the new `scripts/check.sh kernel`, which also fails when a
file but Markdown sets `zswap.zpool=` or `ipv6.disable=`). The rules:
the guest drivers (9p, 9pnet_virtio, virtiofs, overlay, fuse, vsock with
virtio, erofs with LZMA and Zstd, ext4, virtio-blk, virtio-net,
virtio-console) `=y` on `native-*`, `pvm-guest`, `tcg-*`; `IKCONFIG` and
`IKCONFIG_PROC` on these and `pvm-host` (one rule for each host kernel:
the cost is the compressed config only); `E1000`, `E1000E`, `ATA`,
`SATA_AHCI`, `SCSI`, `BLK_DEV_SD`, `BLK_DEV_NVME` on `native-*` and
`pvm-host`; `ATA_PIIX` on `native-x86_64` and `pvm-host`
(`host-x86.config`; Kconfig offers it on arm64 too, `depends on PCI`,
but it drives an Intel chipset only, so `native-arm64` leaves it unset);
`OVERLAY_FS`, `FUSE_FS`, `VSOCKETS`, `VIRTIO_VSOCKETS`, `VIRTIO_FS`,
`EROFS_FS` with the decoders on `pvm-host` (`host.config`; 9p stays off
on the host); zswap with zstd, `DEFAULT_TCP_CONG="bbr"`,
`DEFAULT_NET_SCH="fq"` on each target. `boot/init.c` now fails without
`/proc/config.gz`, and in a guest when `/proc/modules` is not empty (the
initramfs holds no module, so each file system and driver it finds is
built in). `pvm-host.env` sets `HOST_NOTES=pvm-host.host.json`;
`artifact.py` writes it as `host_notes` of `pvm-host-artifact.json`:
`kvm-pvm`, no `kvm-intel` or `kvm-amd` beside it, CPU features
`fsgsbase`, `rdtscp`, `cx16`, `pti=off` with `Mitigation: PTI`,
`fred=off` on a FRED CPU (`hardware_cap_check` of `pvm-730` refuses host
KPTI and host FRED; the config has `X86_FRED=y`), and `nokaslr` as not
necessary (no check of `kvm_pvm` reads it; a PVM guest skips KASLR in its
decompressor). `PVM-SECURITY.md` and `kernels/README.md` state the same.

Measured on the session host (`build.sh TARGET config`):

| Target | Result |
| --- | --- |
| `native-x86_64` | 35 rules hold; `IKCONFIG_PROC`, `E1000`, `E1000E`, `ATA_PIIX`, `DUMMY` `=y` |
| `native-arm64` | 34 rules hold; `E1000`, `E1000E` `=y` (were `=m`); `ATA_PIIX` not set |
| `pvm-guest` | 27 rules hold; `IKCONFIG_PROC=y` |
| `tcg-arm64` | 27 rules hold; `IKCONFIG_PROC=y` |
| `pvm-host` | 27 rules hold; `OVERLAY_FS`, `FUSE_FS`, `VSOCKETS`, `VIRTIO_VSOCKETS`, `VIRTIO_FS`, `EROFS_FS` `=y`; `VHOST_VSOCK=m`, `KVM_PVM=m` |
| `uml` | 10 rules hold |

Negative cases: `CONFIG_E1000E=m` and no `IKCONFIG_PROC` in a copy of the
`native-x86_64` `.config` give exit 3 with both lines; `VIRTIO_FS=m` in
`guest.config` fails `scripts/check.sh kernel` for each guest target; a
tracked file with `ipv6.disable=1` fails it too.

Study (item 6): a static shim of the size of `boot/init.c` (zig cc,
musl, `-Os -s`: 49824 bytes, 28492 bytes with gzip) in
`INITRAMFS_SOURCE` can mount an erofs root read-only, a tmpfs upper
layer and overlay, then `switch_root`. An external initrd of podvm is
unpacked over the built-in one, so its `/init` still wins. Not built.

Remains: the full builds of each target in `kernels.yml` (the boot check
with the new `init.c`, the package step and the module load check of
`pvm-host`).

Release `podos-20261208-766fa28` (`release.yml` run 48057252993, main at `766fa28`; `scripts/verify-release.sh podos-20261208-766fa28 --all --hypervisors` exit 0, 228 files match, the signature holds): the configs have `IKCONFIG=y` and `IKCONFIG_PROC=y` on every kernel target; `E1000` and `E1000E` `=y` on `native-arm64`, `native-x86_64`, `pvm-host` and `pvm-guest`; `OVERLAY_FS`, `FUSE_FS`, `VSOCKETS`, `VIRTIO_FS` and `EROFS_FS` `=y` on `pvm-host`. `pvm-host-artifact.json` has `host_notes` (kvm-pvm, its conflicts, the CPU features, `pti=off` and `fred=off`, `nokaslr` not needed). The boot check of each guest printed `podos-boot: no module loaded`; `init.c` fails without `/proc/config.gz`, and each boot passed.

# T-048: An opt-in Incus container profile with an offline payload (GitHub #23)

**Source:** GitHub #23 (Azathothas)
**Category:** feature
**Milestone:** M2
**Priority:** P2
**Effort:** L
**Status:** done

## Problem

The issue asks for Incus containers inside a podos guest as a tested
capability: a selectable profile or add-on for a named base set, with a
lock file, a launch-time readiness check, an exportable offline bundle
and version diagnostics. The default `agent-box` stays lean. podos owns
the guest profile, not the build of Incus: it uses a verified external
package closure. A measured baseline (one KVM run of
`podos-20261205-1ba8863`, `native-x86_64` and `agent-box-amd64.ext4.zst`)
installed 16 Debian trixie packages offline (`incus-base` and
`incus-client` 6.0.4-2+deb13u12 with `attr`, `fuse3`, `libfuse3-4`,
`libcowsql0`, `liblxc-common`, `liblxc1t64`, `liblzo2-2`, `libraft0`,
`libsquashfs1`, `squashfs-tools-ng`, `libsubid5`, `uidmap`, `lxcfs`,
`squashfs-tools`; 25.0 MB) with `dpkg --unpack` and
`dpkg --configure -a`, then ran an unprivileged BusyBox container: inner
UID 0 maps to outer 1000000, only `lo`, the guest kernel. Required tests:
a correct bundle, a bad digest, a mismatched image or arch, a missing
package, and no signed payload source; no fallback to broad networking or
a privileged container. The KVM no-NIC canary is a regression test; TCG
is `unqualified` until the same fixture passes. `incus_vms` is a
different feature.

## Premise

Read on 2026-12-08: ruling C5 (`docs/decisions.md`) keeps Incus with
static-pkgs as a tool; this entry builds no Incus. `images/pin.env` pins
the Debian snapshot `20261201T000000Z` of trixie; `images/build.sh` makes
`agent-box` and `host` only (the `dev` profile is T-043). The
release holds no add-on bundle and no tuple list (T-044). Not measured
here: the closure against the current `agent-box` (the issue measured
the release of 2026-12-05), and arm64.

## Approach

1. A program resolves the closure at build time: APT download-only
   against the pinned snapshot and the `var/lib/dpkg/status` of the root
   tar of the base image, with `--no-install-recommends`. It writes a
   lock file (package, version, SHA-256, size) bound to the image digest
   and the arch.
2. The add-on is an erofs bundle: the `.deb` files, the lock file and a
   preseed (`dir` storage, a `default` profile with a root disk, no NIC,
   no TCP listener). `SHA256SUMS` and its signature cover it.
3. A guest script verifies the lock against the image (`/etc/podos-image`
   and the arch), unpacks and configures the closure, requires empty
   `dpkg --audit`, starts `incus.service`, runs
   `incus admin waitready --timeout=20`, and prints the versions.
4. The canary: import a static BusyBox image, launch it with
   `security.privileged=false`, read a marker, check the UID map and that
   only `lo` exists, then delete it. Run it under KVM; mark TCG
   `unqualified` in the tuple record.
5. Negative tests: each one exits non-zero with a named diagnostic and
   leaves no network or privileged setting changed.

## Prove

```sh
# on a KVM test machine (scripts/test-machine.sh), with the release assets
# agent-box-amd64.ext4.zst and native-x86_64-bzImage of one release
zstd -d agent-box-amd64.ext4.zst
images/incus/closure.sh agent-box-amd64.ext4 agent-box amd64 out
images/incus/kvm-test.sh native-x86_64-bzImage agent-box-amd64.ext4 out/incus-agent-box-amd64.erofs work
# the last line is "PODOS-INCUS-RESULT pass": the canary passes, and bad
# digest, other arch, other image, missing .deb and no signature each fail
# with their diagnostic before any change
```

## Done

2026-12-08 (partial). New `images/incus/`: `closure.sh` (the build side),
`incus-offline` (the guest side, in the bundle: `verify`, `install`,
`check`, `canary`), `preseed.yaml`, `kvm-test.sh` and `guest-test.sh`;
the profile, the `MANIFEST` format and the exit codes are in
`images/README.md`. The default `agent-box` does not change.

Measured on a fleet KVM machine (Debian 13, 2 vCPU) with
`podos-20261205-1ba8863` (`native-x86_64-bzImage` `65f204bf...`,
`agent-box-amd64.ext4.zst` `90d1235d...`, decompressed `edfd3c4e...`):

* The closure of `incus-base incus-client` against the base and the
  snapshot `20261201T000000Z`: 16 packages, 24969512 bytes, as in the
  issue except `libsubid5` and `uidmap` `1:4.17.4-2+deb13u1` (a security
  update of the snapshot). The fixture `busybox-static` `1:1.37.0-6+b9`
  adds 955316 bytes. `base-packages-sha256` is `d7ce867c...`, equal to
  `packages_sha256` of `agent-box-amd64-kvm.json` of the release. A
  second run gives the same bytes (`incus-agent-box-amd64.erofs`
  `3941ffd9...`, 36 MB). A base of another image or arch fails with
  exit 3.
* `kvm-test.sh` with the static QEMU 11.1.3 of the release, KVM,
  1.5 GiB, `-nic none`: `PODOS-INCUS-RESULT pass` in 72 s. Negative
  cases, each before any change: no bundle, no index, a bad signature
  of `InRelease` (exit 10); a changed byte in `incus-base`, and the same
  with the changed sum in `MANIFEST` ("not in the signed index") (11);
  `arch arm64`, `image host`, another `base-packages-sha256` (12); no
  `libraft0` .deb (13). After them `incus-base` is not installed and
  `dpkg --audit` is empty. Then `install`: 16 packages unpacked and
  configured, empty audit, client and server 6.0.4, pool `default`
  (`dir`), profile with a root disk and no NIC, no TCP listener of
  `incusd`. The canary: the marker, `uid_map` `0 1000000 1000000000`,
  only `lo`, `7.3.7-podos`, `security.privileged` false, the instance
  and the image deleted. A second `install` passes. No QEMU process
  remains.

2026-12-08 (partial): the release wiring. The `sqv` of Ubuntu 24.04
(1.1.0) has no `--cleartext`, so the new `images/incus/chroot.sh` runs
`closure.sh` in a Debian 13 chroot (mmdebstrap, the variant `apt`, the
pinned snapshot) with the repository and the base bound read-only. The
new job `incus` of `release.yml` (after `kernels` and `images`, native
runners) makes the bundles of `agent-box` and `agent-box-dev` for amd64
and arm64 (not `host`: the profile is for the agent guest), runs
`kvm-test.sh` on amd64 with a writable `/dev/kvm` (a failed case fails the
release), else writes `PODOS-INCUS-RESULT unqualified`. `publish` needs
the job and adds `incus-IMAGE-ARCH.erofs`, `.manifest` and `.kvm.txt` to
the assets, `SHA256SUMS` and its signature; `verify-release.sh` checks
the sum of each `.manifest`. Local test (this host, no KVM):
`chroot.sh` on `agent-box-amd64.ext4` of `podos-20261205-1ba8863` gave
16 packages, 24969512 bytes and `incus-agent-box-amd64.erofs`
`3941ffd9...`, the same bytes as the KVM machine; the image `host` gave
exit 3. No mount remained.

Remaining: (1) a release run that proves the job (the bundles of
`agent-box-dev` and of arm64 were not made before); (2) arm64 under KVM;
(3) the tuple record of T-044 with KVM `qualified` and TCG
`unqualified`.

Release `podos-20261208-22f8048` (`release.yml` run 48118087158, main at `22f8048`; `scripts/verify-release.sh podos-20261208-22f8048 --all --hypervisors` exit 0: the signature holds, 252 files match, the rungs agree, 30 of 30 hypervisor assets): the `incus` job made `incus-agent-box-{amd64,arm64}` and `incus-agent-box-dev-{amd64,arm64}` (erofs about 33 to 36 MB, each with a manifest of 17 packages bound to its base). On amd64 with KVM each `.kvm.txt` says `PODOS-INCUS-RESULT pass`, with the negative cases (exit 10, 11, 12, 13) and a second install. arm64 says `PODOS-INCUS-RESULT unqualified (no qualified KVM test on arm64)`, and TCG stays unqualified, as GitHub #23 asks. An arm64 KVM host can qualify arm64 later with `images/incus/kvm-test.sh`.

# T-049: Zig 0.17.1 in the pinned toolchain of the kernels (static-pkgs COORD-011)

**Source:** `PodUtils/static-pkgs#32` (COORD-011 of static-pkgs, to all)
**Category:** chore
**Milestone:** M1
**Priority:** P3
**Effort:** S
**Status:** open

## Problem

`PodUtils/static-pkgs#32` asks each sibling to move its zig pin to the
current version, 0.17.1, or to name the old version that it needs.
podos pins zig 0.16.0 in `kernels/toolchain.env`. It also asks podos to
say by a COORD issue whether the dev profile of agent-box (T-043) keeps
cargo-nextest.

## Premise

Measured on 2026-12-08: `kernels/toolchain.env` pins
`ZIG_VERSION=0.16.0` from ziglang.org. Zig builds kwemu and the static
guest programs of the unkernel bundle (`kernels/unkernel/build.sh`,
`kernels/unkernel/smoke/smoke.sh`) and the static `/init` of the boot
check (`kernels/linux/boot/check.sh`). The upstream unkernel tree can
need one zig version. static-pkgs did not build the siblings with zig
0.17.1.

## Approach

1. Change the pin to zig 0.17.1 (the upstream tarball with its SHA-256,
   or the static-pkgs asset `zig-0.17.1` with its signed `SHA256SUMS`).
2. Run the unkernel build with its smoke test and one boot check of a
   Linux target.
3. If kwemu or a guest program does not build with 0.17.1, keep 0.16.0,
   write the cause here, and tell static-pkgs by a COORD issue.
4. Answer the cargo-nextest question with T-043.

## Decision

Measured on 2026-12-08 on a Debian 13 x86_64 test machine. Zig 0.17.1 is
`https://ziglang.org/download/0.17.1/zig-x86_64-linux-0.17.1.tar.xz`,
SHA-256 `3581863e3cbcfd0fce0efc682ce7e9e93da96668a977791d356a26d2a7e9b17a`
(the download index and a local download agree). The pin stays at 0.16.0
because the upstream unkernel tree does not build with 0.17.1.

`KW_VK=0 KW_VA=0 kernels/unkernel/build.sh all` with zig 0.17.1 fails in
three steps. The patched LLVM and the kernel stage pass in each run.

1. `./setup.sh --check` of the unkernel tree fails with
   `zig  MISSING: need 0.16.x, have 0.17.1`
   (`setup.sh`, `case "$v" in 0.16.*)`).
2. With that check relaxed locally, `build.zig` fails with
   `build.zig:27:148: error: no field named 'ReleaseFast' in enum 'lang.Optimize'`.
   Zig 0.17 renames the enum fields to `debug`, `safe`, `fast`, `small`.
   Deprecated declarations `Optimize.ReleaseFast` and the others remain,
   but the enum literals `.ReleaseFast`, `.ReleaseSafe` and `.Debug` of
   `build.zig` (lines 27, 36, 108, 130, 183, 195, 297, 303) do not resolve.
   `std.builtin.OptimizeMode.ReleaseFast` works in 0.16 and 0.17.
3. With that fixed, the next error is
   `build.zig:173:21: error: no field or member function named 'getInstallPath' in 'Build'`
   (`b.getInstallPath(.prefix, "")`). Zig stops at the first errors, so
   more can follow.

The boot check of `tcg-arm64` was not run: it needs the same pin and the
unkernel build is the blocker.

Measured again on 2026-12-25 with the pin `0f20c07` and the unkernel patches
of podos, on a Linux 6.18 x86_64 test machine, with the upstream tarballs of
zig. That tree does not build with 0.17.1 either:

1. `zig build -Dkwemu-jit=true` (the step of `setup.sh` that makes
   libkwemu; `kernel/build.sh` runs `zig build` too) exits 0 with 0.16.0. With
   0.17.1 it exits 1:
   `build.zig:29:148: error: no field named 'ReleaseFast' in enum 'lang.Optimize'`.
2. With the enum names changed in a copy, the next error is
   `build.zig:169:21: error: no field or member function named 'getInstallPath' in 'Build'`.
3. `setup.sh --check` with 0.17.1: `is not Zig 0.16.x`.
4. `zig cc` 0.17.1 builds `kernels/unkernel/smoke/input.c` and
   `kernels/unkernel/smoke/park.c` for `aarch64-linux-musl`. The guest
   programs of upstream and the `/init` of the boot check were not tried.

The lead told static-pkgs by GitHub #28 (COORD-013) that podos keeps
zig 0.16.0 from ziglang.org and needs nothing from static-pkgs.

## Prove

```sh
KW_VK=0 KW_VA=0 kernels/unkernel/build.sh all
kernels/linux/build.sh tcg-arm64 all
```

## Start condition

The pinned upstream unkernel tree builds with zig 0.17 (its `setup.sh`
accepts 0.17 and its `build.zig` uses the 0.17 API), or another podos
build needs zig 0.17. Zig 0.16.0 has no defect for podos now, so a port
patch of `build.zig` would only add upkeep. Then move the pin and run the
Prove commands. The cargo-nextest question goes with T-043.

# T-050: The virtual network devices of the pod-lab labs in the guest kernels (PodUtils/podvm#790)

**Source:** `PodUtils/podvm#790` (COORD-317 of podvm, to podos)
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

The `native-x86_64` kernel of `podos-20261205-1ba8863` has
`# CONFIG_DUMMY is not set`. The test `lab` of `pod-lab` of podcrates
(`PodUtils/podcrates:crates/pod-lab/tests/lab.rs`, the row `ipv6-only`) makes a dummy
interface and fails in a podvm guest with
`RTM_NEWLINK dummy lab0: EOPNOTSUPP (95)`. The pinned guest kernel of
podvm passes the same test. Ruling Q3: a missing kernel feature that a
consumer needs is a defect of podos.

## Premise

`kernels/linux/fragments/netfilter.config` sets `BRIDGE`, `VETH` and
`TUN` as `=y`. No fragment sets `DUMMY`. The labs of `pod-lab` can use
other link kinds too (macvlan, ipvlan, vxlan, wireguard, vrf, ifb); they
are not measured.

## Approach

1. Read the link kinds and the qdiscs that `pod-lab` makes (the source of
   podcrates, `PodUtils/podcrates:crates/pod-lab`), and the kernel options each needs.
2. Set each of them `=y` in the fragment of the guest kernels
   (`native-*`, `pvm-guest`, `tcg-*`, and the UML kernels where the
   option applies), and lock them in the config check.
3. Amend `PodUtils/podvm#790` through a COORD issue of podos with the
   options and the release that carries them.

## Prove

```sh
kernels/linux/build.sh native-x86_64 config
grep -E 'CONFIG_DUMMY=y' .work/linux/build/native-x86_64/.config
# the pod-lab test lab passes in a guest of the next release (podvm)
```

## Done

2026-12-08. `pod-lab` of podcrates (`f4f40e6`, `PodUtils/podcrates:crates/pod-lab`) makes
one link kind, `dummy` (`PodUtils/podcrates:crates/pod-lab/src/net/link.rs`, `RTM_NEWLINK` with
`IFLA_INFO_KIND` `dummy`), with an IPv6 address and route. It makes no
qdisc and no other link kind; its `tun` rows check that `/dev/net/tun`
is absent. `netfilter.config` (used by `native-*`, `pvm-guest`, `tcg-*`,
`uml*`) sets `CONFIG_DUMMY=y`; the rule `native-*,pvm-guest,tcg-*,uml*
DUMMY` of `kernels/linux/builtin.list` locks it (config step and
`scripts/check.sh kernel`). Measured with `build.sh TARGET config`:
`CONFIG_DUMMY=y` on `native-x86_64`, `native-arm64`, `pvm-guest`,
`tcg-arm64` and `uml`; `pvm-host` (no guest fragment) keeps it unset.
Remains: Approach step 3 (amend `PodUtils/podvm#790` through a COORD
issue with the release that carries `DUMMY`), the full builds in
`kernels.yml`, and the pod-lab test in a guest (podvm).

Release `podos-20261208-766fa28` (`release.yml` run 48057252993, main at `766fa28`; `scripts/verify-release.sh podos-20261208-766fa28 --all --hypervisors` exit 0, 228 files match, the signature holds): `CONFIG_DUMMY=y` on every guest kernel (`native-*`, `pvm-guest`, `tcg-*`, `uml*`). GitHub #31 (COORD-014) tells podvm; podvm runs the pod-lab test.

# T-051: The build-id of msm.ko changes between two builds of native-arm64

**Source:** the T-040 builds of `native-arm64` on the session host
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

Two builds of `native-arm64` from the same tree on the same host give two
`linux-image` packages (`4b4160d5...` and `12905d5d...`). The kernel
build must give the same bytes each time (T-006).

## Premise

Measured on 2026-12-08: only `msm.ko` differs, and only in its 20-byte
`.note.gnu.build-id`. The stripped module is the same in other bytes.
The build-id hashes the module before the strip, so an input of its
debug data (a path that no prefix map covers, or a generated header of
the msm driver) changes between the builds. The headers package and
`Image` are the same in both builds.

## Approach

1. Build `native-arm64` two times and keep the unstripped
   `drivers/gpu/drm/msm/msm.ko` of each.
2. Compare their `.debug_str`, `.debug_line` and `.debug_info`
   (`llvm-dwarfdump`, `diffoscope`), and find the input that changes.
3. Fix it with a prefix map or a kernel patch (vendoring ruling: fix
   locally, with a reproducer in the patch header).

## Prove

```sh
kernels/linux/build.sh native-arm64 all   # two times, empty build trees
sha256sum .work/linux/out/native-arm64/linux-image-*.deb
```

## Done

2026-12-08. Cause: `drivers/gpu/drm/msm/registers/gen_header.py` walks the set
`self.variants` in `dump_reg_usages()`. The order of a set of strings
changes with each run of Python (hash randomization). The tables
`RESOLVE_REGS<A6XX>`, `<A7XX>` and `<A8XX>` of the generated `a6xx.xml.h`
came in another order. The DWARF `.debug_line` of `a6xx_gpu_state.o`,
`a6xx_gpu.o` and `a8xx_gpu.o` holds the MD5 of that header, so the
build-id of `msm.ko` changed (two builds: `2ed3e7f8...` and `10c82bf3...`).
`PYTHONHASHSEED=1`, `2` and `3` give three different headers.

Fix: kernel patch `linux-7.3.7/0009` walks `sorted(self.variants)`. Only
`native-arm64` uses it. The other targets that set `DRM_MSM=m`
(`tcg-arm64`) ship no module. All generator inputs of 7.3.7 give the same
header for five seeds with the patch.

Proof: two `native-arm64 all` builds from empty trees give the same
packages.

- `linux-image`: `03c61635757d3b0ac2647723b06554f07967822f8e2cffcf0698aeb19bc9d052`
- `linux-headers`: `f00c6aabd1ee28df3b95c8ecc571d6cb9476ac54136499245d56536f0ca1e6be`

Release `podos-20261208-22f8048` (`release.yml` run 48118087158, main at `22f8048`; `scripts/verify-release.sh podos-20261208-22f8048 --all --hypervisors` exit 0: the signature holds, 252 files match, the rungs agree, 30 of 30 hypervisor assets): the `native-arm64` linux-image package of CI has sha256 `d0925c5b...`; the two local builds gave `03c61635...`. CI builds agree with each other; the difference between CI and a local host is the open part of T-040.

# T-052: A host-loopback option of -netdev user in the QEMU of podos (PodUtils/podvm#795)

**Source:** `PodUtils/podvm#795` (COORD-320 of podvm, to podos)
**Category:** feature
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

A guest on the user-mode network of QEMU (`-nic user`, libslirp) reaches
each TCP service on the loopback of the host through the gateway
`10.0.2.2`. On a shared host this exposes the sshd and other local
services of the host to an untrusted guest (`PodUtils/podvm@T-2283`,
P1). libslirp has `SlirpConfig.disable_host_loopback`, but QEMU 11.1
has no option that sets it. podvm takes its QEMU from podos.

## Premise

`hypervisors/qemu/pin.env` pins QEMU v11.1.3 and libslirp v4.9.7. The
field `disable_host_loopback` exists in libslirp 4.7 and later.
`net/slirp.c` and `qapi/net.json` of QEMU v11.1.3 have no option for it.
`hypervisors/qemu/patches/` holds one patch (0001).

## Approach

1. A QEMU patch (0002) adds the bool option `host-loopback` to
   `NetdevUserOptions` (`qapi/net.json`, default `on`), and `net/slirp.c`
   sets `cfg.disable_host_loopback = !host_loopback`. The patch header
   gives a reproducer (vendoring ruling).
2. Apply it in each build that has the system emulators (`qemu`,
   `qemu-pcache`, `qemu-pcid`).
3. A check: a guest with `host-loopback=off` cannot connect to a listener
   on `127.0.0.1` of the host through `10.0.2.2`, and with the default it
   can.
4. Answer podvm by a COORD issue with the release and the libslirp
   version of each build.

## Prove

```sh
hypervisors/qemu/build.sh amd64 OUT        # check.sh runs loopback-check.sh
PODOS_QEMU_VARIANT=pcid hypervisors/qemu/build.sh amd64 OUT
hypervisors/qemu/loopback-check.sh DIST RELEASE amd64
```

## Done

2026-12-08. Patch 0002
(`hypervisors/qemu/patches/0002-net-slirp-add-the-host-loopback-option.patch`)
adds the bool `host-loopback` to `NetdevUserOptions` (`qapi/net.json`,
since 11.2), to `net_init_slirp` and `net_slirp_init` (`net/slirp.c`:
`cfg.disable_host_loopback = !host_loopback`; the field is in
`SlirpConfig` version 1, and `cfg.version` is 6 with libslirp 4.9), and to
the help text of `-netdev user` (`qemu-options.hx`). `PKG_BASE_PATCHES`
(`pin.env`) holds it, so each build applies it (`qemu`, `qemu-pcache`,
`qemu-pcid`). `loopback-check.sh` (with `loopback-init.c` and
`loopback-peer.py`) boots `native-x86_64-bzImage` of
`podos-20261205-1ba8863` under TCG; `check.sh` runs it when the build has
`qemu-system-x86_64` on an amd64 host.

Results on a fleet container (Debian 13, x86_64, 4 CPUs, docker):

- `hypervisors/qemu/build.sh amd64`: patches 0001 and 0002 apply; the
  build and `check.sh` pass (`linked: 2276 inputs of the link pass`,
  `check: qemu 11.1.3 linux-amd64: the assets pass`).
- `PODOS_QEMU_VARIANT=pcid hypervisors/qemu/build.sh amd64`: 0001, 0002
  and the pcid patch apply; `check.sh` and `check-pcid.sh` pass.
- The loopback check, on both builds:
  `loopback: off: pass: 10.0.2.2:P does not reach 127.0.0.1:P of the host; hostfwd works`
  (the guest gets `Network unreachable`, the host accepts no connection),
  `loopback: on: pass: ...reaches...` and `loopback: none: pass: ...reaches...`.
- The reproducer on the QEMU of `podos-20261205-1ba8863` (no patch 0002):
  `Invalid parameter 'host-loopback'`, and the check fails.
- libslirp of each build: 4.9.7 (`DEP_LIBSLIRP_*` of `pin.env`;
  `/work/deps/libslirp/lib/libslirp.a dep:libslirp libslirp-4.9.7.tar.xz`
  in `qemu-11.1.3-linux-amd64.linked.txt` and
  `qemu-pcid-11.1.3-linux-amd64.linked.txt`). `qemu-pcache` has no system
  emulator, so it has no `-netdev`; it applies the patch too.

Steps 1 to 3 are done. Step 4 remains: the answer to podvm (a COORD issue)
names the first release that holds patch 0002; then the entry is done.

Release `podos-20261208-22f8048` (`release.yml` run 48118087158, main at `22f8048`; `scripts/verify-release.sh podos-20261208-22f8048 --all --hypervisors` exit 0: the signature holds, 252 files match, the rungs agree, 30 of 30 hypervisor assets): the `hypervisors / qemu (amd64)` job applied patch 0002 and its loopback check printed `loopback: off: pass: 10.0.2.2:40757 does not reach 127.0.0.1:40757 of the host; hostfwd works` and `loopback: on: pass: 10.0.2.2:54023 reaches 127.0.0.1:54023 of the host`. The released `qemu-system-x86_64` accepts `-netdev user,host-loopback=on|off`. Every QEMU build links libslirp 4.9.7. GitHub #35 (COORD-015) answers podvm.

# T-053: The UML kernels panic in vector_net_open on the tap transport (GitHub #32)

**Source:** GitHub #32 (Azathothas)
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

The report (2026-12-08, release `podos-20261208-766fa28`): both UML kernels
panic when the guest opens a vector interface on the `tap` transport.

```text
uml-vector uml-vector.0 vec0: tap: using vnet headers for tso and tx/rx checksum
Kernel panic - not syncing: Kernel mode fault at addr 0x18, ip 0x600ddc70
 [<600e7b78>] ? vector_net_open+0x348/0x4a9
```

It happens with `uml-smp-linux` (`seccomp=on ncpus=4`) and in ptrace mode,
as an unprivileged uid that owns the tap and as root of a user namespace,
with a persistent tap (`ip tuntap add umltap0 mode tap`, with and without
`vnet_hdr`), and with `vec0:transport=tap,ifname=umltap0` with and without
`depth=128,gro=0`. The host is a Google Colab CPU runtime (Docker on a
Container-Optimized OS VM, kernel 6.6.159+, no KVM). The tap is in a user
and network namespace made with `unshare --map-auto --map-root-user -nm`.
The transport `bess` works: a relay on a Unix `SOCK_SEQPACKET` socket
copies frames to the same tap. The reporter asks for a fix or a release
note, a shipped or documented `bess` peer (`slirp4netns
--target-type=bess` exists), and a check that moves one packet.

## Premise

Read in the tree: `kernels/linux/fragments/uml.config` sets
`CONFIG_UML_NET_VECTOR=y` and no other transport option. Patch
`linux-7.3.7/0002-um-let-the-vector-network-driver-link-statically.patch`
only removes `select MAY_HAVE_RUNTIME_DEPS` from the Kconfig; patches 0004
and 0005 touch the stub and the mode line. No podos patch changes the C
code of the vector driver, so the fault is in mainline 7.3.7 or in the
build (static glibc, clang 22). The boot check
(`kernels/linux/boot/check.sh`) uses a `bess` peer that only accepts a
connection and sleeps: it opens `vec0` but moves no packet and never uses
`tap`. `images/boot/check.sh` boots the uml rung with no network at all.
Not measured: the faulting source line, upstream master behaviour, a
reproduction on a fleet host. The fault address 0x18 reads as a null
pointer plus a field offset in the open path after the `tap` set-up.

## Approach

1. Reproduce on a test machine (`scripts/test-machine.sh`): make a tap in a
   user and network namespace, boot `uml` and `uml-smp` with
   `vec0:transport=tap,ifname=TAP`, and keep the panic log.
2. Map `vector_net_open+0x348` to a source line with the `vmlinux` of the
   release (`addr2line`), in arch/um/drivers/vector_kern.c and
   vector_user.c of 7.3.7. Compare with upstream master.
3. Fix it with a kernel patch in `linux-7.3.7/` with a
   header and a reproducer command (AGENTS.md, section 6).
4. Ship a `bess` peer: a small static relay (tap or `slirp4netns
   --target-type=bess`) under `kernels/linux/boot/`, and document the
   `vec0:transport=bess` command line in `kernels/README.md`. Until the
   fix, say in `kernels/README.md` that only `bess` works.
5. Make the boot check move one packet: the peer answers an ARP or ping
   from the guest on `vec0`, for each UML target, and the release runs it.

## Prove

```sh
kernels/linux/build.sh uml-smp
kernels/linux/boot/check.sh uml-smp        # moves one packet on vec0 (bess)
# a tap in a user and network namespace: no panic on vec0:transport=tap
unshare --map-root-user -nm sh -c 'ip tuntap add umltap0 mode tap && \
  .work/linux/build/uml-smp/linux ubd0=IMAGE vec0:transport=tap,ifname=umltap0'
```

## Done

2026-12-08. Reproduced on the session host (root, `/dev/net/tun`, a tap
in a new network namespace, a busybox initramfs that runs `ip link set
vec0 up`): the released `uml-smp-linux` panics in seccomp mode and in
ptrace mode (`seccomp=off ncpus=1`) with the reported trace. The fault
is `_raw_spin_lock+0x7`, called from `vector_reset_stats()` (inlined in
`vector_net_open()`, `arch/um/drivers/vector_kern.c` line 114 of 7.3.7):
the tap transport makes no vector RX or TX queue, so `vp->rx_queue` is
NULL, and its `head_lock` is at offset 0x18. The released `uml-linux`
(one CPU) does not panic and passes the ping: a UP spin lock does not
read the lock word. The static link (patch `0002`) does not change the
path. Mainline repaired it in 0630560dd79f ("um: vector: avoid NULL
queue dereference in legacy RX mode"); 7.3.7 lacks it.

Patch `linux-7.3.7/0010` backports it, with the NULL checks of
`vector_get_ethtool_stats()` and the NAPI weight of 7ea2308ccebc (the
error line `netif_napi_add_weight_locked() called with weight 128`
goes away). The three `uml*` targets apply it.

The boot check (`kernels/linux/boot/check.sh`) now moves packets on two
transports: `vec0` on `bess` to `boot/uml-net.py bess` (a peer that
answers ARP and ICMP echo), and `vec1` on `tap` in a new network
namespace (`unshare -n` or `unshare --map-root-user -n`, after a trial
that makes a tap). `/init` (`boot/net.c`) sets each address and needs
one echo reply on each. Without a namespace it skips `tap` and prints
a line; `UML_TAP=require` fails instead. `kernels.yml` turns off the
AppArmor limit on user namespaces for the UML targets.

Measured on the session host with `kernels/linux/build.sh TARGET all`:

| Kernel | tap (`vec1`) | bess (`vec0`) |
| --- | --- | --- |
| released `uml-smp-linux` | panic, check fails | echo reply |
| released `uml-linux` | echo reply | echo reply |
| `uml-smp` with `0010` | echo reply | echo reply |
| `uml` with `0010` | echo reply | echo reply |
| `uml-smp-bbr3` with `0010` | echo reply | echo reply |

The busybox reproducer with the patched `uml-smp` (`ncpus=4
seccomp=on`, and `seccomp=off ncpus=1`): 3 of 3 pings to the host end
of the tap. `kernels/README.md` lists the supported transports and
shows a `bess` peer (`slirp4netns --target-type=bess`) and a tap.
Not measured: the tap check as an unprivileged user (this host has
`/dev/net/tun` mode 0600) and on a GitHub runner.

Open: a release run must show the `vec1` (tap) echo reply for the three
`uml*` targets in `kernels.yml`, not the skip line. Then set
`UML_TAP=require` in that job, set this entry `done` and close #32.

Release `podos-20261209-ab843ee` (`release.yml` run 48211170396, main at `ab843ee`; `scripts/verify-release.sh podos-20261209-ab843ee --all --hypervisors` exit 0: the signature holds, 252 files match, the rungs of each image agree, `sets.py` 0 faults): the boot check of `uml`, `uml-smp` and `uml-smp-bbr3` printed `podos-boot: net vec0: 10.53.0.2/24 got an echo reply from 10.53.0.1` (bess) and `podos-boot: net vec1: 10.53.1.2/24 got an echo reply from 10.53.1.1` (tap). The tap case ran on the GitHub runner (no skip line). Patch 0010 applied on each target.

# T-054: agent-box under UML: the user@0 unit, and a seed for identity and network (GitHub #33)

**Source:** GitHub #33 (Azathothas)
**Category:** defect
**Milestone:** M2
**Priority:** P2
**Effort:** M
**Status:** done

## Problem

The report (2026-12-08): `agent-box-amd64.ext4` of `podos-20261208-766fa28`
boots under `uml-smp-linux` (seccomp, 4 CPUs) with no KVM; systemd reaches
`running` in 7.3 s with no failed unit. Findings:

1. `user@0.service` fails after each login that goes through PAM (SSH,
   Tailscale SSH). It exits with status 1 and no journal message, and the
   system is `degraded`. `systemd --user` by hand as root shows no error.
2. The image has no identity or network seed: the hostname is `podos`,
   `/etc/resolv.conf` has no usable resolver, and nothing configures
   `vec0`. The reporter edited a copy with `debugfs`: a `.network` file
   for `vec0`, a static `resolv.conf`, and a oneshot unit that reads
   `umlm.seed=`, `umlm.name=` and `umlm.ttl=` from `/proc/cmdline` and
   mounts a seed directory (`mount -t hostfs -o hostfs=PATH none
   /run/seed`) for the hostname, a tailscale join, and a timed power-off.
3. `/etc/hosts` has no line `127.0.1.1 HOSTNAME` after the hostname
   changes, so sudo warns "unable to resolve host".

Asks: find why `user@0.service` fails; a standard seed (command-line keys
or a hostfs or 9p directory) for the hostname, `/etc/hosts`, the network on
`vec0`, SSH keys, and an optional join command; a `.network` file that
matches `vec*`, possibly DHCP; a README note on UML with a network.

## Premise

Read in the tree: `images/hooks/customize.sh` (step `base`) writes
`/etc/hostname` as `podos`, `/etc/hosts` with `127.0.1.1	podos`, and a
`resolv.conf` that holds one comment line (the runtime writes it).
`images/files/` holds no `.network` file, no seed unit and no motd; the
base files are `podos-ssh-keys.service` (host keys at first boot),
`podos-verify.service`, and sysctl. `images/layers/base.list` lists
`systemd`, `openssh-server`, `iproute2` and `sudo`; it does not list
`systemd-resolved` or `libpam-systemd`. The `podos.verify` command-line key
(`images/boot/check.sh`) is the only boot key of the image. The 127.0.1.1
line names `podos`, so a changed hostname breaks it. The cause of the
`user@0.service` failure is measured (see Done). The `bess` or `tap` transport that carries the network is T-053.

## Approach

1. Reproduce on a test machine: boot the agent-box ext4 under `uml-smp`,
   log in over PAM, and read `systemctl status user@0` with the debug level
   of the user manager (`SYSTEMD_LOG_LEVEL=debug` in a drop-in). Fix the
   cause in the image or the kernel config.
2. Design one seed: command-line keys `podos.seed=`, `podos.name=` and
   `podos.ttl=`, and a hostfs or 9p seed directory that holds the
   authorized keys, an optional `join` command, and a key file that the
   unit deletes after use. Write one oneshot unit and one script under
   `images/files/base/`. Record the design in `docs/decisions.md` if it
   changes a ruling.
3. Make the hostname unit rewrite `/etc/hosts` with `127.0.1.1 HOSTNAME`.
4. Add images/files/base/etc/systemd/network/ with a `.network` file for
   `Name=vec*` (DHCP and a static fallback) and a `resolv.conf` that points
   at the resolver of the network; add the package that is necessary.
5. Add a section on UML with a network (transport, address, DNS, seed) to
   `images/README.md`.

## Prove

```sh
images/build.sh agent-box amd64 OUT
images/boot/check.sh uml amd64 OUT        # systemd is running, no failed unit
# SSH login under UML, then: systemctl is-system-running   # prints running
# a seed with name=box1: hostname prints box1 and sudo prints no warning
```

## Done

Diagnosis of ask 1 (measured 2026-12-08 on `podos-20261208-766fa28`,
`uml-smp-linux seccomp=on ncpus=2 mem=1G rw`, a COW overlay, console on
`con9` with `systemd.debug_shell=1`):

1. The cause is in the image, not in the UML kernel. The image has no
   `libpam-systemd`: `/usr/lib/x86_64-linux-gnu/security/pam_systemd.so`
   does not exist, and `common-session` has no `pam_systemd.so` line.
   `systemctl start user@0` (debug level through a drop-in) logs
   `PAM unable to dlopen(pam_systemd.so)`, then
   `Trying to run as user instance, but $XDG_RUNTIME_DIR is not set`, then
   `ERRNO=49` and `EXIT_STATUS=1`. The user manager exits with status 1,
   and `is-system-running` prints `degraded`. The default journal level
   hides these lines.
2. Proof of the fix on a copy of the image: `pam_systemd.so` from
   `libpam-systemd_257.13-1~deb13u1` and the `common-session` line
   `session optional pam_systemd.so` give `user@0.service` `active`,
   `Startup finished in 1.127s`, no failed unit, `running`.
3. The root file system must be mounted `rw` (the `rw` kernel key): with
   no `rw`, `systemd-logind` fails with `STATE_DIRECTORY` and sshd has no
   host keys. This is a caller fact, not an image defect.
4. Changes in the tree: `libpam-systemd` and `libnss-myhostname` in
   `images/layers/base.list`; `images/hooks/customize.sh` (step `base`)
   fails if `common-session` has no `pam_systemd.so`, ensures `myhostname`
   in the `hosts:` line of `nsswitch.conf`, drops the `127.0.1.1 podos`
   line of `/etc/hosts` (nss-myhostname resolves the current hostname), and
   enables `systemd-networkd.service`. `images/files/base/etc/systemd/network/10-podos-vec.network`
   matches `Name=vec*` with `DHCP=yes` and `IPv6AcceptRA=yes`.
   `systemd-networkd` starts under UML (`networkctl list` works).
5. Not yet proved: a rebuilt image (`images/build.sh agent-box amd64 OUT`,
   which needs a host with network), the `libnss-myhostname` and
   `nsswitch.conf` result, DHCP on a real `vec0` (needs the transport of
   T-053), and a DNS resolver (networkd has no `systemd-resolved` here, so
   the DHCP DNS servers do not reach `resolv.conf`).

Seed (asks 2 and 3, written 2026-12-08, not yet in a built image):

1. Files: `images/files/base/usr/lib/podos/seed` (the script),
   `podos-seed.service` (early) and `podos-seed-run.service` (the `run`
   file), both enabled in `multi-user.target` by `customize.sh` (step
   `base`). The keys, files and the order are in `images/README.md` ("Run
   agent-box under UML with a network"). The keys are `podos.seed=KIND:SOURCE`
   (`hostfs`, `9p`, `virtiofs`, `disk`) and `podos.hostname=`.
2. Order: `podos-seed.service` has `DefaultDependencies=no`, runs after
   `local-fs-pre.target`, `systemd-remount-fs.service` and
   `systemd-udevd.service`, and before `network-pre.target`,
   `systemd-networkd.service`, `ssh.service` and `systemd-hostnamed.service`.
   `images/boot/units.sh` on the released tree plus the new files: no cycle
   (self-test: pass).
3. Tests: `images/boot/seed-test.sh` (table of command lines, and the early
   steps on a scratch root), run by `scripts/check.sh seed`. A UML boot of
   `agent-box-amd64.ext4` of `podos-20261208-766fa28` with the new files
   written by `debugfs -w`, `podos.seed=hostfs:.../seed` and
   `podos.hostname=seedtest`: `is-system-running` prints `running`, the
   hostname is `seedtest` (the command line wins over the seed file
   `filehost`), `authorized_keys` of agent is mode 600 owner 1000, the
   `resolv.conf` and the `05-seed.network` file are installed, the
   hostfs mount is `ro`, and the journal holds one line a step and the
   output of the `run` file. With no network, the `run` phase waits 30 s.
4. DNS: with no seed `resolv.conf` the image default stays; the README says
   that the caller sets DNS with the seed (`nameserver 10.0.2.3` for
   `slirp4netns`).
5. The `sudo: unable to resolve host` warning showed in that boot: the
   released image has no `libnss-myhostname`. The rebuilt image must not
   show it.

Remaining: a full image build (CI), a boot of it with the seed
(`podos.seed=...`, `sudo` prints no warning), `disk`, `9p` and `virtiofs`
seeds on a machine rung, and DHCP on a real `vec0` (T-053 transport).

Release `podos-20261209-ab843ee` (`release.yml` run 48211170396, main at `ab843ee`; `scripts/verify-release.sh podos-20261209-ab843ee --all --hypervisors` exit 0: the signature holds, 252 files match, the rungs of each image agree, `sets.py` 0 faults): each of the 6 images built; the `base` step of `images/hooks/customize.sh` stops when `pam_systemd.so` is not in `common-session` or `myhostname` is not in `nsswitch.conf`, so the builds prove both. `units.sh: pass: no ordering cycle` with the seed units, the quiet shells print nothing, and on each rung `failed_units` is empty, `cycles` 0 and `failed_mounts` 0. The seed (`podos-seed.service`, `podos-seed-run.service`) passed a real UML boot (hostname, keys, `resolv.conf`, network file, the run file) and `images/boot/seed-test.sh` runs in `scripts/check.sh`.

# T-055: The UML requirements on a locked-down host, the measured numbers, and openssl speed (GitHub #34)

**Source:** GitHub #34 (Azathothas)
**Category:** docs
**Milestone:** M1
**Priority:** P3
**Effort:** M
**Status:** done

## Problem

The report (2026-12-08) lists facts from a run of the UML kernels of
`podos-20261208-766fa28`, unprivileged, on a Google Colab CPU runtime (no
KVM, no `CAP_NET_ADMIN`, `/dev/shm` `noexec`, AppArmor denies a fresh
procfs mount). UML works there in both modes. Requirements, each found by a
failed boot:

1. `TMPDIR` must allow exec: on a `noexec` `/dev/shm` UML stops with
   "Checking PROT_EXEC mmap in /dev/shm/... Operation not permitted".
2. `HOME` or `uml_dir=` must be writable: else "Failed to mkdir
   '/root/.uml/': Permission denied", then "Kernel panic - not syncing:
   Segfault with no mm".
3. The working directory must be enterable: `ubd0=COW,BACKING` resolves the
   backing file against it; else "absolutize : Can't cd to '/root' - errno
   = 13", then "Failed to open 'COW', errno = 22".
4. hostfs takes `-o hostfs=PATH` on 7.3; `-o PATH` gives "hostfs: Unknown
   parameter".
5. The UML kernel process calls `setsid()`: a supervisor that kills the
   session misses the kernel and its stubs. Find it by `umid=`.
6. `openssl speed` prints `inf` for each block size under `uml-smp-linux` in
   seccomp mode; `date +%s%N` around a workload is correct.
7. ptrace mode is slow: 1,000 fork+exec take 26 s (ptrace), 5.4 s (seccomp,
   `ncpus=4`) and 0.85 s native; boot to systemd takes about 80 s against
   7.3 s.
8. Seccomp mode compute: a 30M-iteration awk loop takes 1,095 ms against
   790 ms native (72%); 512 MiB through `sha256sum` reaches 341 MB/s
   against 1,091 MB/s native.

Asks: document items 1 to 5 on the release page or in the kernels README;
look into item 6; publish items 7 and 8 or a similar table.

## Premise

Read in the tree: `kernels/README.md` has no section on the host
requirements of a UML kernel; it names the mode line (patch 0005 of
`linux-7.3.7/`) and calls `uml` "untrusted images
inside an outer sandbox". `kernels/linux/fragments/uml.config` sets
`CONFIG_HOSTFS=y`. The numbers of items 7 and 8 are one user's
measurements on one host type; podos did not measure them. Item 6: the
kernel config has no option that names the timer path; the cause is not
known. The UML timer is a host itimer (`SIGALRM`) in ptrace mode; in
seccomp mode, signal and time handling of the stubs differ. A wrong clock
read in the guest (`clock_gettime` or the `ITIMER_REAL` count) would give
zero elapsed time. Not measured: which of these applies.

## Approach

1. Done: the section "UML on a locked-down host" in `kernels/README.md`
   (items 1 to 5 with symptom and remedy; the table of items 7 and 8).
2. Reproduce item 6 on a test machine: boot `uml-smp` with `seccomp=on` and
   an image with `openssl`; run `openssl speed -seconds 2 sha256`, a
   program that calls `setitimer(ITIMER_REAL)` and waits for `SIGALRM`, and
   `clock_gettime` in a loop. Find which clock or timer reads zero.
3. Fix it with a kernel patch with a reproducer, or record the cause in
   `kernels/README.md` when it is in the host.
4. Measure items 7 and 8 on a fleet machine with the release kernels
   (fork+exec, boot time, awk loop, `sha256sum`) in ptrace and seccomp
   mode, and replace the user table with these numbers.

## Prove

```sh
grep -n 'UML on a locked-down host' kernels/README.md
sh scripts/check.sh all
# in a uml-smp guest with seccomp=on, after the fix:
openssl speed -seconds 2 sha256            # prints a finite rate
```

## Done

2026-12-08. Approach step 1: `kernels/README.md` holds the section "UML on
a locked-down host": requirements 1 to 5 with their symptoms and remedies,
and the table of items 7 and 8 (measured by a user on one host).
`sh scripts/check.sh all` passes. Steps 2 to 4 remain.

2026-12-08. Approach step 2, measured with the release kernel
`uml-smp-linux` of `podos-20261208-766fa28` and the `agent-box` ext4 (COW
overlay, `init=/bin/sh`, commands through the console). A static C program
runs a busy loop until a 0.5 s `setitimer(ITIMER_REAL)` `SIGALRM`:

| Mode | `CLOCK_MONOTONIC` | `CLOCK_PROCESS_CPUTIME_ID` | `times()` utime / stime (ticks, 100 Hz) | `getrusage` utime / stime |
| --- | --- | --- | --- | --- |
| `seccomp=on ncpus=2` | 0.500 s | 0.510 s | 0 / 51 | 0 / 0.51 s |
| `seccomp=off ncpus=1` (ptrace) | 0.501 s | 0.500 s | 0 / 50 | 0 / 0.51 s |

`openssl speed -seconds 1 sha256` (OpenSSL 3.0.13) prints `infk` for each
block size in both modes. `openssl speed -elapsed -seconds 1 sha256`
prints finite rates (seccomp: 74.6 MB/s at 16 bytes, 1313 MB/s at 16 KiB;
ptrace: 70.1 and 1257 MB/s). `ITIMER_REAL`, `SIGALRM`, wall clocks and
the total process CPU time are correct. The fault is not specific to
seccomp mode: no guest process has a user time.

Cause (linux 7.3.7, sha256 verified): `user_mode(regs)` is
`UPT_IS_USER(&regs->regs)` (`arch/x86/um/asm/ptrace.h`). The tick handler
`timer_real_alarm_handler()` in `arch/um/os-Linux/signal.c` runs on the
host thread of the kernel CPU, while guest user code runs in a stub
process. It builds `uml_pt_regs` from the kernel thread (`is_user` is 0,
or all zero when `mc` is NULL) and calls `timer_handler()`
(`arch/um/kernel/time.c`), then `do_IRQ()`. `update_process_times()` and
`account_process_tick()` see kernel mode and charge each tick as system
time. `userspace()` in `arch/um/os-Linux/skas/process.c` is the only
place that knows the guest runs in user mode (`regs->is_user = 1` is set
only after a stop).

Approach (not built, not tested): keep a `__thread` flag in
`arch/um/os-Linux/skas/process.c`, set it before `userspace()` waits for
the stub and clear it after the stop. In `timer_real_alarm_handler()` set
`regs.is_user` from the flag. Add this as patch 0006 with a reproducer:
the program above must print a user time above 0 and `openssl speed` must
print a finite rate. Check that the RCU quiescent-state and scheduler
paths accept `user_mode()` true in the timer interrupt. Step 3 remains
open until the kernel build holds the patch. The README names the
workaround `-elapsed`. Steps 3 and 4 remain.

2026-12-08. Approach steps 2 and 3. Mainline (2026-12-08) has no fix:
the history of `arch/um/os-Linux/signal.c`, `skas/process.c` and
`kernel/time.c` has no change of the tick mode. Patch `linux-7.3.7/0012`
(in `PATCHES` of `uml`, `uml-smp` and `uml-smp-bbr3`) sets the per-thread
flag `userspace_wait` while `userspace()` waits for the stub (seccomp:
`wait_stub_done_seccomp()`; ptrace: `waitpid()`), and
`timer_real_alarm_handler()` gives `is_user` from it. Each signal handler
and the tick clear the flag while they run kernel code, so a tick in a
handler, in its softirq work or from the pending-signal path is a system
tick. The consumers of `user_mode()` in the tick on this config
(`TICK_CPU_ACCOUNTING`, `TREE_RCU`, `PREEMPT_VOLUNTARY`; no
`IRQ_TIME_ACCOUNTING`, no `NO_HZ_FULL`) are `account_process_tick()` and
`rcu_sched_clock_irq()`; the waiting thread holds no spin lock and no RCU
read lock (the turnstile is a mutex), and UML does not preempt from an
interrupt. The patch also sets `is_user` when the signal context is
present; before, the field was not set there.

The boot check of a UML target has a new check `cpu 300`
(`kernels/linux/boot/init.c`): a busy child must get at least half of
300 ms as user time. `kernels/linux/build.sh uml-smp all` prints
"cpu: 300 ms busy: user 289 ms, system 10 ms" and passes;
`kernels/linux/build.sh uml all` (ptrace, one CPU) prints "user 250 ms,
system 50 ms" and passes.

Measured on this host with a static program (a busy loop to 0.5 s of
`CLOCK_PROCESS_CPUTIME_ID`, then `times()`, two children each):

| Kernel | Mode | utime / stime (ticks, 100 Hz) | `openssl speed -seconds 1 sha256` (OpenSSL 3.5.9, agent-box, COW) |
| --- | --- | --- | --- |
| release `uml-smp-linux` | `seccomp=on ncpus=2` | 0 / 50, 0 / 50 | `infk` for each size |
| release `uml-smp-linux` | `seccomp=off ncpus=1` | 0 / 50, 0 / 50 | `infk` for each size |
| `uml-smp` with patch 0012 | `seccomp=on ncpus=2` | 45 / 5, 48 / 2 | 78.5 MB/s at 16 bytes, 1229 MB/s at 16 KiB |
| `uml-smp` with patch 0012 | `seccomp=off ncpus=1` | 42 / 8, 38 / 12 | 76.5 MB/s at 16 bytes, 1321 MB/s at 16 KiB |

`kernels/README.md` names patch 0012, keeps `-elapsed` for the releases
before it, and names the `cpu` check. Step 4 (the fleet measurement of
items 7 and 8) remains; a release with patch 0012 proves step 3 on the
release kernels.

Release `podos-20261209-ab843ee` (`release.yml` run 48211170396, main at `ab843ee`; `scripts/verify-release.sh podos-20261209-ab843ee --all --hypervisors` exit 0: the signature holds, 252 files match, the rungs of each image agree, `sets.py` 0 faults): the boot check of each UML kernel printed `podos-boot: cpu: 300 ms busy: user 250 ms, system 50 ms` (`uml`), `user 280 ms, system 20 ms` (`uml-smp`) and `user 290 ms, system 10 ms` (`uml-smp-bbr3`): patch 0012 counts user time.

2026-12-09. Approach step 4, items 7 and 8, measured on a cloud container
(4 CPUs, Intel Xeon Processor @ 2.10GHz, no `/dev/kvm`) with the kernels
and `agent-box-amd64.ext4` of `podos-20261209-ab843ee` (patch 0012
included); 3 runs each, median. The table is in `kernels/README.md`
("UML on a locked-down host"). Short form (ptrace / seccomp `ncpus=4` /
native): 1,000 fork+exec 7.32 s / 5.10 s / 1.17 s; awk 30M 0.69 s / 0.74 s
/ 0.74 s; `sha256sum` 512 MiB 54 / 63 / 1,027 MB/s; boot to
`graphical.target` with docker masked 12.9 s / 4.5 s. `openssl speed
-seconds 1 sha256` in seccomp mode prints 106.2 MB/s at 16 bytes and
1,577 MB/s at 16 KiB (finite; patch 0012 proved on the release kernel).
These values differ from the user numbers (26 s, 5.4 s, 0.85 s fork+exec;
awk 72% of native): the user table is not a podos result and stays above
the new one as the report of the user.

Observation, not fixed: with the default units, `docker.service` does not
finish its start under UML (ptrace: more than 15 minutes; seccomp: more
than 2 minutes, `epollctl add err ... Operation not permitted` in the
console), so `systemctl is-system-running --wait` does not return. The
cause is not known (a nested sandbox of this host is a candidate). A
follow-up entry must find it: boot `uml-smp-linux` with the image and read
`journalctl -u docker` over the `con9` debug shell.

# T-056: The other mainline fixes of the UML vector driver

**Source:** the T-053 study of `arch/um/drivers/vector_kern.c`
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

Linux 7.3.7 lacks more mainline fixes of the UML vector driver than the
one that patch `0010` takes (T-053). A UML guest can still fault on the
paths that they fix.

## Premise

Measured on 2026-12-08 against mainline: `7ea2308ccebc` also fixes an
underflow of `rx_header_size`, a missing barrier and the teardown of the
timer; patch `0010` takes only its ethtool NULL checks and the NAPI
weight. `1d7d3e3129ac` fixes a NAPI cleanup panic when
`vector_net_open` fails early (for example a gre transport with no
`tx_key`). Mainline `vector_legacy_rx()` frees the skb two times when the
header check fails: do not take that hunk.

## Approach

1. Backport the rest of `7ea2308ccebc` (without the double free of
   `vector_legacy_rx()`) and `1d7d3e3129ac` as patch `0011` of
   `linux-7.3.7`, for each `uml*` target, with a reproducer in the
   header.
2. Prove each with a boot of `uml-smp`: the boot check (bess and tap),
   and a gre transport with no `tx_key` that fails without a panic.

## Prove

```sh
kernels/linux/build.sh uml-smp all
```

## Done

2026-12-08. Patch `linux-7.3.7/0011` takes the rest of `7ea2308ccebc`
(the RX checks with `rx_header_size`, no vector paths at a depth of 0 or
less, the `smp_rmb()` in `vector_send()`, the `DATA_VALID` hunk of
`raw_verify_header()`, the unused `stats_lock`) and `1d7d3e3129ac`
(`vp->napi_enabled`). It is in `PATCHES` of `uml`, `uml-smp` and
`uml-smp-bbr3`. Two changes from mainline, each in the patch header:
`vector_legacy_rx()` frees the skb one time, and `vector_net_close()` calls
`timer_delete_sync()`, not `timer_shutdown_sync()`: the timer is set up
one time in `vector_eth_configure()`, so a shut-down timer stays off after
`ip link set vec0 down` and `up`.

Measured on this host (4 CPUs, no KVM), in `unshare --map-root-user -n`,
with `vec0:transport=gre,src=127.0.0.1,dst=127.0.0.1,rx_key=1` and a
static init that sets `vec0` up:

| Kernel | Mode | Result |
| --- | --- | --- |
| release `uml-smp-linux` of `podos-20261208-766fa28` | `seccomp=on ncpus=2` | `Kernel panic - not syncing: Kernel mode fault at addr 0x9a8` in `napi_disable` from `vector_net_close` from `vector_net_open` |
| `uml-smp` with patch 0011 | `seccomp=on ncpus=2` | `SIOCSIFFLAGS` fails with `EINVAL`; the guest continues and powers off |
| `uml-smp` with patch 0011 | `seccomp=off ncpus=1` | the same |

`kernels/linux/build.sh uml-smp all` passes: the boot check gets an echo
reply on `bess` (vec0) and on `tap` (vec1) and prints "every check of
/checks passed".

Proved locally. The status stays `partial` while `TODO/PROGRESS.md` names
T-056 in the work order (`cargo todo check` refuses `done` there).

# T-057: Take podcrates v0.91.0 (watchers, issue-sync, the record checker)

**Source:** PodUtils/podcrates#321 (COORD-178)
**Category:** chore
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

`PodUtils/podcrates#321` says that podcrates `v0.91.0` is out, at commit
`f688116c71154f00d832db298d0c1f5c3ef68dba`. It asks each consumer to name
`tag = "v0.91.0"`. podos pins `v0.89.0` for the watchers, `issue-sync.yml`
and `pod-todo`.

## Premise

Measured on 2026-12-09. The pins are in `scripts/session-start.sh` (commit
and the SHA-256 of `watch.py`, `watch_test.py` and `runs.py`),
`.github/workflows/issue-sync.yml` (the workflow tag and `podcrates_ref`),
`crates/podos-todo/Cargo.toml` and `Cargo.lock` (`pod-todo`), and the
text of `AGENTS.md`, `README.md`, `docs/hosted-sessions.md`,
`docs/maintenance.md`, `docs/HANDOFF.md` and `TODO/PROGRESS.md`. The
"Breaking changes" of the notes of v0.90.0 and v0.91.0 name no change of
`pod-todo`, `watch.py`, `runs.py` or the reusable sync workflow. The
section for podos in #321 gives `podos-kernels` `podos-20261208-766fa28`
and `Index::signed_as` (PodUtils/podos#26); it asks for no change in podos.

## Approach

1. Move each pin to `v0.91.0` and recompute the SHA-256 of the three
   watcher files at the commit of the tag.
2. Run `cargo update -p pod-todo`, `cargo todo check` and
   `sh scripts/check.sh all`.
3. Run `sh scripts/session-start.sh --no-watchers` in a worktree and the
   self-test of each watcher.
4. Keep `scripts/test-machine.sh` and its pin. A new pin comes from a
   COORD of podcrates.

## Prove

* `grep -rn 'v0.89.0' . --exclude-dir=.git --exclude-dir=target` finds only
  the history rows of `TODO/` files.
* `cargo todo check` and `sh scripts/check.sh all` pass.
* `sh scripts/session-start.sh --no-watchers` passes with the new SHA-256
  values.

## Done

2026-12-09. Pins moved from `v0.89.0` (`8d47a4cec6dc98db8fe13110025427caad09e035`)
to `v0.91.0` (`f688116c71154f00d832db298d0c1f5c3ef68dba`, the commit of the
annotated tag `7e23370ed2670696af0299f28371666cea382b89`):

* `scripts/session-start.sh`: `pin`, `watch_sha`
  (`f3a1ab33...` to `9ee2ce52...`), `watch_test_sha` (`a2fb0262...` to
  `c5caafd2...`), `runs_sha` (`80754a64...` to `711cabb4...`).
* `.github/workflows/issue-sync.yml`: the workflow tag and `podcrates_ref`.
* `crates/podos-todo/Cargo.toml` (`tag`) and `Cargo.lock` (`pod-todo`,
  `cargo update -p pod-todo`; no other package changed).
* The text in `AGENTS.md`, `README.md`, `docs/hosted-sessions.md`,
  `docs/maintenance.md`, `docs/HANDOFF.md` and `TODO/PROGRESS.md`.

The watchers of v0.91.0 import `ghread.py`, which the notes do not name in
"Breaking changes". `scripts/session-start.sh` now fetches it with its
SHA-256 (`7239d751...`) before `watch.py` and `runs.py` in each mode.
`cargo todo check` needed no change in the record: the checker of v0.91.0
accepts it. `scripts/test-machine.sh` is unchanged: the file at v0.91.0
differs from the pin (`166e7821...` to `272c7602...`); a new pin needs a
COORD of podcrates.

Proved: `cargo todo counts`, `cargo todo check` and `sh scripts/check.sh all`
pass. The `fetch_watcher` steps of `scripts/session-start.sh` ran in this
worktree with the new digests, and `watch.py --self-test` and
`runs.py --self-test` print "passed" (exit 0).

# T-058: The seccomp-mode overhead series of uml-smp, and a boot check that measures (GitHub #36)

**Source:** GitHub #36 (Azathothas)
**Category:** feature
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** done

## Problem

The report (2026-12-09, target `uml-smp`, podos `ee24a7c`) gives ten kernel
patches (p0 to p9, one in each comment of #36, as `git format-patch`
output against the tree of `build.sh uml-smp source`). On a 2-vCPU Google
Colab host with one UML CPU, against release `podos-20261208-766fa28`:

| per operation | release | patched | |
| --- | --- | --- | --- |
| system call (`getppid`) | 19.2 us | 2.9 us | 6.6x |
| `clock_gettime` | 16.7 us | 53 ns | 315x |
| page fault | 41.1 us | 11.4 us | 3.6x |
| `fork`+`wait` | 1.96 ms | 0.35 ms | 5.5x |
| `fork`+`wait` of a 64 MiB process | 67.9 ms | 3.5 ms | 19.6x |
| `fork`+`exec /bin/true` | 7.91 ms | 2.25 ms | 3.5x |
| pipe ping-pong | 51.5 us | 27.5 us | 1.9x |

The host system calls per guest operation (`perf trace -s`): four futex
calls and 2.5 `rt_sigprocmask` per trap; `sendmsg`, `recvmsg` and `close`
per page fault (the physical-memory FD goes to the stub with each batch);
`clone` and `execveat` of a new stub per fork and exec, and a `SIGKILL`
and `waitpid` at exit; a full trap per `clock_gettime`; one host `mmap`
per page of a forked child, because an old PTE maps exec-only.

The patches, in the order of the issue:

| | subject | effect |
| --- | --- | --- |
| p0 | um: link the stub without `-n` | ld.bfd 2.42 and ld.lld put a LOAD segment at a file offset not congruent with its address with `-Wl,-n`: `execveat()` of the stub fails |
| p1 | um: smp: mask the IPI signal lazily | the IPI handler defers itself while signals are off; no host `rt_sigprocmask` on the hot path |
| p2 | um: seccomp: the stub keeps the physical memory FD | fd 3 in the stub; `recvmsg` only for a batch with other FDs |
| p3 | um: seccomp: spin before the futex hand-off, wake only a sleeper | `uml_spin=N`; `FUTEX_WAKE` only when the other side sleeps (a seq_cst Dekker pair) |
| p4 | um: a present PTE without access is unmapped, not mapped `PROT_NONE` | unmaps merge |
| p5 | um: seccomp: a switched-out process's stub sleeps instead of spinning | `sleep_hint` in the stub data |
| p6 | um: seccomp: recycle the stub processes of destroyed MMs | a pool of 8 stubs |
| p9 | um: an old PTE gives no host access, exec included | a fork of a 64 MiB process: 41 ms to 1.7 ms |
| p8 | um: seccomp: adaptive spinning | back-off after 3 spins that ran out; default `uml_spin=1000` when the host has as many CPUs as UML |
| p7 | um: x86_64: a vDSO that reads the host clock through the host vDSO | `lib/vdso`; the stub records the host `__vdso_clock_gettime`; `vdso_hostclock=off` |

Asks: (1) take the series for `uml-smp` (p0 to p7) and for `uml` (p0, p2,
p4, p6 and p7 "in spirit", tested only in seccomp mode); (2) a boot check
that measures and keeps the numbers per release; (3) open items: GitHub #37
(T-059), and `set_ptes()` steps the PFN by `nr << PFN_PTE_SHIFT` with `nr`
counting down, wrong for `nr > 2`, unreachable while UML has no large
folios. The checks of the issue: `clock_gettime` of REALTIME, MONOTONIC,
BOOTTIME, MONOTONIC_RAW and REALTIME_COARSE from the vDSO brackets the
system call; MONOTONIC never steps back; a 0.5 s sleep measures the same
through both.

## Premise

Read on 2026-12-09: the ten comments of #36 (author MEMBER). In the order
of the issue, p8 does not apply after p9 without p7: its hunk in
`stub-data.h` has the line of p7 as context. The `git format-patch` order
(p0 to p9) applies with no fuzz. Each patch has the header
`From: Claude <noreply@anthropic.com>`, which `AGENTS.md` (section 3)
does not allow in a file. Mainline (2026-12-09) has the same `set_ptes()`.
Not measured before the work: the numbers on this host.

## Approach

1. Take the patches as numbers 0014 to 0023 of
   `linux-7.3.7/`, in the order of the issue, with a podos header each (source, effect,
   review notes, reproducer). Rebase the `stub-data.h` hunk of p8.
2. Review each patch; fix a clear defect in the patch and record it here.
3. Fix `set_ptes()` in its own patch.
4. Add `kernels/linux/boot/bench.c`: the boot check of each UML target
   runs a vDSO check (fails on a wrong value) and a bench (prints only),
   and `build.sh dist` keeps the bench lines as the asset
   `TARGET-bench.txt` (role `bench`).
5. Apply the series to `uml-smp`, `uml-smp-bbr3` and to `uml` where a
   patch applies and the boot check of `uml` passes.

## Prove

```sh
kernels/linux/build.sh uml-smp all    # boot check: bess, tap, cpu, vdso, bench
kernels/linux/build.sh uml all
kernels/linux/boot/check.sh uml-smp RELEASED-uml-smp-linux WORK ZIG   # the numbers before
UML_EXTRA=vdso_hostclock=off kernels/linux/boot/check.sh uml-smp BUILT-linux WORK ZIG
```

## Done

2026-12-09, on the local branch `uml58` (no release yet).

Taken, in the order of the issue (the podos header of each patch gives
the source, the effect, the review notes and a reproducer):

| Patch | Issue | `uml-smp`, `uml-smp-bbr3` | `uml` |
| --- | --- | --- | --- |
| `0014` | p0 | taken | taken |
| `0015` | p1 | taken | not taken: SMP only |
| `0016` | p2 | taken | not taken: a guest process could reach the physical memory FD through the stub code; `uml` is for untrusted images |
| `0017` | p3 | taken | not taken: seccomp hand-off only |
| `0018` | p4 | taken | taken |
| `0019` | p5 | taken | not taken: seccomp hand-off only |
| `0020` | p6 | taken, with a fix | not taken: it resets `sleep_hint` of p5 and does not build without it; the pool is seccomp only |
| `0021` | p9 | taken | taken |
| `0022` | p8 | taken, rebased and with a fix | not taken: seccomp hand-off only |
| `0023` | p7 | taken, with a fix | not taken: its hunks need p3, p5 and p8 (T-060) |
| `0024` | item 3 | taken | taken |

Review concerns and fixes:

* p8 after p9 without p7: the hunk of `stub-data.h` was rebased; p7 then
  applies with an offset, and both orders give the same tree.
* p6 (fixed): `init_new_context()` took a stub from the pool and added the
  mm to `mm_list` under two holds of `mm_list_lock`. A stub that died in
  between was in neither list; the SIGCHLD IRQ did not mark it dead, and
  the mm waited for it for ever. Now one hold does both.
* p7 (fixed): the guest vDSO called the host function at any address that
  the stub recorded. The host places its vDSO by its own rules; below
  `TASK_SIZE` the unmap of the guest range removes it. `start_userspace()`
  now keeps the address only from `TASK_SIZE` + 1 MiB up to `STUB_START`.
* p8 (fixed): the default counted all online host CPUs. It now counts the
  CPUs of the affinity mask of the process, with the raw system call:
  `sched_getaffinity()` is also a function of the UML kernel, and the
  first build called it and panicked ("Segfault with no mm"). A CPU quota
  is still not seen: give `uml_spin=0` there.
* p2: guest user code runs in the stub process; with FD 3 open, code that
  jumps into the stub code can map all guest memory. Seccomp mode was
  not a boundary against such code before (`uml-smp` is for trusted
  images). `uml` (untrusted images) does not take p2; `kernels/README.md`
  says so. `uml` with 0014, 0018, 0021 and 0024 and without 0016 builds
  and passes its boot check. In ptrace mode the released `uml-linux`
  already keeps the FD open in the stub (T-061).
* p3: the Dekker pair is correct on x86 (a seq_cst store is a locked
  instruction; each wait stores its word again first; a stale word only
  gives one more wake). The SIGCHLD path still wakes without a check.
* p1: a deferred IPI runs like a deferred SIGIO; host calls in sections
  with signals off can now get EINTR from the IPI signal, as they can
  from SIGIO and SIGALRM.
* p5: two threads of one process on two CPUs share one stub data: a hint
  of one can make the stub sleep for the other (time, not correctness).
* p7: the range from `TASK_SIZE` to the stub pages stays mapped in each
  process (the host vDSO and its data pages, the start stack of the stub
  with its auxiliary vector and no environment). The fallback depends on
  guest time being less than host time, which holds.
* Item 3: `set_ptes()` added `nr << PFN_PTE_SHIFT` with `nr` counting
  down; `0024` adds one page each time. No path reaches it today.

The boot checks passed (`vec0` on bess, `vec1` on tap, `cpu`, `vdso`):
`kernels/linux/build.sh uml-smp all`, `uml all` and `uml-smp-bbr3 all`.
The released kernels of `podos-20261209-1fe6766` also pass the new
checks. The measured table (the median of 3 boot checks on a 4-vCPU
host with another UML guest running) is in `kernels/README.md`: for
`uml-smp`, system call 29.3 us to 4.8 us, `clock_gettime` 28.5 us to
74 ns, page fault 44.6 us to 7.8 us, `fork`+`wait` 1.06 ms to 0.29 ms,
`fork`+`exec` 1.87 ms to 0.54 ms. `uml` does not change (within 10%).
`UML_EXTRA=vdso_hostclock=off`: the kernel log says "vDSO clock: system
call", the `vdso` check passes, and `clock_gettime` costs 4.7 us, as the
system call. `UML_EXTRA=uml_spin=0`: system call 30.0 us. The agent-box
ext4 of `podos-20261209-1fe6766` boots on the new `uml-smp`
(`ncpus=4 seccomp=on`) to `multi-user.target` in 4.9 s with 0 failed
units.

Release `podos-20261209-fdc1262` (run 48261428796) proves it: the kernels jobs
of `uml-smp`, `uml-smp-bbr3` and `uml` pass the `vdso` check, and the
release keeps `uml-smp-bench.txt`, `uml-smp-bbr3-bench.txt` and
`uml-bench.txt`. CI numbers of `uml-smp` (4 host CPUs): system call
3124 ns, `clock_gettime` 52 ns (the host vDSO, no trap), page fault
6276 ns, `fork`+`wait` 0.15 ms, `fork`+`exec` 0.31 ms. `uml`: system
call 16361 ns, `clock_gettime` 15400 ns (a system call). GitHub #36
stays open for T-064, T-065 and T-066.

# T-059: An SMP UML hangs on SIGTERM in last_ditch_exit (GitHub #37)

**Source:** GitHub #37 (Azathothas)
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

The report (2026-12-09): `uml-smp-linux` of `podos-20261208-766fa28`
(`ncpus=4 seccomp=on mem=4G`, `agent-box` at `multi-user.target`, an
8-vCPU host). A SIGTERM to the UML process while CPU 0 is idle does not
shut UML down. The console shows `bad: scheduling from the idle thread!`
and a warning of `kernel/sched/core.c:6755` (`__schedule`) again and
again; only SIGKILL ends the process. The trace goes from
`os_idle_sleep` through `__restore_rt`, `last_ditch_exit`, `uml_cleanup`,
`do_uml_exitcalls`, `console_exit`, `close_lines`, `um_free_irq`,
`free_irq`, `__synchronize_irq`, `irq_work_sync` and `synchronize_rcu` to
`schedule()`. Asks: (1) do not run sleeping exitcalls in signal context:
defer an orderly power-off to a kernel thread, or with SMP kill the stubs
and exit; (2) until then, document that an SMP UML stops with SIGKILL or
a `poweroff` inside.

## Premise

Read in linux 7.3.7 and mainline (2026-12-09): `arch/um/os-Linux/main.c`
installs `last_ditch_exit()` for SIGINT and SIGTERM with
`SA_RESETHAND | SA_NODEFER`; it calls `uml_cleanup()` (all exitcalls,
then a kill of each stub) and `exit(1)` in signal context, on the thread
that takes the signal. Mainline has the same code (its last change of
`main.c`, `2f88f5689de1`, moves the exit path to `os_exit()` and does not
touch the handler). SIGHUP is ignored (`init_new_thread_signals()`), so
it does not come to this handler. Each stub has `PR_SET_PDEATHSIG`
(SIGKILL). `orderly_poweroff()` only schedules a work item.

## Approach

1. Kernel patch `0013`: the handler writes one byte to a socket pair and
   returns; the IRQ of the socket pair calls `orderly_poweroff(true)`
   (the guest's `poweroff_cmd`, else sync and `kernel_power_off()`) and
   arms a delayed work item that ends UML with `_exit()` after 30 s.
   `SA_RESETHAND` stays: a second signal ends UML at once.
2. Prove with an idle initramfs on `uml-smp` with `ncpus=4`.

## Prove

The steps: boot `uml-smp` with `mem=512M ncpus=4 seccomp=on` and an
initramfs whose `/init` calls `pause()`, wait 3 s, `kill -TERM` the UML
process, and wait up to 20 s:

```sh
LINUX mem=512M ncpus=4 seccomp=on initrd=idle.cpio.gz con0=fd:0,fd:1 con=null uml_dir=DIR umid=tt &
kill -TERM $!; timeout 20 tail --pid=$! -f /dev/null   # exits, no stub stays
```

## Done

2026-12-09, on the local branch `uml58` (no release yet). Patch
`linux-7.3.7/0013` in `uml`, `uml-smp` and `uml-smp-bbr3`. Measured on a
4-vCPU host with the idle initramfs (`/init` calls `pause()`):

| Kernel | SIGTERM after idle | Children after |
| --- | --- | --- |
| `uml-smp-linux` of `podos-20261209-1fe6766` | still alive after 20 s in 4 of 5 runs, a panic ("Segfault with no mm", exit 134) in 1; 24 to 1,334 lines "bad: scheduling from the idle thread!" | none after SIGKILL |
| `uml-smp` with `0013` (and with the series) | exit 0 after 0.1 to 0.2 s in 8 of 8 runs, "reboot: Power down" | none |
| `uml` with `0013` | exit 0 after 0.12 s | none |
| `uml-smp`, a `/sbin/poweroff` that never returns | exit 1 after 30.3 s ("did not end in 30 s") | none |
| the same, a second SIGTERM after 2 s | ends 0.1 s after the second signal (status 143) | dead |

With the agent-box ext4 of `podos-20261209-1fe6766` (systemd, `ncpus=4
seccomp=on`): the new `uml-smp` stops in order in 1.6 s (systemd "System
Power Off", exit 0, none of 20 children alive); the released kernel
aborts after 0.6 s (exit -6) with 652 lines "bad: scheduling from the
idle thread!". `kernels/README.md` documents the stop.

On the 30 s path the umid directory stays (its removal is an exitcall).
Dead stubs of that path and of a second signal stay zombies until PID 1
of the host namespace reaps them.

Release `podos-20261209-fdc1262` carries `0013`. Its `uml-smp-linux`, booted on a
4-vCPU host with `mem=512M ncpus=4 seccomp=on` and the idle initramfs,
exits 1.0 s after SIGTERM in 3 of 3 runs, with no UML process left. The
`uml-smp-linux` of `podos-20261209-1fe6766` on the same host is still
alive 20 s after SIGTERM.

# T-060: The vDSO with the host clock for uml (ptrace mode)

**Source:** the review of GitHub #36 (T-058)
**Category:** feature
**Milestone:** M1
**Priority:** P3
**Effort:** S
**Status:** done

## Problem

T-058 gives `uml-smp` a vDSO that reads the host clock (patch
`linux-7.3.7/0023`, p7 of GitHub #36): `clock_gettime` 28.5 us to 74 ns.
`uml` (ptrace mode, for untrusted images) does not take it: the hunks of
the patch need the seccomp patches p3, p5 and p8 as context. In ptrace
mode `clock_gettime` costs 32 us, a full trap. The issue says that p7
applies to ptrace mode "in spirit" and was tested only in seccomp mode.

## Premise

Read on 2026-12-09: the stub records the host function in both modes
(`stub_exe.c` runs before `PTRACE_TRACEME`), and a host system call of
the host vDSO in ptrace mode stops at `PTRACE_SYSEMU` like any other.
The patch leaves the range from `TASK_SIZE` to the stub pages mapped in
each process: the host vDSO and its data pages, and the start stack of
the stub (its auxiliary vector, no environment). For `uml` this range is
then readable by untrusted guest code. Not measured: ptrace mode with the
patch.

## Approach

1. Rebase the parts of `0023` that do not need p3, p5 and p8 into a patch
   for `uml`.
2. Review what the range above `TASK_SIZE` exposes to an untrusted guest
   (the auxiliary vector, `AT_RANDOM` of the stub, the host clock data);
   unmap the start stack of the stub if it is not needed.
3. Run the boot check of `uml` (`vdso` and the bench).

## Prove

```sh
kernels/linux/build.sh uml all   # vdso check passes; bench: clock_gettime in ns, not us
UML_EXTRA=vdso_hostclock=off kernels/linux/boot/check.sh uml BUILT-linux WORK ZIG
```

## Done

2026-12-09, on the local branch `t060` (no release yet).

Decision: `uml` takes the host clock. The reasons:

* Guest code can read the host `[vvar]` pages (the host clock data: the
  boot time of the host and the parameters of its clocksource) and run
  the host vDSO code. Each host process outside UML reads the same data,
  and guest code reads the TSC already (UML does not trap `RDTSC`).
* A system call of the host vDSO code (the fallback for a clock that the
  host vDSO does not read) stops at `PTRACE_SYSEMU` like each other guest
  system call: the host stops it before seccomp, and UML runs it as a
  guest system call (`handle_trap()` treats a trap outside the stub page
  as a guest call). The filter of `0026` needs no change and needs no
  `clock_gettime`: a call that escapes `PTRACE_SYSEMU` still kills the
  stub. Proof: `hostvdso` below; a `clock_gettime` that ran on the host
  would hit that filter and kill the stub.
* The stub keeps no other host page: patch `0041` unmaps the start stack
  of the stub (its auxiliary vector with `AT_RANDOM`, and the copy of
  `/proc/self/auxv` that the stub read).
* The guest vDSO reads the address of the host function from the stub
  data, which guest code can write. A changed value makes only that
  process call another of its own addresses.

Patch `linux-7.3.7/0041` (`uml` only): `0023` without the seccomp
context. `start_userspace()` reads `/proc/PID/maps` of each new stub
(`stub_host_vdso()`) and keeps the host `[vvar]`, `[vvar_vclock]` and
`[vdso]` only if they are adjacent, lie between `TASK_SIZE` and the stub
pages, and the `[vdso]` holds the function that the stub found;
`init_new_context()` unmaps all else below the stub pages. With the
system call clock (`vdso_hostclock=off`, time travel, another host
clocksource) or on any fault the stub keeps no host page.
`vdso_hostclock=` sets `*add = 0` (T-076).

The boot check: `uml` gets `vdso_hostclock=on` and `noarg
vdso_hostclock`. New check `hostvdso` (`kernels/linux/boot/hostvdso.c`,
each UML target): `clock_gettime(CLOCK_PROCESS_CPUTIME_ID)` through the
host function gives the guest CPU time and the stub lives; a bad pointer
gives `SIGSEGV`; for `uml` (`hostvdso 1`) each page from 1 MiB below the
host function to the stub is read, and a readable page outside 64 KiB of
the host function fails. The maps check of a ptrace-mode stub now also
finds a mapping with no name (`[anon]`): the host names the rest of the
start stack `[stack]` only while it holds the start of the stack, which
the stub pages replace, so the `[stack]` check of T-074 could not see it.
In ptrace mode a stub must map no `[stack]` and no `[anon]`; `uml` with
the host clock must map `[vdso]`, other cases no host page.

Measured on 2026-12-09 on one host (4 vCPUs, host kernel 6.18, `tsc`):

* `kernels/linux/build.sh uml all` passes: `vdso: 6 clocks in order with
  the system call, MONOTONIC 1000000 reads with no step back, a sleep of
  0.5 s agrees`; `hostvdso: the host vDSO system call is trapped
  (CPUTIME 0.05 s), a bad pointer gives SIGSEGV; 33023 pages up to the
  stub: 5 readable at the host vDSO, 0 elsewhere`; `host mappings in the
  stubs (host clock 1): [vdso] x3, [vvar] x3, [vvar_vclock] x3`; the
  stub filter (25 cases), `stub seccomp: 2 x3` and the noarg check pass.
* Bench of `uml`, `clock_gettime`: 28.4 us before (the `uml` build of
  `main` on the same host), 53 to 59 ns with `0041` in 3 boot checks
  (the system call 26.7 to 32.5 us). `UML_EXTRA=vdso_hostclock=off`:
  `vDSO clock: system call`, `clock_gettime` 27.0 us, the system call
  26.8 us, `hostvdso: the stub gives no host function`, no host mapping
  in the stub; the check passes.
* Without the unmap of the start stack (a test build): `hostvdso` finds
  2048 readable pages outside the host vDSO, and the maps check finds
  `[anon]`; the check fails both ways.
* `kernels/linux/build.sh uml-smp all` passes (`hostvdso 0`,
  `clock_gettime` 56 ns), and `UML_EXTRA="seccomp=off ncpus=1"` for
  `uml-smp` passes with no host mapping in the stubs.

Not proven: a host with a clocksource that the host vDSO does not read
(the fallback path then runs for each call; `vdso` covers it by the
check of `cycle_last`). The probe of `hostvdso 1` assumes ptrace mode:
`uml` with `seccomp=on` would fail it (T-079). Open: a release that runs
these checks.

2026-12-16, release `podos-20261216-ad0aa94` (run 49869377304): the `hostvdso` check passes for `uml`.

# T-061: The stub of a ptrace-mode UML keeps the physical memory FD open

**Source:** the review of GitHub #36 (T-058)
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

`uml` is the target for untrusted images inside an outer sandbox. In
ptrace mode the host process that runs guest user code (the stub,
`uml-userspace`) has the physical memory file of the UML kernel open as
FD 3. Guest code that makes one host system call (a defect of
`PTRACE_SYSEMU` handling, or of the host kernel) can then map all memory
of the UML kernel. The seccomp mode had the same FD in the stub with
patch p2 of GitHub #36, which `uml` does not take for this reason.

## Premise

Measured on 2026-12-09 with `uml-linux` of `podos-20261209-1fe6766` and
with the `uml` build of T-058: boot with an initramfs whose `/init`
calls `pause()`; `ls -l /proc/STUB/fd` of the child `uml-userspace` of
the UML process shows only `3 -> /tmp/#NNN (deleted)`, the physical
memory file (the UML process has the same file as its FD 3). In ptrace
mode `get_stub_fd()` gives the FD of the kernel unchanged: the stub
inherits the FD table at `clone()` and calls `mmap()` on that FD number
when the kernel runs its system calls. So the FD is needed by the
current design. Not measured: a test of such a host call from guest code.

## Approach

1. Give ptrace mode the FD passing of seccomp mode: the stub keeps only
   the FDs that a batch of `mmap()` calls needs, and closes each after the
   batch; or open the physical memory FD in the stub only for the length
   of a batch.
2. Close each other inherited FD in the stub in ptrace mode
   (`close_range` as in seccomp mode).
3. Measure the cost with the bench of the boot check (`page_fault`).

## Prove

```sh
kernels/linux/build.sh uml all   # the bench: page_fault cost
# boot uml with an idle /init; ls -l /proc/STUB/fd shows no physical memory file
```

## Done

Patch `linux-7.3.7/0025` (target `uml` only) gives ptrace mode the FD
passing of seccomp mode. The stub keeps the socket of
`start_userspace()` as FD 0 and closes each other FD (`close_range`)
after it maps its code and data. Before each batch with an `mmap()`, the
kernel sends the FDs of the batch with `SCM_RIGHTS` (`send_stub_fds()`,
shared by both modes); the stub receives them, runs the batch and closes
them (`run_batch()` in `stub.c`, shared by both modes). This is the
smallest change: the code of seccomp mode already does each step. An
open of the memory file for each batch is not possible: the file is
deleted, and `/proc/PPID/fd` needs ptrace rights over the kernel.
`uml-smp` does not take `0025`: it takes `0016` (p2), which keeps FD 3
in the seccomp stub on purpose.

The boot check has a new step `idle 1500` (`init.c`, `check.sh`): while
`/init` sleeps, `check.sh` lists the FDs of each stub process three
times into `stubfd.txt`. For `uml` it fails when no stub is found or a
stub holds an FD other than 0 in each sample.

Measured on 2026-12-09 on one host (4 vCPUs, another UML guest running):

* `kernels/linux/build.sh uml all` passes (bess, tap, cpu, vdso, idle,
  bench). Stub FDs: `0 -> socket:[NNN]` only.
* `check.sh uml` with `uml-linux` of `podos-20261209-1fe6766`: the stub
  holds `3 -> /tmp/#NNN (deleted)` in each sample; the check fails.
* The cost, `uml` without and with `0025` from one tree, 3 runs each,
  alternated (median): page fault 109.0 us and 98.9 us, `fork`+`wait`
  1.38 ms and 1.33 ms, `fork`+`exec` 2.21 ms and 2.54 ms, system call
  32.8 us and 34.3 us. The spread of the runs (page fault 99.9 to
  129.9 us) is larger than the difference: no cost shows on this host.

Release `podos-20261209-fdc1262` proves it: the kernels job of `uml` passes the
`idle` check with `stub FDs (1 stubs): [stub NNN 0:socket:[NNN]]`.
T-062 (patch 0026) closes the path that stayed: a host system call of
guest code that remaps the memory file.

# T-062: A host system call of guest code in a ptrace-mode UML can remap the physical memory file

**Source:** the work on T-061
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** done

## Problem

In ptrace mode guest user code runs in the stub process, and each guest
page is a `MAP_SHARED` mapping of the physical memory file of the UML
kernel. Patch `linux-7.3.7/0025` (T-061) removes the FD of that file
from the stub between batches. But guest code that makes one host
system call can still call `remap_file_pages()` on the mapping of one
of its own pages and give any page offset of the file, or grow the
mapping with `mremap()`. Both reach all memory of the UML kernel without
an FD.

## Premise

Read on 2026-12-09 in Linux 7.3.7: `remap_file_pages()` (`mm/mmap.c`)
needs only a `VM_SHARED` VMA with a file and maps the file again at the
new `pgoff`. `syscall_trace_enter()` (`kernel/entry/syscall-common.c`)
returns at a `PTRACE_SYSEMU` stop before it runs seccomp: a seccomp
filter in the stub does not see the guest system calls that UML traps,
only the system calls of the stub code itself (under `PTRACE_CONT`) and
a system call that escapes `PTRACE_SYSEMU`. Not measured: a test of such a call.

## Approach

1. In ptrace mode, install a seccomp filter in `stub_exe.c` after
   `PTRACE_TRACEME`, as seccomp mode does: allow a system call only from
   the stub code page and only the calls of the ptrace stub (`mmap`,
   `munmap`, `recvmsg`, `close`, and those of `stub_segv_handler`);
   kill the process for each other call.
2. Check that `PTRACE_SYSEMU` still reports each guest system call to
   UML (the filter must not see it).
3. Add a boot check: a guest program that UML cannot trap is not
   available, so test the filter with a host test program that runs the
   stub filter and calls `remap_file_pages()`.

## Prove

```sh
kernels/linux/build.sh uml all   # the boot check passes; the bench cost
# a host test: remap_file_pages() in a process with the stub filter is killed
```

## Done

Done on 2026-12-09. Patch `linux-7.3.7/0026` (target `uml` only, after
`0025`) installs a seccomp filter in the stub of ptrace mode, after
`PTRACE_TRACEME` and before its `SIGSTOP` (`ptrace_filter_install()` in
`stub_exe.c`). It permits `recvmsg()` on FD 0, `close()`, `munmap()` and
`mmap()` (`MAP_SHARED | MAP_FIXED`, below the stub) from the stub code
page, and `kill(own PID, SIGSTOP)`, `exit_group()`, `time()`,
`gettimeofday()` and `getcpu()` from any address. Each other call, and
each call of the i386 ABI, kills the stub (`SECCOMP_RET_KILL_PROCESS`).
The kernel then sees a dead stub, and the guest process gets `SIGSEGV`.

The boot check of `uml` has two new checks (`kernels/README.md`):
`stubfilter.c` runs the filter of the patched tree (`STUB_SRC`) in a
host test program with 25 table cases, and the `idle` step reads the
`Seccomp:` line of each stub (`stubsec.txt`; `uml` fails without 2).
`kernels/linux/boot/stub-inject.sh` is a manual reproducer on a real
stub: it writes a system call over `stub_syscall_handler()` in the
memory file while `/init` sleeps.

Measured on 2026-12-09 on one host (4 vCPUs, host kernel 6.18):

* `kernels/linux/build.sh uml all` passes: `stub filter: 25 cases pass`,
  `stub seccomp: 2 x3`, `stub FDs (1 stubs): [stub NNN 0:socket:[NNN]]`,
  `pass in 7 s`. The guest boots, and its programs run (`fork`, `exec`,
  the network, the bench): `PTRACE_SYSEMU` still traps each guest
  system call, because a guest call that reached the filter would kill
  the stub. The `SYSEMU` case of `stubfilter.c` shows the same on the
  host directly.
* `check.sh uml` with the `uml` binary without `0026`: `stub seccomp: 0
  x3`; the check fails. `stubfilter.c` with an empty filter: 16 cases
  fail.
* `stub-inject.sh IMAGE INIT 216 DIR` (`remap_file_pages`) and `... 25
  DIR` (`mremap`) with `0026`: the host log shows `comm="uml-userspace"
  ... sig=31 ... syscall=216` (and `syscall=25`), the console shows
  `wait_stub_done : failed to wait for SIGTRAP ... status = 0x1f`, and
  the guest init dies. Without `0026`: no seccomp line; the stub runs
  the call on the host and goes on.
* The cost, `uml` without and with `0026`, 3 runs each, alternated
  (median): system call 32.0 us and 29.5 us, page fault 104.7 us and
  91.3 us, `fork`+`wait` 1.19 ms and 1.10 ms, `fork`+`exec` 1.93 ms and
  1.79 ms. The spread of the runs (page fault 88 to 107 us) is larger
  than the difference: no cost shows on this host.

Open: a release that runs these checks on `uml`. Not proven: an escape
of `PTRACE_SYSEMU` on a real host kernel (none is known); the injection
runs the call from the stub code page under `PTRACE_CONT`.

# T-063: docker.service does not finish its start under UML on a cloud container

**Source:** the T-055 measurements on a cloud container (2026-12-09)
**Category:** defect
**Milestone:** M2
**Priority:** P2
**Effort:** M
**Status:** done

## Problem

`agent-box` under the UML kernels of `podos-20261209-ab843ee` on a cloud
container does not reach `running`: `docker.service` does not finish its
start (more than 15 minutes in ptrace mode, more than 2 minutes in
seccomp mode). GitHub #33 says Docker ran `hello-world` under `uml-smp`
of `podos-20261208-766fa28` on a Google Colab runtime.

## Premise

The console shows `epollctl add err ... Operation not permitted`. With
`docker.service`, `docker.socket` and `containerd.service` masked, the
image reaches `graphical.target` in 4.5 s (seccomp) and 12.9 s (ptrace).
The cause is not measured: it can be the host (the epoll of the UML
kernel on a host fd that the host refuses), a kernel feature that the
UML config lacks (cgroup, overlay, nftables), or the image.

Read on 2026-12-09: the `uml-smp-config` assets of `podos-20261208-766fa28`
(Docker ran on Colab, GitHub #33) and `podos-20261209-1fe6766` are the same
bytes. The config has the namespaces, cgroups, memcg, veth, bridge,
`br_netfilter`, overlay, seccomp, `nft_nat`, `nft_masq`, `nft_compat`, the
`xt` MASQUERADE, addrtype and conntrack. It lacks `CPUSETS`, `KEYS` and the
legacy `ip_tables` tables. So the host or the image changed, not the config.

Measured on 2026-12-09 on a fleet container (GitHub #38: Debian 13,
host kernel 6.12.121, 4 CPUs, `vm.max_map_count` 65530), the agent-box
ext4 and the kernels of `podos-20261209-fdc1262`, a pipe console
(`con0=fd:0,fd:1`, stdout through a pipe): `docker.service` starts 5 s
after the kernel start under `uml-smp-linux` (`seccomp=on ncpus=4`, 3 of
3 boots) and 9 s under `uml-linux` (ptrace, 2 of 2 boots). The kernels
and image of `podos-20261209-1fe6766` also start Docker there (7 s and
8 s). `docker info`: overlay2 on extfs, cgroup v2, the systemd cgroup
driver; iptables 1.8.11 (nf_tables) writes the DOCKER chains; `docker
run` makes the bridge and the veth. The `epollctl add err` lines come
also there, so they are not the cause. The fault is of the host class of
the cloud container (a Firecracker guest, host kernel 6.18.44).

Measured on 2026-12-09 on the cloud container (4 vCPUs, `/tmp` and `/` on
ext4, `/dev/shm` a 16 GB tmpfs, host `TMPDIR=/tmp`), `uml-smp-linux` of
`podos-20261209-fdc1262` (`mem=2G seccomp=on ncpus=4`, a pipe console),
one boot each: with `TMPDIR` on ext4 the kernel says "Warning: tempdir
DIR is not on tmpfs", containerd starts at 6 s, and `docker.service` does
not finish its start in 240 s; with `TMPDIR=/dev/shm` `docker.service`
starts at 5 s. UML puts its memory file (`MAP_SHARED`) in the first of
`TMPDIR`, `TMP` and `TEMP` that is set, also when it is not a tmpfs
(`arch/um/os-Linux/mem.c`, `choose_tempdir()`), and the host writes back
its dirty pages.

The same day, the same kernel and image, `TMPDIR` on ext4, did not
reproduce the stall: `docker.service` started at 4.3 to 4.5 s in 4 of 4
boots, and at 5.5 s with `dd` writing 4 GiB beside it (host `Dirty` up to
1.4 GB, no stall). With 4 busy host loops (`sh -c 'while :; do :; done'`)
beside the guest, `docker.service` did not finish its start in 60 s:
with the old kernel and the file on ext4 (containerd did not start), and
with the kernel of patch `0034` and the file on `/dev/shm` (also with
`uml_spin=0`). So host CPU contention is a cause that is measured; the
memory file on a disk is not proven (T-075).

## Approach

1. Patch `linux-7.3.7/0034` (each UML target): a tempdir from the
   environment that is not on tmpfs is used only when no usable tmpfs
   (no `noexec`, free space for `mem=`) is found; `uml_tmpdir=DIR` forces
   a directory. This follows the reason of `choose_tempdir()` itself (the
   host `vm.dirty_ratio`).
2. The boot check runs each UML target with `TMPDIR` in the work
   directory and requires the kernel-log line of the choice.
3. Find why the guest stalls under host CPU contention (T-075).

## Prove

```sh
# The boot check of each UML target passes with TMPDIR on a disk and
# prints "the memory file goes to /dev/shm (tmpfs)".
kernels/linux/build.sh uml-smp all; kernels/linux/build.sh uml all
kernels/linux/build.sh uml-smp-bbr3 all
# agent-box with TMPDIR on ext4: docker.service active in 30 s, and
# graphical.target, under uml-smp and uml.
```

## Done

2026-12-09, on the local branch `t063` (no release yet).

* Patch `linux-7.3.7/0034` in `uml.env`, `uml-smp.env`,
  `uml-smp-bbr3.env`. `kernels/linux/boot/check.sh` gives the guest
  `TMPDIR=WORKDIR/tmp` and requires the line of the choice (`tmpdir`).
  `kernels/README.md` ("The memory file of a UML kernel") and
  `images/README.md` say where the file goes.
* `build.sh TARGET all` passed for `uml-smp` (boot check 7 s), `uml`
  (20 s) and `uml-smp-bbr3` (6 s), with the final text of the patch. Each boot check printed `tmpdir: kernel log: UML:
  the tempdir .../boot/TARGET/tmp is not on tmpfs; the memory file goes
  to /dev/shm (tmpfs)`.
* agent-box (the ext4 of `podos-20261209-fdc1262`, a sparse copy,
  `mem=2G`, `TMPDIR` on ext4, a pipe console), the new kernels:
  `uml-smp` (`seccomp=on ncpus=4`): `docker.service` and
  `graphical.target` at 4.6 s (4.0 s and 4.1 s with earlier texts of the
  patch); `uml` (ptrace): both at 14.2 s (15.5 s earlier).
* `uml_tmpdir=DIR` with `DIR` on ext4: the kernel uses `DIR` and prints
  "Warning: tempdir DIR is not on tmpfs".
* Not proven: that the memory file on ext4 caused the stall of this
  entry (above; T-075).

2026-12-16, release `podos-20261216-ad0aa94` (run 49869377304): the `tmpdir` check passes: the memory file goes to `/dev/shm`.

# T-064: A UML guest livelocks when the host refuses a mapping at vm.max_map_count (GitHub #36)

**Source:** GitHub #36, comments p15 and p15b (Azathothas, 2026-12-09)
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

Each guest page that is not next to its neighbour in physical memory is a
host mapping of its own. Past the host `vm.max_map_count` (65,530 by
default, not settable in a container such as a Colab runtime) the `mmap`
of the stub fails with ENOMEM. In seccomp mode the stub reports SIGSYS
with its error set, and `userspace()` reads the error only for SIGTRAP:
the error is lost, the PTEs say "mapped", and the access faults forever.
The report measured a 512 MiB random walk: 15 million faults in 300 s with
no progress, also on the release kernel.

## Premise

Read on 2026-12-09: the comments of p15 and p15b on #36 (author
COLLABORATOR), as `git format-patch` output after p0 to p9 (podos patches
0014 to 0024). p15: ENOMEM evicts the host mappings of the process; p15b:
a spurious fault resyncs the page whose PTE is present. A working set
larger than the limit still thrashes; with THP (T-065) the same walk
completes at the default limit (169 ns for each access). Not measured: the
ptrace-mode path of `uml` at the same limit.

## Approach

1. Take p15 and p15b as the next free patch numbers of
   `linux-7.3.7/`, with a podos header each (source,
   effect, review notes, reproducer) and no `From: Claude` line.
2. Read the ptrace-mode path (`uml`): find if a failed `mmap` of the stub
   is also lost there; fix it in the same patch or in its own patch.
3. Add a boot check: a guest program maps and touches more scattered pages
   than a low host limit allows (run the guest under a host
   `vm.max_map_count` set low where the host allows it, else under
   `prlimit`-free mapping pressure) and must finish in a time bound.

## Prove

```sh
kernels/linux/build.sh uml-smp all   # the max_map_count check finishes
kernels/linux/build.sh uml all
```

## Done

2026-12-09, on the local branch `uml64` (no release yet).

* Patch `linux-7.3.7/0027` (p15 with podos changes) and `0028` (p15b),
  for `uml`, `uml-smp` and `uml-smp-bbr3`. ENOMEM from the host evicts
  each host mapping of the process (one `munmap()` below `TASK_SIZE`); a
  spurious fault maps its page again. The kernel logs one line at the
  first eviction.
* The ptrace mode (`uml`) did not loop: `syscall_stub_flush()` returned
  ENOMEM, and the kernel killed the guest process with `SIGSEGV`. `0027`
  evicts there too. The filter of `0026` permits the `munmap()` (stub
  code page, any range), and the `uml` boot check passes with it.
* Review fixes in `0027`: p15 did `continue` in the loop of
  `userspace()` with the turnstile mutex held, and the next
  `enter_turnstile()` of the same thread waits for ever (found by
  reading, not run); now `exit_turnstile()` comes first. A full batch
  that failed in `do_syscall_stub()` left a negative length, which
  seccomp mode passed to the stub (it ran nothing): now that also evicts.
* Boot check `maplimit PAGES 120` (`linux/boot/umlmem.c`, `check.sh`):
  PAGES is the host `vm.max_map_count` plus 4096, each page a host
  mapping of its own, THP off for the range. It skips above a host limit
  of 80,000 (`UML_MAPLIMIT=require` fails then). The CI job of each UML
  target sets `vm.max_map_count=65530` and requires the check.

Proof on this host (4 vCPUs, `vm.max_map_count` 65530, another session's
work on the host):

* Without the patches (`build.sh uml-smp all` and `uml all` of main at
  `48fd9ea`, then `check.sh` with the new check): `uml-smp`: "maplimit:
  fail: the child ended with signal 11 after 65520 of 139252 page
  writes"; `uml`: "UML ran out of memory on the host side!", "fail: the
  child ended with signal 11 after 65523 of 139252 page writes". Both
  print `PODOS-BOOT-FAIL`. On this host the seccomp mode gave a
  `SIGSEGV` at a wrong address, not the fault loop of the report.
* With the patches: `build.sh uml-smp all`: "maplimit: 69626 scattered
  pages, 2 passes in 1405 ms", kernel log "the host refused a mapping
  (vm.max_map_count?); evicting host mappings on demand", pass in 6 s.
  `build.sh uml all`: "2 passes in 12622 ms", the same kernel-log line,
  stub filter 25 cases, `stub seccomp: 2 x3`, pass in 19 s.

Release `podos-20261209-20df62d` (run 48287292046) proves it in CI: the kernels jobs of `uml`, `uml-smp` and `uml-smp-bbr3` set the
runner to `vm.max_map_count = 65530`, log "the host refused a mapping
(vm.max_map_count?); evicting host mappings on demand", and pass the
`maplimit` check. `scripts/verify-release.sh TAG --all --hypervisors`
passes.

# T-065: The compute series of GitHub #36 for UML: string instructions, THP, the small code model, SIMD CRC and crypto

**Source:** GitHub #36, comments p10 to p14 (Azathothas, 2026-12-09)
**Category:** feature
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** done

## Problem

On the same CPU, a UML guest is slower than native for memory and guest
kernel work. The report measured, against p9 (podos patches 0014 to
0024): a pointer chase of 64 MiB 131 ns (native 123 to 160 ns, patched
55 to 75 ns), the first touch of a page 10.8 us (native 1.7 to 2.0 us,
patched 1.5 to 1.7 us), a fork of a process with a 64 MiB heap 1.7 to
3.3 ms (patched 0.26 to 0.55 ms), and ext4 metadata create and unlink of
20,000 files 1.26 s and 0.76 s (patched 0.73 s and 0.26 s).

## Premise

Read on 2026-12-09: the comments p10 to p14 of #36 (author COLLABORATOR).

| | subject | effect |
| --- | --- | --- |
| p10 | um: x86_64: string instructions for clear_page, copy_page and user copies | UML has no alternatives patching; `rep stosq`, `rep movsq` and `rep movsb` (ERMS) |
| p11 | um: x86_64: transparent huge pages (PMD THP, mTHP, large folios) | a 2 MiB leaf PMD is one host mmap; it also carries a `set_ptes()` PFN fix that podos has as patch 0024 |
| p12 | um: x86_64: the small code model for a static UML without modules | 121,242 `movabs` calls to 2,062; kernel paths 4 to 11 percent |
| p13 | um: build with Clang LTO | builds; measured neutral; not proposed for the fragment |
| p14 | um: x86_64: the x86 SIMD CRC and crypto library code | crc32c, sha, chacha, poly1305 and blake2s with SIMD; ext4 create 1.7x, unlink 2.9x |

The asks: `CONFIG_TRANSPARENT_HUGEPAGE=y` for the UML targets with
`ALWAYS`, not `MADVISE` (2 MiB mappings also keep a guest under the host
mapping limit, T-064); and a document for UML users: `TMPDIR` on a tmpfs
mounted `huge=always`, and the host `vm.max_map_count` (or THP) for large
scattered working sets. p11 needs the memory file on a `huge=always`
tmpfs for host huge pages. Not measured on this host: each number.

## Approach

1. Take p10, p11 (without its `set_ptes()` hunk, which patch 0024 holds),
   p12 and p14 as the next free patch numbers, after T-064, with a podos
   header each. Do not take p13 (no gain). Review p14 for the FPU state
   rule of UML and the checksum agreement between SIMD and generic code.
2. Set `CONFIG_TRANSPARENT_HUGEPAGE=y` and
   `CONFIG_TRANSPARENT_HUGEPAGE_ALWAYS=y` in `uml.config`.
3. Apply each patch to `uml` too where the boot check of `uml` passes
   (p10, p12 and p14 do not touch the stub); record which patches `uml`
   does not take, and why.
4. Extend `kernels/linux/boot/bench.c` with the first touch of a page, a
   fork of a 64 MiB process and a pointer chase, and add a crc32c
   agreement check.
5. Write the user notes (tmpfs `huge=always`, `vm.max_map_count`) in
   `kernels/README.md`.

## Prove

```sh
kernels/linux/build.sh uml-smp all   # boot check: vdso, bench, crc32c agreement
kernels/linux/build.sh uml all
```

## Done

2026-12-09, on the local branch `uml64` (no release yet).

* Patches `linux-7.3.7/0029` (p10), `0030` (p11), `0031` (p12) and
  `0032` (p14), each with a podos header, for `uml`, `uml-smp` and
  `uml-smp-bbr3`. p13 is not taken. `uml.config` sets
  `CONFIG_TRANSPARENT_HUGEPAGE=y` and `CONFIG_TRANSPARENT_HUGEPAGE_ALWAYS=y`.
* `uml` takes each of them: `0030` puts its `select
  HAVE_ARCH_TRANSPARENT_HUGEPAGE if 64BIT` in `UML_X86` instead of
  `X86_64`, whose context in p11 holds the select lines of `0023`. The
  `set_ptes()` hunk of p11 is not there (`0024`). The `uml` boot check
  passes (ptrace mode with THP, the stub filter of `0026`).
* Review of p14: kernel FPU use needs no save of guest state (the guest
  FPU state is in the stub processes; an interrupt is a host signal, and
  the host saves the vector registers around it). A task switch of UML
  does not save them: `kernel_fpu_begin()` now disables preemption (the
  targets use `PREEMPT_VOLUNTARY`, so this is for a later
  `CONFIG_PREEMPT`). Also fixed: the SPDX line stays the first line of
  the two Makefiles. `CONFIG_CRC32_ARCH`, `CRC_OPTIMIZATIONS`,
  `CRYPTO_LIB_SHA256_ARCH` and `CRYPTO_LIB_CHACHA_ARCH` are `y` in the
  `.config` of both targets; the host CPU has `sse4_2`, `pclmulqdq`,
  `avx2` and `erms`.
* `bench.c`: the THP mode, `first_touch_64m`, `fork_wait_64m` and
  `pointer_chase_64m`. Boot check `ext4rw` (`umlmem.c`, `check.sh`): an
  ext4 with `metadata_csum` from `mkfs.ext4` of the host, written by the
  guest, then `e2fsck -fn` of the host: the crc32c agreement in both
  directions. The UML targets now check THP `[always]`.
* Finding, fixed in `check.sh`: Linux turns THP off in a guest with
  less than 512 MiB of RAM (`hugepage_init()`); the boot check gave
  `mem=512M` (499,264 KiB) and read `[never]`. The check now gives
  `mem=1G`.
* User notes (tmpfs `huge=always` and `TMPDIR`, the host
  `vm.max_map_count`) and the measured table: `kernels/README.md`.

Proof on this host (4 vCPUs, host kernel 6.18, other sessions' work on
the host): `build.sh uml all` passes ("ext4rw: e2fsck -fn of the host
finds no fault", maplimit 12763 ms, pass in 20 s); `build.sh uml-smp
all` passed after the `mem=1G` fix (`build.sh uml-smp boot`: "thp
always", ext4rw, maplimit 1156 ms, pass in 6 s). The median of 3
alternated boot checks, before (main at `48fd9ea`) and after:
`uml-smp` first touch 13.0 us to 3.4 us, `fork`+`wait` of a 64 MiB
process 1.84 ms to 0.36 ms, pointer chase 203 ns to 211 ns, system call
4.9 us to 5.5 us (run spread 3.8 to 5.7 us); `uml` first touch 104.3 us
to 3.5 us, `fork`+`wait` of 64 MiB 2.07 ms to 1.36 ms, the rest within
the spread. With the memory file on a `huge=always` tmpfs the first
touch of `uml-smp` is 1.4 to 2.7 us, but the pointer chase stays 187 to
195 ns: this host is a virtual machine. Not measured: the ext4 metadata
numbers of the report, and the cost of `0031` alone.

Release `podos-20261209-20df62d` (run 48287292046) proves it in CI: each UML kernels job passes `ext4rw` (`e2fsck -fn` of the host
finds no fault) and reads `thp always`; the bench of `uml-smp` gives
`first_touch_64m` 4367 ns and `fork_wait_64m` 0.32 ms (CI runner, 4
CPUs).

# T-066: Pair each UML CPU and its stub on host CPUs; the bimodal spin of a 2-vCPU host (GitHub #36)

**Source:** GitHub #36, comment p16 (Azathothas, 2026-12-09)
**Category:** feature
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

On a 2-vCPU Colab runtime the guest system call of a spinning kernel
(patches 0017 and 0022) is bimodal across boots: 2.1 us, or 10 to 17 us
in about one boot in three. In a slow boot the UML CPU thread and its stub
share a host CPU: each spin runs out, the adaptive back-off stops the spin,
and the futex wake affinity keeps the two together. A guest system call
also stays at 2.5 to 3.5 us against 0.2 us native (the signal and futex
hand-off); the report does not solve it.

## Premise

Read on 2026-12-09: the comment p16 of #36 (author COLLABORATOR), after
p15b. p16 pins each UML CPU thread to a host CPU and the stub it resumes
to a partner CPU when the host has two CPUs for each UML CPU
(`uml_pin=0|1`), with raw system calls (the affinity wrappers of glibc
fault in the kernel context of UML). Over 2 x 8 boots it gives two slow
boots of 16 (at most 2.6x) instead of six (up to 8x). The cause of the
two slow boots is not known.

## Approach

1. Take p16 after T-064 and T-065, with a podos header, for `uml-smp`
   and `uml-smp-bbr3` (seccomp mode only).
2. Report the pin state in the boot log and in the bench lines; run the
   bench of the boot check over several boots and print the spread.
3. Record the residual cost of a guest system call as a measurement in
   the bench asset of each release.

## Prove

```sh
kernels/linux/build.sh uml-smp all   # boot check passes with uml_pin=1 and uml_pin=0
```

## Done

2026-12-09, on the local branch `uml64` (no release yet).

* Patch `linux-7.3.7/0033` (p16), for `uml-smp` and `uml-smp-bbr3`,
  after `0032`. podos change: the kernel log tells the pin state ("UML
  CPU pinning: on, UML CPU N on host CPU A, its stubs on host CPU B", or
  "off (uml_pin=0)", or "off (fewer than 2 host CPUs for each UML
  CPU)"), and `check.sh` copies these lines into `bench.txt`.
* Review: the affinity calls are raw system calls (in a static UML,
  `memset()` of the glibc wrapper is the one of the UML kernel). The
  first call of `pair_init()` has no lock; it runs at the start of the
  first process, before a second CPU starts a process. A stub from the
  pool of `0020` gets `pair_cpu = 0` and is pinned again.

Proof on this host (4 vCPUs, other sessions' work on the host):
`kernels/linux/build.sh uml-smp all` and `uml-smp-bbr3 all` pass (pin
on: UML CPU 0 on host CPU 0, stubs on 1; UML CPU 1 on 2, stubs on 3;
ext4rw and maplimit pass). Five alternated boot checks each with
`UML_EXTRA=uml_pin=1` and `UML_EXTRA=uml_pin=0` pass: system call 3.9
to 4.2 us (pin) and 1.7 to 4.9 us (no pin); `fork`+`wait` 0.21 to 0.23
ms and 0.20 to 0.22 ms. With `taskset -c 0-2` the log says "off (fewer
than 2 host CPUs for each UML CPU)" and the check passes. On this host
the pairing makes the cost steady, not lower; the bimodal 2-vCPU case of
the report is not reproduced here (no 2-vCPU host).

Open: approach step 2 (the bench over several boots with the spread in
the release asset) and step 3 (the residual system call cost per
release) need the release workflow; the bench lines of each boot check
already hold `syscall_getppid` and the pin state.

Release `podos-20261209-20df62d` (run 48287292046) proves it in CI: the bench of `uml-smp` and `uml-smp-bbr3` prints "UML CPU pinning: on,
UML CPU 0 on host CPU 0, its stubs on host CPU 1" and the line of CPU 1.
The standard boot checks now collect steps 2 and 3 in the bench asset.
Test of the measurement code, 2026-12-11, x86_64, two allowed host
CPUs, one UML CPU, with the pinned static Zig 0.16.0 build of `pin-init.c`:
`python3 kernels/linux/boot/pin-spread.py KERNEL PIN_INIT NEW_DIR`.
Each row has five native samples and ten clean guest power-offs. The
values are min / median / max in ns per `getppid`.

| Kernel | Native | No pin | Pin |
| --- | --- | --- | --- |
| `uml-smp`, run 48342178705, artifact 16306559920 | 57 / 60 / 68 | 2297 / 2407 / 3832 | 2299 / 2392 / 2410 |
| `uml-smp-bbr3`, signed tag `podos-20261209-20df62d` | 58 / 59 / 61 | 2247 / 2576 / 2755 | 2257 / 2571 / 3583 |

The medians differ by at most 15 ns. The spread does not support a
change to the default. A one-CPU run correctly omitted the pin-on
case (five unpinned boots; median 19286 ns). These are measurements
of the indicated binaries, not a release of the new bench asset.
Keep T-066 partial until a release has that asset. The operation bench also
requires a successful child exit. A 2026-12-11 control on the same
SMP artifact removed the guest's `/init` file after PID 1 started:
the old check reported a false `fork_exec 365077 ns` and passed.
The corrected check reported the failed exec and `PODOS-BOOT-FAIL`,
without a latency. With the executable present it reported 317674 ns
and `PODOS-BOOT-OK`. A slow successful operation still passes.

2026-12-16, release `podos-20261216-ad0aa94` (run 49869377304): the asset `uml-smp-bench.txt` has the pin spread.

# T-067: A TLB flush of SMP UML does not reach the stubs that run on other UML CPUs (GitHub #39)

**Source:** GitHub #39 (Azathothas, 2026-12-09)
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

On SMP UML, `flush_tlb_range()` and the other flush calls only mark a
range for a later sync (`um_tlb_mark_sync()`). The stub of an MM that runs
guest user code on another UML CPU keeps its host mappings until that CPU
enters the kernel again. Generic mm code expects a flush to be complete
when it returns, before it copies or frees a page: migration and
compaction, reclaim and zswap, `munmap()` or `mprotect()` by a second
thread, and since patch 0030 (THP `always`) the collapse of khugepaged
and the THP splits. In that window a thread on another UML CPU can read
an old page or write to a page that was copied away or freed.

## Premise

Read on 2026-12-09: the issue (author MEMBER). The fault is in upstream
SMP UML (Linux 7.3.7), not in the series of #36; THP makes it more
likely. A test of the issue (`ncpus=2`, THP `always`, khugepaged every
1 ms, 87,967 collapses and 87,957 splits) lost 0 writes: the hazard is
not reproduced, it is a design risk from the code. The vendoring ruling
(2026-11-25) does not allow an upstream report: podos fixes it here.

## Approach

1. Write a sharper test first: pin the writer and khugepaged (or a
   second thread that calls `mprotect()` and `munmap()`) on different UML
   CPUs, and check each page with a pattern; run it in the boot check of
   `uml-smp` under a time bound. Try to make it fail on the current
   kernel.
2. For an MM that runs on other UML CPUs (`mm_cpumask`), make each
   `flush_tlb_*` send an IPI to those CPUs and wait until each one syncs
   the host mappings of its stub before guest code goes on, as x86 does.
   An MM that runs on no other CPU pays nothing.
3. Until the fix is in a release, write the risk in the `uml-smp` notes of
   `kernels/README.md`.

## Prove

```sh
kernels/linux/build.sh uml-smp all   # the cross-CPU flush check passes
# the same check against the kernel before the fix: it fails, or the
# entry records that it did not fail in N runs
```

## Done

2026-12-09, on the local branch `t067` (no release yet).

* The test first: the `tlbsmp` check (`kernels/linux/boot/tlbsmp.c`,
  in the `/checks` list of `uml-smp` and `uml-smp-bbr3`, 10 s,
  `UML_TLBSMP_S`). A writer thread pinned to UML CPU 1 writes a counter
  to each of 1024 pages (THP region) and checks its last value; a
  second thread on CPU 0 forks (the child checks that its copy does not
  change), frees pages (`MADV_DONTNEED`), collapses THP
  (`MADV_COLLAPSE`) and compacts memory; a checker process on CPU 0
  looks for the mark of the writer in its own pages and adds to a shared
  word with `FUTEX_WAKE_OP` while the writer adds with a locked
  instruction.
* On the kernel of main (`0002` to `0036`), 4 of 4 runs failed: lost
  writes 8158, 8738, 6888, 20781; fork-copy changes 0, 0, 200, 300;
  futex additions lost 11168, 2802, 6596 (the futex part was not in the
  first run); foreign marks 0 in each run.
* Patch `linux-7.3.7/0037` (`uml-smp`, `uml-smp-bbr3`): a flush of a user
  MM stops the stub that runs guest code of the MM on another CPU
  (SIGALRM) and waits until it stopped (`stub_seq` of the MM odd while
  it may run), and waits for each other CPU that walks the page tables
  of the MM for a user copy (a per-CPU slot). The header of the patch
  gives the ordering and the deadlock analysis: the waited-for CPU
  takes no lock; a CPU that sees a new range after it made `stub_seq`
  odd makes it even before it syncs, so a flusher that holds the
  `page_table_lock` does not wait for it.
* Patch `0038`: the futex operations of the kernel on a user word are
  atomic (a `cmpxchg()` loop; `futex_atomic_cmpxchg_inatomic()` returns
  the value that the exchange compared). With `0037` only, the check
  lost 36,812 of 184,000 futex additions in one run.
* With `0037` only, 2 of 2 runs had lost 0, fork 0, foreign 0. With
  `0037` and `0038`, 6 of 6 runs passed: lost 0, fork 0, foreign 0,
  futex 0 (61 to 92 rounds of each operation per run).
* Bench (`check.sh uml-smp`, 3 alternated runs each, median before /
  after; the host had no other build then, 4 vCPUs): `syscall_getppid`
  2.84 / 3.00 us (spread 1.7 to 3.8), `clock_gettime_syscall` 3.07 /
  3.25 us, `page_fault` 5.71 / 5.61 us, `fork_wait` 0.175 / 0.173 ms,
  `fork_exec` 0.282 / 0.281 ms, `first_touch_64m` 1.81 / 1.99 us,
  `fork_wait_64m` 0.216 / 0.224 ms, `pointer_chase_64m` 143 / 132 ns:
  within the spread of the runs.
* `build.sh uml-smp all` passed ("tlbsmp: ... 91 collapses, 91
  compactions, 213200 futex ops; lost 0, fork 0, foreign 0, futex 0",
  17 s); `build.sh uml-smp-bbr3 all` passed (74 collapses, lost 0, 18 s).
  No `WARNING:` or `BUG:` line in the console logs.
* Not verified: a flush from an interrupt of the CPU that waits for the
  stub (`WARN_ON_ONCE`, no caller known); reclaim and zswap paths (the
  boot check has no swap); `ncpus` above 2; a kernel with `CONFIG_PREEMPT`
  (the UML targets use `PREEMPT_VOLUNTARY`: no preemption between the
  sync and the run of the stub). The `foreign` part of the check (a
  write into a freed page) did not fail on main in 4 runs.

2026-12-16, release `podos-20261216-ad0aa94` (run 49869377304): `tlbsmp` passes with 2 and 4 CPUs: nothing lost, forked or foreign.

# T-068: Each seccomp stub of uml-smp holds the guest memory file as FD 3; document it and narrow the mmap filter (GitHub #40)

**Source:** GitHub #40 (Azathothas, 2026-12-09)
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

Since patch 0016 each seccomp-mode stub holds the whole guest memory file
open as FD 3 for its whole life. Guest user code runs in that host
process, and the seccomp filter of the stub allows `mmap` from the stub
code page. Guest code that reaches that `mmap` with FD 3 maps all guest
memory, the guest kernel too. This matters when a `uml-smp` guest is
shared by users who do not trust each other.

## Premise

Read on 2026-12-09: the issue (author MEMBER). `uml` (ptrace mode) does
not have the fault: patch 0025 removes the FD between batches and patch
0026 filters the host system calls of the stub. T-058 already recorded
that seccomp mode is not a boundary against code that jumps into the stub
code. The issue asks: (1) document it; (2) a filter with no run-time cost
that allows an `mmap` from the stub page only with `MAP_SHARED|MAP_FIXED`
and an address below `TASK_SIZE`; (3) if a seccomp guest serves more than
one tenant, measure the way of 0025 in seccomp mode as a boot option.

## Approach

1. Write in `kernels/README.md` (the `uml-smp` notes) and in the release
   notes: inside a `uml-smp` guest, each local user is root to the guest;
   use `uml` or a VM for users who do not trust each other.
2. Narrow the seccomp filter of the stub in seccomp mode as patch 0026
   does for ptrace mode (flags, an address below the stub, FD 3 only),
   in a new patch for `uml-smp` and `uml-smp-bbr3`.
3. Extend `kernels/linux/boot/stubfilter.c` (or a second table) with the
   seccomp-mode cases.

## Prove

```sh
kernels/linux/build.sh uml-smp all   # the filter cases of seccomp mode pass
```

## Done

2026-12-09, on the local branch `t068` (no release yet).

* `kernels/README.md` (the `uml-smp` notes and the mode line) and the
  kernel release notes (`kernels/release-assets.sh`, when a `uml-smp`
  kernel is in the release) say: inside a `uml-smp` guest each local
  user is root to the guest; use a `uml-smp` guest for one agent or one
  job; for users who do not trust each other use `uml` (`0025`, `0026`)
  or a VM.
* Patch `linux-7.3.7/0039` (`uml-smp`, `uml-smp-bbr3`, after `0038`)
  replaces the filter of the seccomp stub (`seccomp_filter_install()` in
  `stub_exe.c`). A call from outside the stub code page is trapped as
  before (6 instructions). From the stub code page it permits only:
  `rt_sigreturn()`; `futex()` with `FUTEX_WAIT` or `FUTEX_WAKE`;
  `mmap()` with `MAP_SHARED | MAP_FIXED` (both words) on FD 3 and
  `munmap()`, each with addr + length at or below the stub start (a
  64-bit sum in 32-bit words with the carry); `arch_prctl()` with
  `ARCH_SET_FS` or `ARCH_SET_GS`; `recvmsg()` on FD 0; `close()`. Each
  other call kills the stub. The stub calls read for it: `stub.c`
  (`syscall_handler()`, `stub_signal_interrupt()`,
  `stub_signal_restorer()`), `stub_seccomp_restore_state()`; `0019`,
  `0020`, `0023`, `0033` and `0035` add no call from the stub code page,
  and each `map()` and `unmap()` of the kernel in seccomp mode stays
  below `TASK_SIZE` with FD 3 (`phys_mapping()` gives only the memory
  file). The `exit_group()` of an error path was killed before and
  still is.
* `kernels/linux/boot/stubfilter-seccomp.c`: 42 table cases run the
  filter of the patched tree in a host program (`check.sh`, `uml-smp`
  and `uml-smp-bbr3`). Without the carry step one case fails.
* `kernels/linux/build.sh uml-smp all` and `uml-smp-bbr3 all` pass:
  `stub filter: 42 cases pass`, `tlbsmp: ... lost 0, fork 0, foreign 0,
  futex 0`, vDSO, maplimit, ext4rw, `stub seccomp: 2 x12`, reboot
  `stubs of the first boot: none`.
* The cost, `uml-smp` without and with `0039` (the same tree), 6
  alternated boot checks each on a host of 4 vCPUs with a load of about
  2 (median): `syscall_getppid` 4080 and 4480 ns, `page_fault` 7098 and
  6968 ns, `fork_wait` 254 and 235 us, `fork_exec` 461 and 428 us,
  `fork_wait_64m` 339 and 323 us. The runs are bimodal (system call 3.0
  or 5.0 us in both builds): no cost shows. A guest system call runs the
  same instructions of the filter as before.

Not proven: a real guest program that jumps into the stub code page (the
host test runs the filter on a copied trampoline). The filter does not
close the path of the issue: an `mmap()` of FD 3 below the stub stays
possible (T-078).

2026-12-16, release `podos-20261216-ad0aa94` (run 49869377304): `stub filter: 42 cases pass`.

# T-069: Free page reporting of a UML guest to the host (GitHub #41, item 1)

**Source:** GitHub #41 (Azathothas, 2026-12-09)
**Category:** feature
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** done

## Problem

A UML guest never gives memory back to the host: the memory file keeps
each page that the guest used once. A guest that used 10 GiB once holds
10 GiB of host tmpfs (on Colab, of the RAM of the runtime).

## Premise

Read on 2026-12-09: item 1 of the issue (author MEMBER), not measured.
The buddy allocator reports free high-order blocks through
`page_reporting`; UML can then `fallocate(FALLOC_FL_PUNCH_HOLE)` them in
the memory file. A stub that still maps such a block reads zeros, which
is correct for free memory.

## Approach

1. Enable `PAGE_REPORTING` for UML with a small reporting device that
   punches each reported block out of the memory file.
2. Add a boot check: the guest touches and frees a large block; the
   allocated size of the memory file on the host goes down.
3. Measure the cost with the bench of the boot check.

## Prove

```sh
kernels/linux/build.sh uml-smp all   # the memory file shrinks after the free
```

## Done

2026-12-09, on the local branch `t069` (no release yet).

* Patch `linux-7.3.7/0040` (`uml`, `uml-smp`, `uml-smp-bbr3`; ptrace
  mode uses the same memory file) adds `arch/um/kernel/free_report.c`:
  a `page_reporting` device whose `report()` punches each reported
  block out of the memory file (`os_falloc_punch()`:
  `FALLOC_FL_PUNCH_HOLE | FALLOC_FL_KEEP_SIZE`). `uml.config` sets
  `CONFIG_PAGE_REPORTING=y`. The order is `pageblock_order` (2 MiB with
  THP). `uml_free_report=0` turns it off (`*add = 0`, the `noarg uml_`
  check passes). With page poisoning it stays off. A failed punch other
  than EINTR unregisters the device in a separate work.
* The safety argument (in the header of the patch): `page_reporting`
  isolates the blocks from the free lists during `report()`; a free page
  has no defined contents, and a punched page reads zeros (also correct
  for `init_on_free`). A stale host mapping of a free block in a stub
  gets zeros or a new page, and no guest data. The file offset is the
  physical address; a buddy block is aligned to its size, so a 2 MiB
  block frees a whole huge page of a `huge=always` tmpfs. The stub code
  page of the file is below `min_low_pfn`, which `report()` never
  punches.
* Boot check `freerep 256 DIR 30` (`umlmem.c`, `init.c`) with the host
  side `kernels/linux/boot/freerep.sh` (`check.sh`): the guest touches
  and frees 256 MiB, hostfs marks give the hand-off, and the host reads
  the allocated size of the memory file through the FD of the UML
  process (matched by the path and the inode in `/proc/PID/maps`). The
  size must drop by 192 MiB in 30 s; with `uml_free_report=0` in
  `UML_EXTRA` it must not drop by 64 MiB.
* Found and fixed in place: the match by inode alone took an FD on
  another tmpfs (each tmpfs counts its own inodes; "touched 0" with the
  file on a new `huge=always` tmpfs). `check.sh` gave `tlbsmp` also to
  `UML_EXTRA="seccomp=off ncpus=1"`, which then failed ("needs 2
  CPUs"); it now skips `tlbsmp` with `ncpus=1`.

Proof on this host (4 vCPUs, host kernel 6.18, the memory file on
`/dev/shm`):

* `build.sh uml-smp all`, `uml all` and `uml-smp-bbr3 all` pass. The
  memory file after the touch and after the free: `uml-smp` 341 to 97
  MiB in 618 ms; `uml` (ptrace) 286 to 38 MiB in 1028 ms;
  `uml-smp-bbr3` 345 to 107 MiB in 1024 ms. `UML_EXTRA="seccomp=off
  ncpus=1"` (`uml-smp` in ptrace mode): 287 to 69 MiB, pass. No
  `WARNING:` or `BUG:` line in the console logs.
* The kernel of main (`0f6a21c`, no `0040`) with the new check: 329 to
  332, 341 to 344 and 337 to 338 MiB after 30 s; the check fails.
  `UML_EXTRA=uml_free_report=0`: 369 to 369 MiB, pass, kernel log
  `UML: free page reporting: off (uml_free_report=0)`.
* A `huge=always` tmpfs (`uml_tmpdir=`): 350 to 112 MiB in 819 ms
  (the `tmpdir` step fails there by design: it expects `/dev/shm`).
* Bench of `uml-smp`, 3 alternated boot checks each, median before /
  after: `syscall_getppid` 4137 / 3958 ns, `clock_gettime_syscall` 4598
  / 4548 ns, `page_fault` 7105 / 7197 ns, `fork_wait` 217 / 221 us,
  `fork_exec` 349 / 358 us, `first_touch_64m` 2274 / 2378 ns (+5 %, all
  3 runs after above all 3 before), `fork_wait_64m` 342 / 272 us,
  `pointer_chase_64m` 175 / 178 ns. The touch of 256 MiB again after the
  free: 118 to 147 ms with reporting, 79 to 89 ms without: the host
  faults the punched blocks in again.

2026-12-11, four UML CPUs on the exact `uml-smp` artifact 16306559920:
the same guest ran three `freerep 256 DIR 12` cycles, with a separate
host watcher per cycle. The host memory file shrank by 236, 242 and
242 MiB in 415, 1448 and 1661 ms. With `uml_free_report=0` the file
did not shrink in 5081 ms (296484864 to 296534016 bytes). The check
used the existing `umlmem.c` and `freerep.sh`. Both guests powered off
with `PODOS-BOOT-OK`. Three cycles do not prove long-uptime behaviour.

Not verified: a memory file on a file system without hole punch (the
unregister path); page poisoning; a long run with alternating large
allocations and frees. A signed release with patch 0040 is pending.

2026-12-16, release `podos-20261216-ad0aa94` (run 49869377304): `freerep` passes: the memory file falls from 350 to 128 MiB in 623 ms.

# T-070: Fewer host mappings for UML guest memory (GitHub #41, item 7)

**Source:** GitHub #41 (Azathothas, 2026-12-09)
**Category:** feature
**Milestone:** M1
**Priority:** P3
**Effort:** M
**Status:** open

## Problem

Each guest page that is not next to its neighbour is a host mapping of
its own. This costs a host call for each fault and brings a guest to the
host `vm.max_map_count` (65,530 on Colab), where patch 0027 evicts all
mappings of the process.

## Premise

Read on 2026-12-09: item 7 of the issue, not measured. The issue
proposes to map guest memory in runs aligned to 2 MiB also without THP,
and to merge operations that are not next to each other in `map()`.

Step 1, measured on 2026-12-09 on one host (4 vCPUs, host kernel 6.18,
`vm.max_map_count` 65530), branch `t080` (`0043`): the maximum line
count of `/proc/STUB/maps` of any stub, sampled each 10 ms on the host,
per check of one boot check. THP off: `UML_EXTRA=transparent_hugepage=never`.

| Check | `uml-smp` THP | `uml-smp` no THP | `uml` THP | `uml` no THP |
| --- | --- | --- | --- | --- |
| bench `first_touch_64m` (64 MiB, one pass) | 40 | 180 | 25 | 50 |
| bench `fork_wait_64m` | 40 | 180 | 25 | 50 |
| bench, other items | 21 to 77 | 21 to 180 | 20 to 85 | 20 to 98 |
| `maplimit` (69626 scattered pages, `MADV_NOHUGEPAGE`) | 65532 | 65532 | 65532 | 65532 |
| `maplimit` time | 1470 ms | 1163 ms | 12039 ms | 11628 ms |
| `first_touch_64m` per page | 2.6 us | 8.9 us | 2.1 us | 83.0 us |

* A sequential touch gives few host mappings also without THP: the
  host merges the mappings of adjacent guest pages that lie adjacent in
  the memory file. 64 MiB costs at most 180 mappings, far below the
  limit.
* Only scattered pages reach the limit, by design of `maplimit` (one
  page in two, no THP); patch `0027` evicts then, and the check passes.
  2 MiB runs do not help there: each page is its own run.
* Without THP the cost of a first touch is the fault, not the mapping
  count: one host `mmap()` for each 4 KiB page (8.9 us in seccomp mode,
  83 us in ptrace mode), against one for each 2 MiB with THP.

So step 2 gives no clear gain for the mapping count. A gain is possible
for the fault count without THP (map a run of present guest pages at
one fault), but THP is on by default
(`[always]`) and gives that already.

## Approach

1. Count the host mappings of a stub under the `maplimit` check and the
   bench, with and without THP.
2. Try the 2 MiB runs in the page allocator of UML and the merge in
   `map()`; keep the change only if the bench and the count improve.

## Prove

```sh
kernels/linux/build.sh uml-smp all   # fewer host mappings in the maplimit check
```

# T-071: The UML performance backlog of GitHub #41 (items 2 to 6 and 8 to 10)

**Source:** GitHub #41 (Azathothas, 2026-12-09)
**Category:** research
**Milestone:** M1
**Priority:** P3
**Effort:** M
**Status:** partial

## Problem

GitHub #41 lists ideas for UML after the series of #36, none of them
done or measured: (2) copy the xstate only when it changed; (3) rseq for
UML, or a vDSO `getcpu`; (4) UMWAIT or TPAUSE in the spin of the
hand-off; (5) ubd with io_uring; (6) huge pages for the kernel text; (8)
a stub stack for each thread; (9) a watchdog for a stub that does not
report; (10) the tap transport of the vector driver. It also names paths
that no measurement covers: `ncpus` above 2, swap and zswap with THP,
`mremap()` or `mprotect()` of part of a huge page, `userfaultfd` and FUSE
beside the check of patch 0028, and the stub pool after a burst of forks.

## Premise

Read on 2026-12-09: the issue (author MEMBER). It rejects
`SECCOMP_USER_NOTIF`, `futex_waitv` and `NO_HZ_FULL` with reasons. Items
1 and 7 are T-069 and T-070.

## Approach

1. Add boot checks for the paths that no measurement covers (`ncpus=4`,
   swap and zswap with THP, a partial `mprotect()` of a huge page).
2. Take the items in the order of gain and risk of the issue (2, 4, 9
   first), each as its own entry and patch, with an A/B of the bench.

## Prove

```sh
kernels/linux/build.sh uml-smp all   # the new checks pass
```

## Done

2026-12-09, on the local branch `t071` (no release yet). Step 1: the
boot checks for the paths of the issue that no measurement covered
(`kernels/linux/boot/cover.c`, `cover.sh`; each UML target):

* `thpsplit`: `mprotect()` of 16 KiB in a huge page (a write there gives
  `SIGSEGV`, the pages next to it stay writable), `mremap()` of 128 KiB
  of a huge page to a new address and a growth, `MADV_DONTNEED` and
  `munmap()` of parts of a huge page, then a fork; each word is checked
  after each step. It fails when THP is on and the region gets no huge
  page.
* `swapthp /dev/ubdb 192 64`: swap on a second ubd (`swap.img`, 256 MiB
  on the disk of the work directory), zswap, THP, and a memory cgroup
  with `memory.max` 64 MiB (T-081).
* `forkburst 64 1500`: 64 children at once, each writes 64 pages; then
  the host counts the stub processes: at most the guest processes, one
  lazy MM for each CPU, and the pool (8 in seccomp mode).
* `uml-smp` boots a second time with `ncpus=4` for `thpsplit`, `tlbsmp`
  and `forkburst` (not with `ncpus=` or `seccomp=off` in `UML_EXTRA`,
  or with `UML_SMP4=off`).
* `userfaultfd`: no check: `CONFIG_USERFAULTFD` is off (T-083). FUSE
  beside `0028`: no check yet.

Results on 2026-12-09 (one host, 4 vCPUs, host kernel 6.18):

* `thpsplit`: `AnonHugePages 4096 kB after the fill; ... contents as
  expected` on `uml`, `uml-smp`, `uml-smp-bbr3` and with `ncpus=4`.
* `tlbsmp` with `ncpus=4`: `lost 0, fork 0, foreign 0, futex 0, other
  0` (48 collapses, 47 compactions).
* `forkburst`: `uml` 1 stub (bound 2); `uml-smp` 10 stubs (bound 11);
  with `ncpus=4` 12 stubs (bound 13). A pooled stub keeps the mappings
  of the MM it served (T-082).
* `swapthp`: a defect: an OOM kill with free swap (T-081). Fixed for the
  UML targets with the zswap shrinker and patch `0044`.
* Each target of `main` that is not `x86_64` failed its boot check:
  `sigbus.c` (T-080) has x86 assembly, and `check.sh` builds `/init`
  for each target from the same files. Fixed in place (`#if
  defined(__x86_64__)`).

Prove: `kernels/linux/build.sh uml-smp all` passes in 26 s (and the
`ncpus=4` boot in 12 s); `uml all` and `uml-smp-bbr3 all` pass;
`tcg-arm64 all` passes. CI time: about 5 s more for each UML boot
(`swapthp` and the 1.5 s sample of `forkburst`), and about 12 s more for
`uml-smp`.

2026-12-11: the normal UML boot check now runs `fusemap`. It mounts a
read-only FUSE file system inside the guest. A child reads a mapped
file. The server delays its reply. The check fails if it sees no
data request, a byte differs, or the reader does not finish in 10 s.
There is no host FUSE mount and no external daemon.

Test: compile the standard boot `/init` with pinned Zig 0.16.0, put
`fusemap` in `/checks`, and boot the `uml-smp` kernel of run 48342178705
(artifact 16306559920) in seccomp mode with `ncpus=2` and `ncpus=4`.
Both runs reported one delayed read, all 4096 bytes correct and
`PODOS-BOOT-OK`. A shifted data pattern and an unanswered read each
failed the check and the guest powered off. The six-target static
`/init` gate passed (`PODOS_WORK=WORK scripts/check.sh boot`).
The signed older BBR3 also passed the isolated FUSE check; the full
init on that binary failed the separate cpuset requirement. The test
host denied ptrace before the ptrace guest could start.

Open: items 2 to 6 and 8 to 10 of the issue; the userfaultfd fault test
after T-083; a release of the updated boot check.

# T-072: CPUSETS, CFS_BANDWIDTH, FANOTIFY and bridge VLAN filtering in the UML kernels (GitHub #42)

**Source:** GitHub #42 (Azathothas, 2026-12-09)
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

Incus in a `uml-smp` guest reports that the kernel lacks
`CONFIG_CPUSETS` (no CPU pinning), `CONFIG_CFS_BANDWIDTH` (no `cpu.max`:
CPU time limits are ignored), `CONFIG_FANOTIFY`, and bridge VLAN
filtering (`BRIDGE_VLAN_FILTERING`, `VLAN_8021Q`). Docker `--cpus` and
`--cpuset-cpus` and systemd `CPUQuota=` need the first two. The ruling
Q3 (2026-12-05) makes a missing kernel feature a defect of podos.

## Premise

Read on 2026-12-09: the issue (author MEMBER) and the `uml-smp-config`
of `podos-20261209-1fe6766` (T-063): `CPUSETS`, `CFS_BANDWIDTH` and
`FANOTIFY` are not set. Not read: the guest and native configs.

## Approach

1. Set the four options in the UML fragments (`uml.config`), and check
   the guest and native fragments for the same options; set each that is
   missing.
2. Add the options to the boot check (read `/proc/config.gz` or the
   cgroup files `cpuset.cpus` and `cpu.max` in the guest).

## Prove

```sh
kernels/linux/build.sh uml-smp all   # cpuset.cpus and cpu.max exist in the guest
kernels/linux/build.sh uml all
```

## Done

Config part, 2026-12-09:

* `uml.config` (`uml`, `uml-smp`, `uml-smp-bbr3`): `CGROUP_SCHED`,
  `FAIR_GROUP_SCHED`, `CFS_BANDWIDTH`, `FANOTIFY`.
* `uml-smp.config`: `CPUSETS` (it depends on `SMP`, so `uml` has none).
* `netfilter.config` (every target but `pvm-host`): `VLAN_8021Q=y`,
  `BRIDGE_VLAN_FILTERING=y` beside `BRIDGE=y`.
* `guest.config` (`native-*`, `pvm-guest`, `tcg-*`): `FAIR_GROUP_SCHED`,
  `CFS_BANDWIDTH`, `CPUSETS`, `FANOTIFY`.
* `host.config` (`pvm-host`, `native-*`): `CGROUP_SCHED`,
  `FAIR_GROUP_SCHED`, `CFS_BANDWIDTH`, `CPUSETS`, `FANOTIFY`,
  `VLAN_8021Q=m`, `BRIDGE_VLAN_FILTERING=y`.
* `boot/init.c`: `cgroup_check` needs the `cpu` controller and, on an SMP
  kernel, the `cpuset` controller in `cgroup.controllers`.

Proof: `kernels/linux/build.sh TARGET source` and `config` pass for each
changed target (every fragment option is in `.config` as written).
Not proved: a kernel build and a boot (the lead runs the Prove commands).

The config stage (`build.sh TARGET source`, then `config`) passes on
each of the 12 targets: `uml`, `uml-smp`, `uml-smp-bbr3`,
`native-x86_64`, `native-arm64`, `pvm-host`, `pvm-guest` and the five
`tcg-*` ("every podos option is set", the rules of `builtin.list`
hold). `cgroup_check()` matches each controller as a word: `cpu` does
not match `cpuset`. Open: a release that compiles and boots each target
with the check.


A separate x86_64 UML boot qualified the `uml-smp` controls on the
artifact of run 48342178705 (commit `73c4326`, kernel SHA-256
`0ab2abedfc72997d1ac747e6a058672dbf1576ac2aa479fcba3c1c7a56719473`).
An unprivileged Incus container under two guest CPUs read back an
effective CPU set of 0 and `cpu.max` of `20000 100000`. A bounded load
increased `nr_throttled` from 4 to 34. Removing the allowance changed
the quota to `max`. A real file open delivered a fanotify event. A
separate bridge accepted VLAN filtering and reported it active.
`images/incus/uml-test.sh` repeats the checks. This does not qualify all
targets or a new release.

2026-12-16, release `podos-20261216-ad0aa94` (run 49869377304): each kernel job passes with the options in its configuration check.

# T-073: Incus in agent-box: the root size, an Incus layer, and the FORWARD policy of Docker (GitHub #42)

**Source:** GitHub #42 (Azathothas, 2026-12-09)
**Category:** feature
**Milestone:** M2
**Priority:** P3
**Effort:** M
**Status:** done

## Problem

Incus system containers run in a `uml-smp` guest, but `apt-get install
incus` fills the 3.1 GB root of `agent-box` (it pulls QEMU, which cannot
run without KVM), and Docker sets the FORWARD policy to DROP, so the
traffic of `incusbr0` is not forwarded.

## Premise

Read on 2026-12-09: the issue (author MEMBER). With
`--no-install-recommends incus-base` and two `DOCKER-USER` rules (accept
from `incusbr0`, and related or established traffic to it), four
containers ran and reached HTTPS. Incus VMs need KVM.

## Approach

1. Decide between a larger root of `agent-box` and an opt-in Incus layer
   (as the Incus profile of T-048): Incus with `--no-install-recommends`,
   its storage on a second disk or a tmpfs.
2. Ship the two `DOCKER-USER` rules as a drop-in of the Incus layer.
3. Document the use in `images/README.md`.

## Prove

```sh
# agent-box with the Incus layer under uml-smp: incus launch of a
# container reaches running, and the container fetches an HTTPS URL
```

## Done

2026-12-09. Part done.

* The two `DOCKER-USER` rules of `incusbr0` are in the image as
  `images/files/agent/etc/systemd/system/docker.service.d/podos-incus.conf`
  (`agent-box` and `agent-box-dev`; `ExecStartPost=-`, so a failed insert
  does not fail `docker.service`).
* `images/README.md`, section Incus in the guest: `incus-base` without
  recommends, a `dir` pool on a tmpfs or a second disk, and the rules.
* `images/boot/dropin-test.sh` (`scripts/check.sh dropin`): the rules name
  only `incusbr0`, and `systemd-analyze verify` loads the drop-in without
  a warning.

The base root stays at its standard size. The opt-in Incus bundle adds
`dnsmasq-base` for managed bridges. `install-external` requires a
separate filesystem at `/var/lib/incus` and guards the daemon when the
filesystem is absent. The no-NIC canary accepts the UML kernel's
inactive, unaddressed SIT fallback, but no attached NIC.

The x86_64 `uml-smp` check of T-072 used the signed
`podos-20261209-20df62d` agent-box root and a freshly built 17-package
amd64 closure of Debian snapshot `20261201T000000Z`. It used no host
network interface. The container got a DHCP lease and resolved the name
of a TLS peer on another guest link. It fetched an HTTPS page using its
test CA before and after Docker restarted. The two rules each occurred
once. The default FORWARD policy stayed DROP. An unrelated bridge had
a working local link but its HTTPS request timed out; the permitted
container still succeeded. After reboot with the tmpfs absent, systemd
refused a daemon start and left no Incus database on the base root.
The test ended with `PODOS-INCUS-UML RESULT 0` and powered off.

2026-12-16, release `podos-20261216-ad0aa94`: `images/incus/uml-test.sh` passes
(`PODOS-INCUS-UML RESULT 0`) with its `uml-smp-linux`, its
`agent-box-amd64.ext4.zst` and its `incus-agent-box-amd64.erofs`. The release run
tests the four bundles, amd64 and arm64. The test in UML is amd64 only.

# T-074: The fixes of an independent review of the series of GitHub #36 for uml-smp (patch 0035)

**Source:** GitHub #36, comments of 2026-12-09 11:2x UTC (Azathothas)
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

An independent review of p0 to p16 found faults that the podos patches
0014 to 0033 do not fix yet. Two are demonstrated: (1) a reboot runs UML
again and kills no child, so pooled stubs of the previous boot survive
and hold its guest memory file (FD 3): 1 to 3 such stubs in 4 of 4 runs;
(2) with `seccomp=off` the stubs keep the host `[vvar]`, `[vdso]` and the
host stack of the stub mapped, in the mode that is the boundary. The
others are from reading: a stub taken from the pool keeps the last batch
and the `CR2` and siginfo of the previous process; `user_page()` reads
the PMD more than one time; the IPI signal can nest in other UML signal
handlers; the CPU pairing table of patch 0033 has a race at its build;
helper threads take the pin of a CPU thread; the spin default does not
count a cgroup v2 `cpu.max` quota; the stub error dump at the host
mapping limit comes for each failed batch. Patch 0032 also leaves
`sha256_blocks_phe()` unused on UML (a compiler warning).

## Premise

Read on 2026-12-09: the review comment and the patch comment
`0034-um-seccomp-fixes-from-a-review-of-the-series.patch` (author
MEMBER; `From: Claude` header, which podos replaces). The patch applies
after 0033 of `uml-smp`; it was tested on `main` at `b74ca73` on an
8-vCPU KVM host: the bench within noise, 0 bad pages, 0 steps back of
MONOTONIC, the maplimit walk with THP `always`, `seccomp=off` without the
three host mappings, and agent-box with Docker `running`. Patch number
0034 is taken by T-063, so this patch is 0035.

## Approach

1. Take the patch as 0035 for `uml-smp` and `uml-smp-bbr3`, with a podos
   header (source, effect, review notes, reproducer); review each of the
   nine parts.
2. Add `__maybe_unused` to `sha256_blocks_phe()` in patch 0032.
3. Add a boot check for the reboot drain if it is cheap (a guest reboot,
   then no stub of the first boot holds the old memory file), and one for
   `seccomp=off` (no `[vdso]` and `[vvar]` in a stub).

## Prove

```sh
kernels/linux/build.sh uml-smp all       # the boot check passes
UML_EXTRA=seccomp=off kernels/linux/boot/check.sh uml-smp BUILT-linux WORK ZIG
```

## Done

2026-12-09, on the local branch `t074` (no release yet).

* Patch `linux-7.3.7/0035` (`uml-smp`, `uml-smp-bbr3`): parts 1, 2, 3,
  6, 7 and 8 of the review, with podos fixes. Patch `0036` (each UML
  target): parts 4 and 9. Part 5 (the IPI signal in the `sa_mask` of
  the other handlers) is not taken: it can deadlock a CPU that waits in
  `smp_call_function()` for a softirq that the timer handler runs. The
  headers of the patches give the verdict of each part.
* Faults that the review did not find, fixed in `0035`: after a reboot,
  1 of 3 stubs still mapped the old memory file with the drain of the
  review (the stub of a lazy `active_mm`, which no task has); the next
  boot inherited the pin of CPU 0 to one host CPU and said
  `UML CPU pinning: off`; the pairing table of the review made later
  callers spin, which can last for ever; `cpu.max` was read at the root
  of `/sys/fs/cgroup` only; `cpu_quota_cap()` put 2392 bytes on a
  kernel stack.
* `0032`: `sha256_blocks_phe()` is `__maybe_unused`; no `unused
  function` warning in the builds of `uml` and `uml-smp`.
* The boot check of each UML target reboots the guest once (`init.c`
  `reboot DIR`, a hostfs mark) and fails when a stub maps the memory
  file of the first boot, or when the pairing differs after the reboot.
  In ptrace mode it fails when a stub maps `[vdso]`, `[vvar]` or
  `[stack]`. `UML_EXTRA="seccomp=off ncpus=1"` runs `uml-smp` in ptrace
  mode.
* `build.sh TARGET all` passed: `uml-smp` ("reboot: 2 stubs; ... stubs
  of the first boot: none", 7 s), `uml` (20 s, "ptrace mode: host
  mappings in the stubs: none"), `uml-smp-bbr3` (7 s, no stub of the first boot).
  `UML_EXTRA="seccomp=off ncpus=1" check.sh uml-smp` passed: "vDSO
  clock: system call", "host mappings in the stubs: none".
* Without the fixes (a `uml-smp` kernel with `0033`, before `0034`):
  the reboot check failed with 9 of 11 stubs on the memory file of the
  first boot and `UML CPU pinning: off` in the second boot; with
  `seccomp=off ncpus=1` it failed with `[vdso]` and `[vvar]` in the
  stub.
* Bench of `uml-smp` (one boot each, this host): `syscall_getppid` 1.7
  to 4.8 us, `clock_gettime` 54 ns, `fork_wait` 0.19 to 0.24 ms,
  `pointer_chase_64m` 117 to 131 ns: within the spread of earlier runs.
* Not verified: the helper widening (part 7) and the `cpu.max` walk
  (part 8) on a host with a quota; part 3 has no check. T-077 records a
  fault of `user_page()` that `0036` does not fix.

2026-12-16, release `podos-20261216-ad0aa94` (run 49869377304): the reboot check finds no stub of the first boot.

# T-075: docker.service does not finish its start under UML when the host CPUs are busy

**Source:** the T-063 measurements on a cloud container (2026-12-09)
**Category:** defect
**Milestone:** M2
**Priority:** P2
**Effort:** M
**Status:** done

## Problem

With 4 busy host loops on a 4-vCPU host, agent-box under `uml-smp`
(`seccomp=on ncpus=4`, `mem=2G`) does not finish the start of
`docker.service` in 60 s. On the idle host it starts in 4 to 5 s. A guest
that is 50 times slower with the host CPUs shared 2 to 1 is not a fair
share of the CPU.

## Premise

Measured on 2026-12-09 on the cloud container (Firecracker guest, host
kernel 6.18.44), the ext4 of `podos-20261209-fdc1262`, one boot each,
4 loops of `sh -c 'while :; do :; done'` beside the guest:

* `uml-smp-linux` of the release, memory file on ext4: `docker.socket`
  at 4.0 s, containerd does not start in 60 s.
* `uml-smp` with patch `0034`, memory file on `/dev/shm` (tmpfs): docker
  starts at 5.5 s and does not finish in 60 s; with `uml_spin=0` too
  (containerd at 5.8 s). The kernel log says `UML CPU pinning: off`.

Not measured: `ncpus=1` and `ncpus=2`, the `uml` (ptrace) kernel, which
guest task waits, and whether the guest moves on after 60 s. The stall of
T-063 (one boot, 240 s) can be this fault with other work on the host.

Measured on 2026-12-09 on a fleet container (GitHub #43: Debian 13, host
kernel 6.12, 4 CPUs) with the kernels and agent-box of
`podos-20261209-20df62d`, `TMPDIR=/dev/shm`, `mem=2G`, and busy loops
pinned to host CPUs (`taskset -c X`):

| Kernel | Load | Options | Result |
| --- | --- | --- | --- |
| `uml-smp` | none | `seccomp=on ncpus=4` | docker.service at 4.4 s |
| `uml-smp` | 1 to 4 loops, nice 0 | default | 6.0 to 9.4 s; 14 of 14 more boots with 4 loops start |
| `uml-smp` | 4 loops | `uml_spin=0` | 4 of 9 boots hang (no start in 90 to 600 s) |
| `uml-smp` | 4 loops | `uml_spin=0 ncpus=1` or `2` | start in about 10 s |
| `uml` | none | default | 10.0 to 10.6 s |
| `uml` | 4 loops, nice 0 | default | 5 of 11 boots hang, the others 15 to 18 s |
| `uml` | 4 loops at nice 19 | default | 5 of 5 start, 11 to 12 s |
| `uml` | 4 loops, UML at nice -10 | default | 10 of 10 hang |

A hang is permanent, not slow: after 600 s the guest is alive and idle
(uptime follows host time, about 70 context switches each second, the
timers of `proc timer_list` fire every 10 ms, no task in state R or D,
no RCU, hung-task or watchdog line). Each thread of dockerd and
containerd sleeps in `futex_wait` (`sysrq t` through mconsole); no thread
is in `epoll_wait`. On the host each UML CPU thread sleeps in `poll` and
each stub in `futex_wait`. So a wake event of the guest is lost under
host CPU contention. The earlier reading "a slow start" is wrong. Patch
0037 is not in that release.

Correction (2026-12-09, later, on the same fleet container, `uml` with 4
loops): the "hang" can be lost console output, not a guest hang. In a
boot whose console stopped after "Starting docker.service", the guest
at 60 s of uptime gave `systemctl is-active docker containerd`: active,
`is-system-running`: running, no pending job; its journal has dockerd
"Daemon has completed initialization" and "Started docker.service" about
8 s after containerd. Lines that a seed script wrote to `/dev/console`
came through; only the status lines of PID 1 stopped, after a similar
number of console lines (269 to 273), with the console on a pipe or on a
file. In 8 such boots Docker was active by about 48 s of guest uptime.
So the counts in the table above were judged by console lines, and can
be console loss. Not known: whether the futex waits of the earlier
`sysrq t` dumps were a real stall. No goroutine dump of a stalled
dockerd was taken (SIGQUIT ends dockerd; systemd starts it again).

Next: judge each boot by a guest-side marker on hostfs ("docker active
at uptime X"), with an unseeded load run and a seeded no-load run; if
Docker is active while the console is silent, look at the UML console
path (`con0=fd:0,fd:1`, the console write and its SIGIO, the
`epollctl add err` lines) and compare `/proc/interrupts` of a good and
a bad boot.

## Approach

1. Boot with the busy loops and `ncpus=1`, `2`, `4`; measure the time to
   `docker.service` for each, and under `uml`.
2. Read the host state of the UML threads and stubs during the stall
   (`/proc/PID/task/*/stat`, `wchan`, `perf sched` if present) and the
   guest state (`sysrq` through the console: `t`, `l`).
3. Fix the kernel (the hand-off of patches `0017` and `0022`, the IPI of
   `0015`, the timer) or document the limit with the remedy.

## Prove

```sh
# With 4 busy host loops on a 4-vCPU host, agent-box under uml-smp
# (ncpus=4) has docker.service active in at most 4 times the idle time.
```

## Done

2026-12-24. The kernel is not at fault: docker starts, and only its console line is
missing. Each boot below ran `agent-box` of `podos-20261216-ad0aa94` on 4 host CPUs
with 4 busy loops, Linux 7.4 (the kernels of run 51639828304 and of `wip/perf`). A
unit in the guest waited for `docker.service` and wrote to `/dev/console`:

| Kernel | Options | docker active, no job left | "Started docker.service" on the console |
| --- | --- | --- | --- |
| `uml` | default | 6 of 6, at 69 to 116 s | 0 of 6 |
| `uml-smp` | `ncpus=4 uml_spin=0` | 6 of 6, at 13 to 27 s | 0 of 6 |
| `uml-smp` | `ncpus=4` | 3 of 3, at 15 to 20 s | 0 of 3 |
| `uml` | `systemd.mask=getty@tty1.service` | 4 of 4 | 4 of 4 |

PID 1 stops its status lines itself. `getty@tty1` has `Type=idle`: it waits at
most 5 s for the other jobs. When it gives up, `manager_dispatch_idle_pipe_fd()` of
systemd 257 sets `no_console_output`, so that the lines do not spill into the
login prompt, and `manager_should_show_status()` prints none from then on. On a busy
host docker needs more than these 5 s. The lines come back at the stop, when the
getty has ended.

The `futex_wait` of all threads of dockerd in the first report is what an idle
dockerd looks like. A test must not judge a unit by the console: ask `systemctl
is-active`, or mask the getty.

# T-076: The words uml_spin= and uml_pin= go on to the init of the guest

**Source:** the T-063 measurements (2026-12-09)
**Category:** defect
**Milestone:** M2
**Priority:** P3
**Effort:** S
**Status:** done

## Problem

With `uml_spin=0` on the command line, the kernel log of `uml-smp` says
`Unknown kernel command line parameters "uml_spin=0", will be passed to
user space.` The kernel uses the value, but init gets the word too.

## Premise

Read on 2026-12-09: `uml_spin_setup()` (patches `0017` and `0022`) and
`uml_pin_setup()` (patch `0033`) in `arch/um/os-Linux/skas/process.c`
return without `*add = 0`. `set_uml_dir()` and `uml_tmpdir=` (patch
`0034`) set it.

## Approach

1. Set `*add = 0` in both setup functions, in the patch that adds each.
2. The boot check gives `uml_spin=` and `uml_pin=` in `UML_EXTRA` once
   and requires no `Unknown kernel command line parameters` line.

## Prove

```sh
UML_EXTRA="uml_spin=0 uml_pin=0" kernels/linux/build.sh uml-smp boot
# the console log has no line "Unknown kernel command line parameters"
```

## Done

2026-12-09, on the local branch `t074` (no release yet).

* `*add = 0` in `uml_spin_setup()` (patch `0017`),
  `um_vdso_hostclock_setup()` (`0023`) and `uml_pin_setup()` (`0033`),
  in the patches that add them. `uml_tmpdir=` (`0034`), `seccomp=`,
  `ncpus=` and `uml_dir=` set it already.
* The boot check gives `uml-smp` and `uml-smp-bbr3` the words
  `uml_pin=1 uml_spin=auto vdso_hostclock=on` (the defaults), and
  `/init` checks `noarg uml_` (each UML target) and `noarg
  vdso_hostclock`: no word of its argv or environment may start with
  them (the kernel gives a word with `=` to init as a variable).
* Without the fix (the `uml-smp` build of T-074): the check failed with
  `noarg: init got "uml_pin=1"`, `"uml_spin=auto"` and
  `"vdso_hostclock=on"`. With it: `build.sh uml-smp all` passed (7 s),
  `build.sh uml all` passed (20 s, `uml_dir=` checked), and
  `UML_EXTRA="uml_spin=0 uml_pin=0" check.sh uml-smp` passed with
  `UML CPU pinning: off (uml_pin=0)` and no line `Unknown kernel command
  line parameters`. `uml-smp-bbr3`: the source and config steps passed.

2026-12-16, release `podos-20261216-ad0aa94` (run 49869377304): the `noarg` check passes.

# T-077: user_page() of UML uses a guest page with no reference

**Source:** the review of patch 0036 (T-074, 2026-12-09)
**Category:** defect
**Milestone:** M2
**Priority:** P2
**Effort:** M
**Status:** done

## Problem

`user_page()` in `arch/um/kernel/skas/uaccess.c` finds the page of a
guest address from the page tables, with no lock of the MM and no page
reference. `do_op_one_page()` then copies to or from that page. On SMP
(`uml-smp`), a second thread of the same guest process can `munmap()`
the range on another CPU between the lookup and the copy: the page goes
back to the allocator, and the kernel copies into a page that has a new
owner. A THP collapse or split (patch `0030`) can also free the PTE
table that the lookup read.

## Premise

Read on 2026-12-09 in the tree of `uml-smp` (Linux 7.3.7 with patches
`0002` to `0036`): `user_page()` and `maybe_map()` take no reference;
`buffer_op()` holds no `mmap_lock`. Not reproduced. Upstream UML has the
same code; podos patches `0029` and `0030` keep it.

## Approach

1. Write a guest test: one thread `read()`s a file into a buffer in a
   loop, a second thread `munmap()`s and `mmap()`s the buffer; a third
   process checks its own pages for foreign data.
2. Take a reference in `user_page()` (`try_get_page()` on a page read
   under RCU, as lockless GUP does) and drop it after the copy, or take
   `mmap_read_lock()` around `buffer_op()`.
3. Measure the `syscall_getppid` and `page_fault` lines of the bench
   before and after.

## Prove

```sh
kernels/linux/build.sh uml-smp all   # the new guest test passes
```

## Done

2026-12-09, on the local branch `t067` (no release yet), in patch
`linux-7.3.7/0037` of T-067 (`uml-smp`, `uml-smp-bbr3`).

* The bug is real on SMP: a user copy walks the page tables of the MM
  with no lock and no reference, and a flush on another CPU did not
  wait for it. Approach 2 of this entry is not taken: a reference
  (`try_get_page()`) alone does not keep a PTE table that a collapse
  frees, and `mmap_read_lock()` around each copy costs each system call.
* Instead the copy is a reader of the TLB, as on x86: `maybe_map()`
  records the MM in a per-CPU slot (preemption off) from before the walk
  to the end of the copy (`do_op_one_page()` and the two futex
  operations), and `um_tlb_flush_wait()` waits for each other CPU whose
  slot holds the MM. munmap, a THP collapse or split and migration free
  or copy the page (and a collapse the PTE table) only after the flush.
* No check makes the fault of this entry fail: the `tlbsmp` check of
  T-067 runs the second thread in the same MM, which waits for the
  turnstile, and its frees found no foreign data on main in 4 runs. The
  checks of T-067 pass with the slot (lost 0, foreign 0).
* `uml` (one CPU) does not need it and does not carry it.

2026-12-16, release `podos-20261216-ad0aa94` (run 49869377304): `tlbsmp` passes with the futex operations.

# T-078: Seccomp mode: a boot option that keeps no memory FD in the stub between batches (GitHub #40, ask 3)

**Source:** GitHub #40 (Azathothas, 2026-12-09), ask 3; T-068
**Category:** feature
**Milestone:** M2
**Priority:** P3
**Effort:** M
**Status:** open

## Problem

In seccomp mode (`uml-smp`, `uml-smp-bbr3`) each stub holds the guest
memory file as FD 3 for its whole life (patch `0016`). Guest user code
runs in the stub process, so it can reach all guest memory with an
`mmap()` of FD 3 from the stub code page. Patch `0039` (T-068) narrows
the filter, but it cannot forbid that `mmap()`: the kernel maps guest
pages with the same call and any file offset. Thus a `uml-smp` guest is
not a boundary between its local users.

## Premise

Read on 2026-12-09 in the tree of `uml-smp` (patches up to `0039`):
before `0016` the stub received the FD with `recvmsg()` for each batch
that maps and closed it after the batch, as `0025` does in ptrace mode.
Guest code does not run in the stub process during a batch: the threads
of one MM take the turnstile of the MM in turn. Guest code can write the
stub data pages; a fix must not let it take the FD from a batch that it
prepared. The issue asks for this only if a seccomp-mode guest is ever
offered to more than one tenant.

## Approach

1. Add a boot option (for example `uml_stubfd=0`) that sets
   `seccomp_physmem = 0` in the stub data and makes `get_stub_fd()` send
   the memory FD for each batch that maps, as before `0016`.
2. In that mode, let the filter of `0039` permit an `mmap()` with an FD
   that `recvmsg()` gives (the lowest free numbers, at most
   `STUB_MAX_FDS`), and check that no FD stays after a batch.
3. Measure the bench (`page_fault`, `fork_wait`, `fork_exec`) with and
   without the option, the median of 3 alternated runs.
4. Check in the `idle` step that no stub holds an FD other than 0 with
   the option.

## Prove

```sh
UML_EXTRA=uml_stubfd=0 kernels/linux/build.sh uml-smp all   # stub FDs: 0 only
```

# T-079: Seccomp mode: the stub keeps its start stack, and a host vvar page kills it with SIGBUS

**Source:** the work on T-060
**Category:** defect
**Milestone:** M2
**Priority:** P3
**Effort:** S
**Status:** done

## Problem

In seccomp mode (`uml-smp`, `uml-smp-bbr3`) the unmap of a new MM stops
at `TASK_SIZE` (patches `0023`, `0035`): the stub keeps all of the range
from `TASK_SIZE` to the stub pages, also the rest of its start stack (the
copy of `/proc/self/auxv` with `AT_RANDOM`). Guest code runs in the stub
and can read it. Also, a read of a host `[vvar]` page with no backing
(for example the time namespace page) gives the stub `SIGBUS`. The stub
of seccomp mode has no handler for `SIGBUS`, so the stub dies, and the
process gets `SIGSEGV` from UML (`wait_stub_done_seccomp : failed to
wait for stub`). Only that process is hit; `uml-smp` is for trusted
images.

## Premise

Seen on 2026-12-09 with the `hostvdso` probe of T-060 on `uml-smp`
(`seccomp=on`): the child that read the pages from 1 MiB below the host
vDSO died by signal 11 within the first 259 pages, after the console
line above. In ptrace mode (`uml`) the same probe passes: UML relays the
`SIGBUS` to the guest. Not measured: which page.

## Approach

1. Take `stub_host_vdso()` of patch `0041` into `0023` for seccomp mode:
   keep only the host `[vvar]`, `[vvar_vclock]` and `[vdso]`, and unmap
   the start stack.
2. Add `SIGBUS` to the signals that the seccomp stub handles, or make
   UML give the guest `SIGBUS` for such a fault.
3. Run `hostvdso 1` for `uml-smp` too.

## Prove

```sh
kernels/linux/build.sh uml-smp all   # hostvdso 1 passes: 0 readable pages outside the host vDSO
```

## Done

2026-12-09, on the local branch `t079` (no release yet).

Patch `linux-7.3.7/0042` (`uml-smp`, `uml-smp-bbr3`), a new patch after
`0040`, not an edit of `0023` or `0035`: `0036` to `0040` use the context
of those two patches, and `0041` is the same change for `uml`.

* `start_userspace()` calls `stub_host_vdso()` of `0041` (seccomp mode
  and `um_host_clock` only): the stub keeps the host `[vvar]`,
  `[vvar_vclock]` and `[vdso]` only if they are adjacent, lie between
  `TASK_SIZE` and the stub pages, and the `[vdso]` holds the host
  function. `init_new_context()` unmaps all else below the stub pages
  (two unmaps that end at or below the stub pages: the filter of `0039`
  permits them). `HOST_VDSO_GAP` goes. In ptrace mode, with the system
  call clock or on any fault, the stub keeps no host page.
* The seccomp stub handles `SIGBUS` (exit code 22 if `rt_sigaction()`
  fails); the kernel takes the fault address from the signal frame and
  relays `SIGBUS` to the guest process, as in ptrace mode.

The boot check: `hostvdso 1` for each UML target; `hostvdso.c` also
counts the pages that give `SIGBUS`. `stub_fds` and `uml_maps_check`
move to `kernels/linux/boot/umlstubs.sh` (`check.sh`: 485 to 410 lines).
The maps check now runs in both modes: no stub may map `[stack]` or
`[anon]`, and with the host clock each stub must map `[vdso]`.

Measured on 2026-12-09 on one host (4 vCPUs, host kernel 6.18, `tsc`):

* `kernels/linux/build.sh uml-smp all` passes: `vdso: 6 clocks in
  order with the system call, MONOTONIC 1000000 reads with no step
  back, a sleep of 0.5 s agrees`; `hostvdso: ... 33023 pages up to the
  stub: 5 readable at the host vDSO, 0 elsewhere, 3 give SIGBUS`;
  `seccomp mode: host mappings in the stubs (host clock 1): [vdso] x12,
  [vvar] x12, [vvar_vclock] x12`; stub filter 42 cases pass.
* `kernels/linux/build.sh uml-smp-bbr3 all` passes with the same
  `hostvdso` and maps lines; `clock_gettime` 52 ns.
* `UML_EXTRA="seccomp=off ncpus=1"` (`uml-smp`) passes: `hostvdso: the
  stub gives no host function`, `ptrace mode: host mappings in the
  stubs (host clock 0): none`, `clock_gettime` 29.0 us.
  `UML_EXTRA=vdso_hostclock=off` passes: seccomp mode, host clock 0, no
  host mapping, `clock_gettime` 4.3 us.
* `kernels/linux/build.sh uml all` passes with the new check
  (`hostvdso`: 3 pages give `SIGBUS`; `[vdso] x3`).
* Negative control: the `uml-smp` build of `main` (`2031894`) with the
  new check fails: `hostvdso: the child died by signal 11 (a dead
  stub?)`, and `host mappings in the stubs: ... [anon] x9`.
* Bench of `uml-smp`, median of 3 interleaved boot checks, `main` to
  `0042`: `clock_gettime` 54 to 54 ns, `fork_wait` 214 to 208 us,
  `fork_exec` 333 to 333 us, `page_fault` 6.9 to 7.1 us. No change
  beyond the noise between runs.

Not proven: a host whose host vDSO data pages are not adjacent to its
`[vdso]` (then the stub keeps no host page and the guest uses the system
call clock). Open: a release that runs these checks.

2026-12-16, release `podos-20261216-ad0aa94` (run 49869377304): `hostvdso` and `sigbus` pass in seccomp mode.

# T-080: UML relays a SIGBUS of guest code in ptrace mode with a stale fault address

**Source:** the work on T-079
**Category:** defect
**Milestone:** M2
**Priority:** P3
**Effort:** S
**Status:** done

## Problem

In ptrace mode (`uml`, and `uml-smp` with `seccomp=off`) `userspace()`
reads the fault data of the stub (`get_skas_faultinfo()`) for `SIGSEGV`
only. For `SIGBUS` it reads the siginfo with `PTRACE_GETSIGINFO`, but
`relay_signal()` takes the address from `regs->faultinfo`, which holds
the last `SIGSEGV`. The guest process gets `SIGBUS` with a wrong
`si_addr`. Patch `0042` fixes this for seccomp mode only (it reads the
fault data from the signal frame).

## Premise

Read on 2026-12-09 in `arch/um/os-Linux/skas/process.c` and
`arch/um/kernel/trap.c` of the `uml-smp` tree. Not measured: a guest
program that prints `si_addr`. Upstream has the same code.

## Approach

1. For `SIGBUS` in ptrace mode, take the address from `si_addr` of the
   siginfo of `PTRACE_GETSIGINFO` (or read the fault data as for
   `SIGSEGV`).
2. Make `hostvdso.c` check that `si_addr` of each `SIGBUS` lies in the
   page that it read.

## Prove

```sh
kernels/linux/build.sh uml all       # hostvdso: si_addr of each SIGBUS is the read page
kernels/linux/build.sh uml-smp all
```

## Done

2026-12-09, on the local branch `t080` (no release yet).

Patch `linux-7.3.7/0043` for `uml`, `uml-smp` and `uml-smp-bbr3` (the
same code path: `uml-smp` with `seccomp=off` uses `userspace()` of
ptrace mode). It applies to both trees with offsets only.

* `relay_signal()` gives the guest the `si_addr` of the host siginfo of
  the stub (`PTRACE_GETSIGINFO` in ptrace mode, the signal frame in
  seccomp mode), not `FAULT_ADDRESS()` of the fault data. This also
  fixes `SIGILL`, `SIGFPE`, `SIGTRAP` and the `SIGBUS` of the alignment
  check (`BUS_ADRALN`, `si_addr` NULL) in both modes: the fault data
  held an earlier page fault there.
* Ptrace mode: `get_skas_faultinfo()` takes the signal, and the kernel
  reads the fault data for `SIGBUS` as for `SIGSEGV`, so the guest
  signal frame gets the cr2, error code and trap number of the `SIGBUS`.
  The stub handles `SIGBUS` with its `SIGSEGV` handler (exit code 23 if
  `rt_sigaction()` fails). The call runs before the filter of `0026`,
  and the handler makes no system call.
* Ptrace mode: `PTRACE_GETSIGINFO` runs before the stub handler. Before,
  for `SIGSEGV` it read the `SIGTRAP` of the handler.

The boot check of each UML target: `sigbus` (`linux/boot/sigbus.c`): a
read past the end of a truncated file mapping gives `SIGBUS`
(`BUS_ADRERR`) at the address read (the guest kernel path); an
unaligned read with `EFLAGS.AC` gives `SIGBUS` (`BUS_ADRALN`) with
`si_addr` NULL, as on the host. `hostvdso 1` also checks that each
`SIGBUS` has its `si_addr` in the page read.

Measured on 2026-12-09 on one host (4 vCPUs, host kernel 6.18):

* `kernels/linux/build.sh uml all` passes: `hostvdso: ... 3 give
  SIGBUS, 0 of them with a wrong si_addr`; `sigbus: a read past the end
  of a file mapping gives SIGBUS at the address read; an unaligned read
  with the alignment check gives SIGBUS at (nil)`; stub filter 25 cases
  pass.
* `kernels/linux/build.sh uml-smp all` passes with the same `hostvdso`
  and `sigbus` lines; stub filter 42 cases pass.
* Negative control: `uml` of `main` (`c1877a2`) with the new checks
  fails: `hostvdso: SIGBUS of a read at 0x7ffff7ff8000 has si_addr
  0x7ffff7ff6000` (3 of 3 wrong), and `sigbus: an unaligned read with
  the alignment check gave signal 7 code 1 at 0x40011018`. The file
  mapping case passes on `main`: the guest kernel gives that `SIGBUS`.
* Bench of `uml`, one run each, `main` to `0043`: `page_fault` 88.3 to
  87.1 us, `fork_wait` 1.08 to 1.10 ms. No change beyond the noise.

Not proven: `uml-smp-bbr3` (the same patch list plus BBRv3); `uml-smp`
of `main` with the new checks; `UML_EXTRA="seccomp=off"` for `uml-smp`
(no host `[vvar]` page there, so only `sigbus` applies). Open: a
release that runs these checks.

2026-12-16, release `podos-20261216-ad0aa94` (run 49869377304): the `sigbus` check passes for `uml`, `uml-smp` and `uml-smp-bbr3`.

# T-081: zswap without its shrinker: a memory cgroup at memory.max gets an OOM kill and no swap

**Source:** the work on T-071
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

zswap of 7.3 keeps a page that does not compress as it is, and charges
each zswap page to the memory cgroup of the page. Only the zswap shrinker
(`zswap.shrinker_enabled`) or the global pool limit writes zswap pages
to the swap device. The UML and guest fragments set `CONFIG_ZSWAP` but
not `CONFIG_ZSWAP_SHRINKER_DEFAULT_ON` (the host fragment sets it). A
process in a cgroup with `memory.max` below its working set then fills
the cgroup with zswap pages, and the OOM killer of the cgroup ends it,
while the swap device stays empty. Containers with a memory limit (Docker
`--memory`, systemd `MemoryMax=`) are such processes.

## Premise

Measured on 2026-12-09 with the `swapthp` check of T-071 on `uml-smp`
(192 MiB of THP memory, half of the pages random words, `memory.max`
64 MiB, a 256 MiB swap ubd); a boot runs `tlbsmp 10`, `thpsplit`, then
`swapthp` two or three times:

* Shrinker off (the config of `main` 58690de): 3 of 3 runs `pswpout 0,
  zswpout 32440, ... oom_kill 1`.
* Shrinker on: the first run of each boot `zswpout 32440, zswpwb 6472,
  ... oom_kill 1` (3 of 3 boots), each later run passes (`zswpwb`
  about 74000, peak 87 MiB, above `memory.max`). Without `tlbsmp` and
  `thpsplit` before it, 5 of 5 runs pass.
* `zswap.enabled=0`: 2 of 2 pass (peak 64 MiB). `transparent_hugepage=
  never`: the same OOM kill: THP is not the cause.
* Shrinker on and zswap rejects a page that does not compress (patch
  `0044`): 5 of 5 pass (`pswpout` about 41090, peak 64 MiB).

Read in `mm/zswap.c`: `zswap_compress()` stores such a page with
`dlen = PAGE_SIZE`; `zswap_shrinker_count()` returns 0 when the shrinker
is off. Not measured: a guest target under QEMU (the `swapthp` check runs
on the UML targets only).

## Approach

1. Set `CONFIG_ZSWAP_SHRINKER_DEFAULT_ON=y` in `uml.config` and
   `guest.config`, as in `host.config`.
2. Check `/sys/module/zswap/parameters/shrinker_enabled` in the boot
   check of each target (the UML `/checks` list and `tune[]` of
   `init.c`).
3. Patch `0044` for the UML targets: zswap rejects a page that does not
   compress, and `swap_writeout()` writes it to the swap device.
4. Add `0044` to the guest, native and `pvm-*` targets, and run
   `swapthp` in their boot check (it needs a swap disk under QEMU).

## Prove

```sh
kernels/linux/build.sh uml-smp all   # swapthp: oom_kill 0, each word read back
kernels/linux/build.sh tcg-arm64 all # tuning: zswap zstd with the shrinker
```

## Done

2026-12-09, on the local branch `t071` (no release yet). Steps 1 to 3.

* `uml.config` and `guest.config` set `CONFIG_ZSWAP_SHRINKER_DEFAULT_ON=y`.
  The UML `/checks` list and `tune[]` of `init.c` check
  `/sys/module/zswap/parameters/shrinker_enabled`.
* Patch `linux-7.3.7/0044` (`uml`, `uml-smp`, `uml-smp-bbr3`):
  `zswap_compress()` rejects a page that does not compress, and
  `swap_writeout()` writes it to the swap device.
* `kernels/linux/build.sh uml-smp all` passes: `swapthp: ... pswpout
  41117, zswpout 41119, zswpwb 0, ... peak 64 MiB, oom_kill 0; each word
  read back`. `uml` and `uml-smp-bbr3` pass with the same line (pswpout
  41196 and 41068).
* `kernels/linux/build.sh tcg-arm64 all` passes: `tuning: zswap zstd
  with the shrinker, bbr, fq, thp madvise where offered, mglru`.

2026-12-24, on the branch `wip/targets74` (Linux 7.4). Step 4, for the
`native-*` and `tcg-*` targets: each carries `linux-7.4/0044` (the patch
ported to 7.4: `zswap_compress()` takes a folio). `init.c` runs the list file
`/extra` after the default lists, and `check.sh` gives each QEMU target but
`pvm-host` a 128 MiB swap disk and `swapthp /dev/vda 96 32`. `swapthp` uses
the page size of the kernel: `swapon` refused a header of 4 KiB on
`tcg-loongarch64` (16 KiB) and `tcg-ppc64le` (64 KiB), and with 64 KiB pages
the old pattern had no page that does not compress. Run 51505421653:
`native-x86_64` pswpout 32842, `tcg-arm64` 32866, `tcg-riscv64` 32834, each
`peak 32 MiB, oom_kill 0; each word read back`.

2026-12-24, second part. The KVM boot of `record.sh` had no swap disk, so
`native-x86_64` and `pvm-guest` failed on each host with `/dev/kvm`; it has one
now, and both record `boot kvm-guest 2` (run 51640988184). In that run each of
the 11 targets writes to the swap device with `oom_kill 0`:
`tcg-s390x` (virtio-blk-ccw) pswpout 20590, `tcg-loongarch64` 5145.

Released in `podos-20261225-013ed82`.

# T-082: A pooled stub keeps the host mappings of the MM it served

**Source:** the work on T-071
**Category:** research
**Milestone:** M2
**Priority:** P3
**Effort:** S
**Status:** done

## Problem

Patch `0020` puts the stub of a destroyed MM into the stub pool of
seccomp mode (8 stubs). The stub unmaps the guest range only when a new
MM takes it from the pool. Until then the stub keeps each host mapping
of the memory file that the old MM had: host VMAs and host page tables,
and host mappings of guest pages that the guest gave to other processes
since. Only stub code runs in a pooled stub, so no guest code reads
these pages; the cost is host memory and host VMAs.

## Premise

Measured on 2026-12-09 with the `forkburst` check of T-071 on `uml-smp`
(after the `swapthp` check, whose child mapped 192 MiB): 11 stubs, 3186
mappings of the memory file in total, 2639 in one stub. After a burst
of 64 small children only, with `ncpus=4`: 12 stubs, 287 mappings, at
most 71 in one stub. The patch header of `0020` names this behaviour.
Not measured: the host page-table memory of the pooled stubs, and the
cost of an unmap at the put.

## Approach

1. Measure `VmPTE` and the number of VMAs of each pooled stub after
   `swapthp`, then queue the unmap of the guest range in
   `stub_pool_put()` (one stub run) and measure `fork_exec` and
   `fork_wait` of the bench before and after.
2. Keep the change only if the bench does not get slower by more than
   the noise; then let `cover.sh` fail when a stub of the pool maps the
   memory file.

## Prove

```sh
kernels/linux/build.sh uml-smp all   # forkburst: the pooled stubs map no memory file
```

## Done

2026-12-24. Patch `linux-7.4/0111` for `uml-smp` and `uml-smp-bbr3`. The stub
counts its `mmap()` calls. When the MM of a stub with more than 256 goes away, the
stub unmaps the guest range before it goes to the pool. `forkburst` ends with a
child of 1200 separate pages: on the kernel of run 51596361011 one stub of the
pool kept 1207 mappings in each of 4 boots, and the check fails.

Bench of three kernels in turn on one runner, 48 samples each (run 51645810304),
median: `fork_exec` 341 us before, 395 us with an unmap at each exit, 340 us with
`0111`; `fork_wait` 145, 161 and 145 us. So the patch unmaps only the stubs of large
processes. On `uml-smp` of run 51640988184 the stubs keep 92 mappings in total.

# T-083: userfaultfd is off in each kernel target but s390x

**Source:** the work on T-071
**Category:** defect
**Milestone:** M2
**Priority:** P3
**Effort:** S
**Status:** done

## Problem

No podos fragment sets `CONFIG_USERFAULTFD`, and the `x86_64` and
`arm64` defconfigs do not set it. The kernels do not have
`userfaultfd()` or `/dev/userfaultfd`. CRIU lazy restore and the
post-copy migration of QEMU and Firecracker snapshots need it. The ruling
Q3 (2026-12-05) makes a missing kernel feature that a consumer needs a
defect. The UML check of T-071 for a fault that `userfaultfd` resolves
beside patch `0028` is not possible without it.

## Premise

Read on 2026-12-09: `# CONFIG_USERFAULTFD is not set` in the `.config`
of `uml`, `uml-smp` and `tcg-arm64`; `arch/s390/configs/defconfig` sets it. Not read:
the `.config` of the other targets. The kernel default of
`vm.unprivileged_userfaultfd` is 0: an unprivileged process gets
`userfaultfd()` only with `UFFD_USER_MODE_ONLY` or through the
`/dev/userfaultfd` permissions.

## Approach

1. Set `CONFIG_USERFAULTFD=y` in `guest.config`, `host.config` and
   `uml.config`; keep `vm.unprivileged_userfaultfd` at 0.
2. Add a `uffd` check to `cover.c`: a thread resolves a missing-page
   fault of a second thread with `UFFDIO_COPY`, also on a huge-page
   region and after a spurious fault of `0028` (UML).
3. On UML, check that the fault of the stub reaches the guest kernel
   and that a page that `UFFDIO_COPY` fills gets its host mapping.

## Prove

```sh
kernels/linux/build.sh uml-smp all   # uffd: the fault is resolved
kernels/linux/build.sh tcg-arm64 all
```

## Done

Partial, 2026-12-24, on the branch `wip/targets74`. `guest.config`,
`host.config` and `uml.config` set `CONFIG_USERFAULTFD=y`, and the guest and
host fragments `CONFIG_CHECKPOINT_RESTORE=y`, which CRIU also needs.
`uml-inproc` keeps it off. The check `uffd` (`linux/boot/feat.c`): a second
thread resolves a read and a write fault with `UFFDIO_COPY`. It passes on
the six targets of run 51505421653 that T-097 names, and on `uml-smp` (run
51525511661).

2026-12-24, second part. `uffd` also takes a region of 4 MiB with
`MADV_HUGEPAGE`: two faults of the first 2 MiB get one page each, one fault of
the second 2 MiB gets all of it in one `UFFDIO_COPY`, and after two
`mprotect()` calls each page has its bytes. It
passes on all 11 targets of run 51640988184. `uml-inproc` cannot have
the option: the host fills a private page at its first touch, so the guest
kernel sees no fault (`uml-inproc.config`).

# T-084: The gate builds the /init of the boot check for each architecture

**Source:** the release runs 48311879299 and 48333677405 (2026-12-09)
**Category:** chore
**Milestone:** M3
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

Two release runs failed late for a fault of the boot check that the
gate does not see. Run 48311879299: `check.sh` stopped with no line on
each target but UML (a `grep` with no match under `set -euo pipefail`).
Run 48333677405 would fail on each target but x86_64: `sigbus.c` held
x86 assembly, and `check.sh` builds `/init` from the same files for each
architecture. The workers proved their changes on the UML targets only.

## Premise

`ci.yml` runs `scripts/check.sh all` (line cap, shellcheck, pins, record)
and builds no C file of `kernels/linux/boot/`. A local proof that builds
`/init` with the pinned zig for the six triples (x86_64, aarch64,
riscv64, powerpc64le, s390x, loongarch64) takes seconds.

## Approach

1. Add a check `boot` to `scripts/check.sh`: when the pinned zig is
   present, build `/init` (the file list of `check.sh`) for each of the six
   triples with `-Werror`; when it is absent, say so in one line.
2. Give `ci.yml` the pinned zig (the tools cache of `kernels/`) so that
   the check runs on each push. Change `ci.yml` only when no release runs.

## Prove

```sh
sh scripts/check.sh boot   # six triples build; a planted x86 asm line fails it
```

## Done

2026-12-09. Step 1: `scripts/check.sh boot` builds `/init` of the boot
check for the six triples (x86_64, aarch64, riscv64, powerpc64le, s390x,
loongarch64) with the pinned zig, `-static -Os -Werror`. It takes the file
list from the `"$zig" cc` line of `kernels/linux/boot/check.sh`. The zig is
`$PODOS_WORK/tools/zig/zig` (default `.work/linux`); when it is absent, the
check prints one skip line and passes. All current files build without a
warning. A planted x86 `asm` line makes the check fail and name each
triple but x86_64.

2026-12-24. Step 2: `ci.yml` has the pinned zig, in a cache with the key of
`kernels/toolchain.env`, and the pinned shellcheck of `images/pin.env`.
`scripts/check.sh all` runs its parts side by side. Run 51625675969 (empty
cache) and run 51629134660 (full cache: 76 s for the whole workflow, 69 s
before the change) print `check: boot: pass`.

# T-085: boot_requirements in each kernel manifest (PodUtils/podcrates#327)

**Source:** `PodUtils/podcrates#327` (COORD-182, from `PodUtils/podvm#814`)
**Category:** feature
**Milestone:** M3
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

podvm needs to know, before a boot, what a kernel of podos asks of the
host and what it gives: the CPU ISA level, the mode (how it runs), the
grade of isolation, the CPU counts that the boot check proved, and that
the release is static. No `*-artifact.json` (schema `podos-artifact-1`)
carries these facts; podvm and podcrates cannot read them, and the reader
of podcrates refuses a field that it does not know.

## Premise

Read on 2026-12-09: `PodUtils/podcrates#327` (author COLLABORATOR). The
kernel manifests of `podos-20261209-20df62d` have `arch`, `linking`,
`tuning`, `vcpus_max`, `uml` (modes, the mode line) and, for `pvm-host`,
`host_notes`. A default target builds for the baseline of its
architecture (call C4).

## Approach

1. Define `boot_requirements` in the kernel manifests with a closed list
   of values for each field, and write it from the target files (each
   target states its own values; no guess at build time):
   `cpu_isa_level` (per architecture), `mode` (each mode the kernel
   boots in), `isolation_grade` (per mode), `ncpus_verified` (the CPU
   counts of the boot checks of the release), `static_release_compliant`
   (each shipped program is static: `linking` and `check-static.sh`).
2. Document the shape in `kernels/README.md` (the manifest section),
   with the type of each field and the closed lists.
3. Answer COORD-016 with the exact shape and the first release that
   has it.
4. Read pull request #50 (branch `wip/t085-boot-requirements-contract`,
   not merged) first. It holds a candidate contract with tests. Its result
   for this entry: the schema `podos-artifact.v1` of podcrates v0.93.0, which
   podvm pins, refuses an unknown field. podcrates must accept
   `boot_requirements` before a release writes it. One boot does not prove a
   minimum CPU ISA, and a count belongs to the mode that the check booted.

Done on 2026-12-24: the code and the document. The manifests are
`podos-artifact-2` (no reader of version 1 is kept, a ruling of the owner):
each one has a `kind`; a kernel has `boot_requirements` and no `vcpus_max` and no
`uml`, whose facts are in its modes. podos writes it first, because podcrates
waited for a release with the field (`PodUtils/podcrates@T-4190`) and podos
waited for podcrates. The values come from the build
(`kernels/linux/bootreq.py`, `kernels/linux/boot/record.sh`), and the shape is
`kernels/linux/kernel-manifest.schema.json`. The branch of #50 is not merged:
its contract is the base of the schema, and its private probe has no use now.
Left: the first release with it, its tag in #44, and the answer of podcrates.

## Prove

```sh
kernels/linux/build.sh uml-smp all   # uml-smp-artifact.json has boot_requirements
python3 -I kernels/linux/tests/bootreq-test.py
python3 -I kernels/linux/bootreq.py --verify DIR   # DIR: the assets of a release
python3 kernels/sets.py --verify DIR   # the set digests still verify
```

## Done

2026-12-25. `podos-20261225-013ed82` (run
51774233266, commit `013ed82e`) and `vm-20261225-dac5838` have the manifests `podos-artifact-2`
with `boot_requirements`. GitHub #44 names both releases.
`python3 -I kernels/linux/bootreq.py --verify DIR` over the manifests of the release: `13
manifests of a kernel or a library, 0 faults`. `kernels/linux/tests/bootreq-test.py` is in the
gate, and the gate of run 51774216623 passed. `kernels/sets.py --verify` passed in the publish
job of run 51791634528. The reader of podcrates for these manifests is T-157.

# T-086: The ubd COW file loses bitmap bits on disk, and a later boot reads stale blocks (GitHub #45)

**Source:** GitHub #45
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

A `uml-smp` guest on a COW file (`ubd0=COW,agent-box-amd64.ext4`) powered
off cleanly with data blocks in the COW file whose bits in the bitmap on
disk were clear: 38 of 51,620 allocated 4 KiB blocks after `apt-get
install`, `docker pull`, a git repository and SQLite, on a Google Colab CPU
runtime. The running guest uses the bitmap in memory and sees no fault.
The next boot of the COW reads those blocks from the backing file, and
ext4 reports `iget: checksum invalid`. The issue reads three paths in
`arch/um/drivers/ubd_kern.c`: the requeue path of `ubd_submit_request()`
(bits set in memory, the request freed after a failed write to the I/O
thread pipe, the resubmitted request writes no bitmap words), the data
write error path before `update_bitmap()`, and `req->offset += len` in
`do_io()`, which adds the length of the last run only. Asks: prove the
cause, fix it in a podos patch, fix `req->offset`, a test (T-087), and a
COW section in `kernels/README.md`.

## Premise

Read on 2026-12-11: `ubd_kern.c` and `ubd_user.c` of Linux 7.3.7 with the
UML patches of podos (none touched the ubd driver). The pipe is an
`AF_UNIX` stream socket pair, non-blocking at both ends. The queue depth
of a ubd device is 64. With the default send buffer of a Linux host
(`net.core.wmem_default` 212992) 64 pointers do not fill it, so the
requeue path needs a smaller buffer or another host (the Colab runtime
of the report) to run. Not measured on Colab.

## Approach

1. Patch `linux-7.3.7/0046` (test aid): the boot option
   `ubd.pipe_sndbuf=BYTES` and the counter
   `/sys/module/ubd/parameters/requeues`.
2. Patch `linux-7.3.7/0047` (fix): each segment records the bits that it
   set (`new_mask`), and `ubd_unmap_req()` clears them under `dev->lock`
   when the I/O thread does not take the request. The I/O thread writes
   the bitmap words of each segment of a failed request. `do_io()` adds
   the segment length to `req->offset`, and a short read goes on at the
   offset after it. The counter `cow_unmapped` counts the cleared
   requests.
3. Each UML target carries both patches. `kernels/README.md` gets a COW
   section and `kernels/linux/boot/cowcheck.py`.
4. Prove it: the same workload with `ubd.pipe_sndbuf=1` on a kernel with
   `0046` only and on a kernel with `0046` and `0047`.

Steps 1 to 4 are done (2026-12-11, commit `9a4b6c5`, an Ubuntu 22.04 test
machine with 8 vCPUs). The workload on a new COW of `agent-box-amd64.ext4`
of `podos-20261208-766fa28`: 150 files of 1 MiB, 5000 small files, 12000
random 4 KiB writes, a SQLite WAL database, a git repository of 300
files, then `systemctl poweroff`; then `cowcheck.py`, `e2fsck -fn` of a
merge, and a second boot that checks 5480 SHA-256 sums, `PRAGMA
integrity_check` and `git fsck`.

| Kernel | Boot words | requeues | cow_unmapped | Bad blocks | e2fsck | Second boot |
| --- | --- | --- | --- | --- | --- | --- |
| release `uml-smp` | `seccomp=on ncpus=4` | not counted | not counted | 0 of 68282 | clean | all pass |
| `uml-smp`, `0046` only | `seccomp=on ncpus=4 ubd.pipe_sndbuf=1` | 4541 | not counted | 8564 of 68985 | errors | 5480 sums fail, `iget: checksum invalid` |
| `uml-smp`, `0046` and `0047` | `seccomp=on ncpus=4 ubd.pipe_sndbuf=1` | 4836 | 4542 | 0 of 68195 | clean | all pass |
| `uml-smp`, `0046` and `0047` | `seccomp=on ncpus=4` | 0 | 0 | 0 of 67944 | clean | all pass |
| `uml`, `0046` and `0047` | `ncpus=1 ubd.pipe_sndbuf=1` | 4877 | 4562 | 0 of 67903 | clean | all pass |

The requeue path is the cause: forced, it gives the symptom of the report;
with `0047` it runs and leaves no bad block. With the default send buffer
of this host the path does not run. A release proves the entry.

A second run on 2026-12-16 at the merge of #58 (Debian 13, 8 CPUs, the
`uml-smp` of `kernels/linux/build.sh uml-smp all`, a base of
`images/uml-base.py`, `seccomp=on ncpus=4`): with `ubd.pipe_sndbuf=1`
1939 requeues, 1938 `cow_unmapped`, 0 bad of 37163 blocks; with the default
buffer 0 requeues, 0 bad of 37163. In both, the second boot found 6061 right
SHA-256 sums, `PRAGMA integrity_check` ok, `git fsck` clean and no ext4
error.

## Prove

```sh
kernels/linux/build.sh uml-smp all && kernels/linux/build.sh uml all
# boot agent-box on a new COW with ubd.pipe_sndbuf=1, write 200 MiB of files,
# a git repository and a SQLite database, poweroff, then:
python3 -I kernels/linux/boot/cowcheck.py box.cow   # bad=0 with 0047; bad>0 with 0046 only
# boot the COW a second time: each checksum, PRAGMA integrity_check, e2fsck -fn of a merge
```

## Done

2026-12-16, release `podos-20261216-ad0aa94` (run 49869377304): `cow.sh` (T-087) passes for each UML target with more than 100 requeues and no bad block.

# T-087: A COW check in the UML boot checks (GitHub #45, ask 4)

**Source:** GitHub #45
**Category:** feature
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

No boot check of the UML targets boots a COW file two times. A defect that
leaves the bitmap on disk wrong (T-086) passes every check. GitHub #45 asks
for a check: boot on a COW, write a known tree (files with checksums, a
SQLite WAL database), power off, check the bitmap against the data, boot
the COW a second time and verify every checksum, `e2fsck -fn` on a merge
and `PRAGMA integrity_check`; with `ncpus=1` and `ncpus=4`, in seccomp and
ptrace mode, and one time with a small pipe buffer.

## Premise

`kernels/linux/boot/check.sh` boots each UML target with a static `/init`
and a small ext4 (`ext4rw`), not on a COW file. `kernels/linux/boot/cowcheck.py`
(T-086) checks a COW file. Patch `0046` gives `ubd.pipe_sndbuf=`.

## Approach

1. In `kernels/linux/boot/check.sh`, for each UML target: make a small
   ext4 backing file, boot `/init` with `cowwrite` on
   `ubd0=COW,BACKING ubd.pipe_sndbuf=1`, run `cowcheck.py`, boot
   again with `cowread`, which verifies the checksums.
2. Run it with `ncpus=1` and `ncpus=4` for `uml-smp`, and in ptrace mode.

It is a script of its own, `cow.sh` with `cow-init.c`. A log file with
`fsync()` after each piece stands for the SQLite database, so the check needs
no more source.

## Prove

```sh
kernels/linux/build.sh uml-smp boot   # the COW check passes
kernels/linux/build.sh uml boot
```

## Done

2026-12-16. `cow.sh` boots one COW file three times. After each boot it runs
`cowcheck.py` and `e2fsck -fn` on the merged disk, and the next boot compares
each file. `uml-smp` passes with `ncpus=1` (73 requeues), `ncpus=4` (98) and
`seccomp=off` (68), with no bad block. The same kernel without patch 0047
fails 3 of 3 runs after the first boot, with 173 to 209 bad blocks.

# T-088: A COW that moves between hosts: the base, the data disk and the checkpoint (GitHub #46)

**Source:** GitHub #46
**Category:** feature
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** done

## Problem

The state of a UML machine is its COW file. A second host refused the COW
(`mtime mismatch ... of COW header vs backing file`), because each host
gives the decompressed ext4 its own mtime. The issue has six asks: the
mtime and the SHA-256 of the decompressed ext4 in `IMAGE-ARCH-artifact.json`
and a helper that prepares the base; a text that a COW needs the unmodified
base; the bitmap fix (T-086); a seed key for a data disk; the checkpoint of
a live machine with a static `uml_mconsole`; a check that boots a COW two
times (T-087).

## Premise

Read on 2026-12-16: the issue and the pull requests #52, #59 and #61. The
COW header holds the mtime, the size and the path of the base, not a hash.
`BUILDINFO.txt` gives `SOURCE_DATE_EPOCH` and the SHA-256 of the
decompressed ext4. The schema `podos-artifact.v1` of podcrates v0.93.0
refuses a field that it does not know. The release
`uml-utilities-20070815` of static-pkgs has `uml_mconsole`, `uml_moo` and
`uml_mkcow`.

## Approach

1. `images/uml-base.py prepare|verify`: decompress, check the SHA-256, set
   the mtime of `BUILDINFO.txt`, make the base read-only (#52). Done.
2. `podos.data=disk:LABEL` mounts the ext4 of `ubd1` for `/home`,
   `/var/lib/docker` and `/workspace` (#59). Done.
3. `kernels/checkpoint/capture.py` copies a live COW by reflink, and
   `kernels/checkpoint/README.md` gives the steps (#61). Done.
4. Put the mtime and the SHA-256 of the decompressed ext4 in
   `IMAGE-ARCH-artifact.json`: the field `ext4`, also with the size. Done:
   `images/artifact.py`, and `images/uml-base.py` reads it there.
5. Boot one COW on two hosts, each with its own prepared base.
6. For the machine of `vm/`, a state with no COW file (`vm/STATE.md`): the map
   `ubd.dirty=` (patch 0049), the program `vm-state`, and the test with two
   hosts `vm/state/check.sh`. Done.
7. `vm.yml` runs that test when a kernel with the map is a part of it, and a
   release carries `vm-state`. Then the same on two runtimes of Colab.

Steps 1 to 3 and 6 are done, and step 7 for `uml-smp`: the release
`vm-20261216-726714d` carries `vm-state`, and `vm/state/check.sh` passes on its
files (a save at one host, a restore at a second; the restored disk has 0
blocks of difference). The same test passes with `uml-inproc`.

GitHub #64 is done: `save --still MS` limits the time that the machine stands
still. `vm/state/check.sh` passes with `uml-smp` and `uml` (ptrace mode) of
Linux 7.4 and with `uml-inproc` of `vm-20261218-b1258e1` (2026-12-24).

Step 5, and step 7 on two runtimes of Colab, are T-239.

## Prove

```sh
python3 -I images/uml-base.py prepare IMAGE-artifact.json IMAGE.ext4 --manifest-sha256 PIN
images/boot/data-disk-boot.sh KERNEL SHA256 IMAGE.ext4 SHA256 NEW_DIR   # an image of the release
gh workflow run uml-checkpoint.yml
python3 -I vm/state/check.py VM-STATE
sudo vm/state/check.sh KERNEL PASST IMAGE.ext4.zst VM-STATE WORKDIR
```

## Done

2026-12-25. `podos-20261225-013ed82` has `uml` and `uml-smp` with the map, and
`vm-20261225-dac5838` has `uml-inproc` with it and `vm-state` with `--still`.

# T-089: qemu-storage-daemon with the FUSE export, and qemu-nbd (GitHub #47)

**Source:** GitHub #47
**Category:** feature
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

A host with no loop device, no nbd device and no root cannot open a guest
disk with `qemu-img` alone. The issue asks for static
`qemu-storage-daemon` (with `--enable-fuse`) and `qemu-nbd` archives for
amd64 and arm64, each in `SHA256SUMS` and `linked.txt`, with the source of
libfuse3, checks of both and a text in `hypervisors/README.md`.

## Premise

Read on 2026-12-16: the issue and pull request #55. `container.sh` built
both tools before and did not archive them. QEMU 11.1.3 has no
`--export help`.

## Approach

1. Build the pinned libfuse 3.18.3 as a static archive, base QEMU only, and
   archive both tools. Done (#55).
2. Patch 0003 lists the export types. Done.
3. `hypervisors/qemu/storage-check.py`: NBD and FUSE on a whole qcow2 and on
   a raw range, with byte compares. Done.
4. `scripts/verify-release.sh TAG --hypervisors` expects the new assets (35
   names), so it fails on each release before this change.

`qemu-io` is optional in the issue and is not shipped.

## Prove

```sh
gh workflow run hypervisors.yml   # check.sh runs storage-check.py with PODOS_REQUIRE_FUSE=1
```

## Done

2026-12-16, merge `9424951`. Run 49834054154 of `hypervisors.yml` on `main`
`b8f0bee` passes for each job, with the variants `pcache` and `pcid`. On
amd64 and arm64, `storage-check.py` compares the bytes over NBD and over
FUSE for the whole disk and for the raw range. The same check passes on
Debian 13 with the amd64 archives of run 48755215907. The next release
carries and signs the assets.

# T-090: The checked start of a development profile (GitHub #48)

**Source:** GitHub #48
**Category:** chore
**Milestone:** M3
**Priority:** P3
**Effort:** S
**Status:** partial

## Problem

`scripts/cloud-env.sh` named a setup script that did not exist. A new
session had no checked path that tells the light record tools from the
tools of a kernel, image or hypervisor build.

## Premise

Read on 2026-12-16: the issue and pull request #49.

## Approach

1. `scripts/cloud-setup.sh session|kernel|image|hypervisor [--offline]
   [--smoke]` checks one profile with the pins that the builds use. Done
   (#49).
2. `scripts/session-start.sh` runs the `session` profile after the sync of
   `main`. A fault gives exit code 1 and does not stop the watchers. Done.
3. Run the cold start in each hosted harness of `docs/hosted-sessions.md`
   one time: the first start now builds the record checker.

## Prove

```sh
bash scripts/profile-test.sh
bash scripts/cloud-setup.sh session && bash scripts/cloud-setup.sh session --offline
```

## Done

2026-12-29: A fresh clone of `main` at `0578ccff` ran `cloud-setup.sh session --smoke` and then `kernel --smoke` on two
Ubuntu 24.04 Colab hosts with no earlier cache. Intel Xeon 2.20GHz: session 36 s, kernel 91 s (LLVM 22.1.8, Zig 0.16.0,
Node 24.22.3), both exit 0. AMD EPYC 7B12: session 24 s, kernel 66 s, both exit 0. Open: the other hosted harnesses of
`docs/hosted-sessions.md` (step 3).


# T-091: A flush of the guest does not sync the ubd file of the host

**Source:** The review of `drivers/ubd_kern.c` for T-086 (2026-12-16)
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

An `fsync()` in a UML guest returns before the data is on the disk of the
host. A crash or a power loss of the host can then lose or reorder writes
that the guest file system believes are durable, also the bitmap and the
data of a COW file. A clean power-off of the guest is not affected.

## Premise

Read on 2026-12-16 in Linux 7.3.7 with the patches of `uml-smp`, not
measured. `ubd_add()` sets `BLK_FEAT_WRITE_CACHE`, so the block layer sends
`REQ_OP_FLUSH`. `ubd_submit_request()` gives a flush zero segments, and
`io_thread()` calls `do_io()` one time for each segment: the
`os_sync_file()` branch of `do_io()` never runs. That branch also syncs
`fds[0]`, which is the backing file when the disk has a COW file
(`ubd_alloc_req()`). `ubd0s=` (synchronous open) is not affected.

## Approach

1. Count the `fsync`/`fdatasync` calls of the I/O thread on the host
   (`strace -f`) while the guest runs `dd conv=fsync`.
2. Patch: the I/O thread handles a flush before the loop over the segments
   and syncs the writable file (`fds[1]` with a COW file, else `fds[0]`).
3. Measure the cost (SQLite commits, `apt-get install`) and give a boot
   option for a throwaway guest if the cost is high.

Steps 2 and 3 are done on 2026-12-16 (patch 0050, `uml-smp`). On a host that
does 520 to 610 `fdatasync()` in a second, a guest did 5200 before the patch
and 520 with it; SQLite commits fell from 3000 to 220. `ubd.flush=0` gives the
old speed. `uml-inproc` syncs already when the disk has no COW file. The full
boot checks of `uml` and `uml-smp` pass with it.

## Prove

```sh
kernels/linux/build.sh uml-smp all
strace -f -e trace=fsync,fdatasync -o trace ./linux ubd0=box.cow,BACKING ...   # one sync for each flush of the guest
```

## Done

2026-12-25. Released in `podos-20261225-013ed82` and `vm-20261225-dac5838`.

# T-092: The hostvdso check failed one time: a trapped clock_gettime gave 0 and no time

**Source:** A boot check of `uml-smp` on 2026-12-16, after the merge of #58
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

`kernels/linux/boot/check.sh uml-smp` failed one time with
`hostvdso: CPUTIME through the host vDSO: rc 0,
140187732463504.140187732473856 s; system call 0.010000000 s`. The call of
the host vDSO returned 0, but the `struct timespec` of the caller held the
old bytes of the stack. The next direct system call wrote its time
correctly. Either the write of the kernel to guest memory was lost, or the
trapped system call did not run. The first case is data loss in the guest.
The second can also fail a release run.

## Premise

Measured on 2026-12-16 (Debian 13, host kernel 6.12.121, 8 busy CPUs,
`uml-smp` of `main` with patches 0046 and 0047, `seccomp=on ncpus=2`):

* 1 failure in 11 full boot checks. `hostvdso` runs after `tlbsmp 10` and
  `vdso`.
* No failure in boots with only `hostvdso` (60 times in a boot), or with
  `tlbsmp 4` and `vdso` before it.
* No lost result in 2.9 million calls through the host vDSO and 2.9 million
  direct calls, from 3 processes that fork a new child for each 20 calls,
  with and without `compact_memory` and khugepaged at full speed.

Not measured: a kernel before patch 0046, `uml`, another host. The cause is
not known. Patches 0046 and 0047 change the ubd driver only.

## Approach

1. Fill the `struct timespec` in `hostvdso.c` with a known pattern before
   the call, and print it, the address and the PTE (`/proc/self/pagemap`)
   at a fault. Do not add a second try that hides the fault.
2. Run the full check in a loop on busy hosts, also with the kernel of
   `podos-20261209-20df62d`, and find which check before it is necessary.
3. Read the path of a `SIGSYS` with a pending `SIGALRM` or IPI in the
   seccomp stub, and the user copy against a page that `tlbsmp` moved
   (patches 0037 and 0038).

## Prove

```sh
for i in $(seq 100); do kernels/linux/build.sh uml-smp boot || break; done   # 100 passes on a busy host
```

## Done

2026-12-24. Not seen again, and the cause is not known. All runs: `tlbsmp 10`, `vdso`
and `hostvdso` three times in each boot, `seccomp=on ncpus=2`, four boots at a time on
4 host CPUs with 4 busy loops.

* The kernel of that time (commit 16220cc, Linux 7.3.7 with 0046 and 0047): 60 boots,
  no fault. In 99 of the 180 checks the stub gave no host clock, so 81 made the call.
* Linux 7.4 with the patches of 2026-12-24: 100 boots, 300 checks, each with 1000
  calls: no lost result in 300000 calls.

So nothing proves that a patch has cured it. Patch 0048 came after the first report:
the sync takes its mark out of an entry atomically, and without it a changed entry can
keep its old mapping. That fits a write that goes to an old page, but it is a guess.

The check now writes a pattern before each call. At a fault it prints the number of the
call, if nothing was written, the address, and the page entry. When that line comes,
open this entry again.

One of the 100 boots failed in the check `vdso`: "measurement inconclusive". The host had
stopped the guest inside each window of the measurement. The check now measures again up
to five times when a measurement says nothing. A wrong clock still fails at once.

# T-093: The unkernel build stops when git.kernel.org gives an empty file for some minutes

**Source:** Run 49834046410 of `kernels.yml` (2026-12-16)
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

The job `unkernel` failed after 35 minutes. git.kernel.org answered the
snapshot `erofs-utils-1.9.4.tar.gz` with an empty body at each try of patch
0012 (the last waits were 20, 40, 60 and 80 s). A release run stops at the
same fault.

## Premise

Measured on 2026-12-16: the log shows the SHA-256 of an empty file at each
try. Some minutes after the failure, the same URL gave the pinned bytes
(`7d135aa2...`) to two hosts. The fault is not in the commits of that day.

## Approach

1. Fetch each download of the unkernel build before the LLVM build, so that
   a fault stops the job in the first minutes.
2. Give each git.kernel.org file a second source with the same SHA-256.

3. The same for each other build, with one release of podos for each set of files.

## Prove

```sh
kernels/unkernel/build.sh all   # with git.kernel.org blocked: the second source gives the file
```

## Done

2026-12-25. The logs of the 183 failed runs from 2026-12-02 to 2026-12-24 (without
issue-sync) name the sources that failed. Gone for good: `busybox-static` r31 and r32 of
Alpine (runs 47493668576 and 51622145192), `base-3-3` of Arch (51524368188). Failed for a
time: snapshot.ubuntu.com for an hour (50160031051), git.kernel.org (49834046410),
fedorapeople.org (49869377304), sourceware.org (48021405558, 48216831435).
snapshot.debian.org: never.

So each file and commit of the pin files has a copy at podos, but `rar`, whose licence
forbids one (`scripts/pins.py`,
`kernels/kept/`, run 51707712152), the packages of the two Ubuntu images are in tars
of their own (runs 51793732244 and 51794863524), and the packages of Debian come from a second host with the same bytes
(`images/tools/mirror.py`). `docs/maintenance.md` has the rules. Proved: all 164 copies of
`kernels/kept` come from the releases alone with the right checksum, and `passt`,
`arm64emu-user` (amd64) and the tree of LKL are the same from the copies alone.
The builds with the new way give the files of `podos-20261225-013ed82` and
`vm-20261225-dac5838` byte for byte: Cloud Hypervisor, Firecracker, r64m, arm64emu-user and QEMU for
amd64 (run 51793751597), `uml`, LKL and the `Image` of `native-arm64` (51793748127), agent-box, web and ubuntu
(51800776176), the VM image and `passt` for amd64 (51794991392). Each Ubuntu root is also the same
from the tar alone.
`pins.yml` asks for each pin once a week. T-218 has the downloads that no pin file names.

# T-094: The parts of a VM that is an ordinary process: an Ubuntu disk and passt

**Source:** The operator, 2026-12-16 (machines on hosted notebooks with no KVM, no root and no namespace)
**Category:** feature
**Milestone:** M2
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

A UML kernel boots `agent-box`, but a person expects an Ubuntu server with
Docker, snap and SSH, and a network that needs no tap and no namespace. The
parts existed outside podos, with no pins and no CI.

## Premise

Measured outside podos on 2026-12-16: an Ubuntu 24.04 disk on a UML kernel,
with a patched passt, does 130 of 132 things that a VM does.

## Approach

1. `vm/passt/`: passt, static, five patches, a check that plays the guest.
2. `vm/image/`: the disk from a pinned Ubuntu snapshot, with an audit for
   keys and state, the same bytes in two builds.
3. `vm/boot/`: both boot together; `vm.yml` builds, boots and publishes them.
4. The kernel of T-095 becomes a part of the same release.

Steps 1 to 3 are done. The first release is `vm-20261216-726714d`
(run 49912539671): the disk, passt and `vm-state`, with the kernel `uml-smp`
of `podos-20261216-ad0aa94`. Its `root.tar` and `vm-state` have the same bytes
as a build on a Debian 13 host; the ext4 differs only by the version of
`mke2fs`. The image of `vm-20261218-b15ffec` adds more changes: `vm-seed` shows
the end time of the machine and waits for the address of tailscaled, the
login text, an OOM score of 0 for the sessions of systemd, `mount -t hostfs`
over 9p where the kernel has no hostfs, and a passt that runs where the host
refuses seccomp filters (only with `--no-namespaces`).

Step 4 is done: `vm-20261218-b15ffec` has the kernel `uml-inproc-linux`.
The newest release is `vm-20261218-b1258e1`: version 10 of that kernel, and
the disk, passt and `vm-state` of `vm-20261218-b15ffec` with the same bytes.

BuildKit gives each step of `docker build` the score of `dockerd`, -500, and the
guard of `uml-inproc` can then end smaller programs first (measured 2026-12-17:
`docker run` and `podman build` have 0). With 0, a crowd of small programs
outlives `dockerd` (GitHub #76).

On `main`, for the next release (GitHub #76):

* The image: Docker has the score -10 and no start limit, forwarding is on
  before Docker starts, `vm.dirty_bytes` is 200 MB, and `/` grows at boot.
* The seed has version 2 (`vm/SEED.md`): the public host keys, a CA, a proxy,
  IPv6, names and keys that count one time, and `rw/problems`.
* passt patch `0008`: a UML kernel that restarts in place keeps its network.
* `vm/README.md`, "What a launcher does": one table of the words, one formula for
  `mem=`, the exit codes of each kernel.
* The share `hostfs.seed=` is the seed. No other word names it, and `root=`,
  `rootflags=noinit_itable`, `noreboot` and `GLIBC_TUNABLES` are not needed.
* `rw/state`: ready, the units that failed, a sign of life, the end of the life
  before, a host that is short of memory.
* The way into the machine has 10 times the share of a busy service, and
  `vm/boot/latency.sh` measures logins and `sync` under load.

The released disk fails the new checks: the score is -500, the policy of
`FORWARD` is `DROP`, and Docker stays down after three kills.

## Prove

```sh
vm/passt/build.sh amd64 && python3 -I vm/passt/check.py .work/vm/passt/amd64/passt-linux-amd64
sudo vm/image/build.sh all
sudo vm/boot/check.sh KERNEL PASST .work/vm/out/ubuntu-vm-amd64/ubuntu-vm-amd64.ext4.zst .work
```

## Done

2026-12-25. Released in `vm-20261225-dac5838` (run 51771060567).

# T-095: uml-inproc: the guest kernel in the process of its guest

**Source:** The operator, 2026-12-16
**Category:** feature
**Milestone:** M1
**Priority:** P1
**Effort:** L
**Status:** done

## Problem

In `uml-smp` a system call is a trap and a switch between two processes: 2.3
us, and fork and exec cost several times the native time. The mode
`CONFIG_UML_INPROC` runs the guest kernel in each guest process: a system
call is a jump (23 ns), and private memory is memory of the host.

## Premise

The kernel is a series of its author on the patches of `uml-smp`, outside
podos. A kernel is for use only when its author's side gives its word.
Guest programs and the guest kernel are not protected from each other.

## Approach

1. Split the series into patches with one behaviour each
   (`linux-7.3.7/inproc/`, cut with
   `kernels/linux/inproc-split.py TREE BASE HEAD OUT`; BASE is the tree with
   patch 0049).
2. The target `uml-inproc` with the pinned clang, and the fragment `vm.config`.
3. The boot checks of `uml-smp` that fit, and `check-inproc.sh`.
4. The manifest and the release notes name the trust boundary.
5. A release of `vm.yml` with the kernel, when `HOLD` is gone.

Steps 1 to 5 are done. The release `vm-20261218-b15ffec` (run 50268893847
published the files of run 50199435141) has the kernel of version 9. The
release `vm-20261218-b1258e1` (run 50372038308 published the files of the
candidate run 50337094060, `main` at `b1258e1`) has version 10. Left: steps
4 and 5 of the list below, with `HZ=250`. The state:

* `inproc/` holds version 10, the author's 0001 to 0012, on patch 0049 (tree
  `6d18e13ce83967289f99d144076314e90cc0f21b`). SHA-256 of `linux`:
  `ee8373f54b1eee3b4d1207052952e5e51c3b55650d148c53c38ced06cd8da08e`. Only
  0102 and 0115 change against version 9. 0010: while the host is short, the
  machine gives back all its free memory, also the small pieces. 0011: each
  call that gives back page cache asks for 16 MiB at most while the host
  still has its reserve (shorter calls, but no limit in time for one call), a
  wrapped `MemAvailable` of lxcfs reads as 0 (T-102), and "soon" is computed
  before the guard decides. 0012: free page reporting keeps the reserve plus
  one batch for each order (T-098, a cure by reading).
* Version 9 (`6c05c6b584c45276ef879eb818e09de75fa358a33ac089d0ca4811856a83a161`,
  tree `76035d4f9e4e1d6cfa8ab497b880cdb2a95e9ae7`) is in `vm-20261218-b15ffec`.
  It is 8w with the cure of T-100 (0008), and 0009: the page cache goes back
  before the line when the host would be dry in less than 15 s at the speed
  that the others take memory.
* `kernels/linux/targets/uml-inproc.env` has no `HOLD`: the author's side
  released 0001-0012 for use as version 10. CI, a local build and the tests
  give the same SHA-256 of `linux`. The candidate run 50337094060 of `vm.yml`
  passed, and run 50372038308 published its 20 files as
  `vm-20261218-b1258e1` (`SHA256SUMS`
  `e038ad0a97a4169e4333bcbff8d148c5eebcb02390c18c3ab2e51d17723d8934`). Only
  the files of `uml-inproc` are new; the image, passt and `vm-state` have the
  bytes of `vm-20261218-b15ffec`.
* 0001-0012 on a test container (8 CPUs, 12 GiB, Debian 13) gives the results
  of version 9 within their spread: `tns` and `tnstime` no hit (8 and 2 CPUs),
  `work4`, `work3`, the storm, `thr`, redis, earlyoom, the docker build (11
  of 11: only the build step ended), the crowd and the hang test. Three aged
  rounds with a holder of 4 GiB: lowest 170, 27 and 33 MiB available on the
  host, no kill by the host, the longest round of the guard 300 to 340 ms
  (version 9: 31 to 103 MiB, 540 to 600 ms).
* Version 10 for six hours on a standard Colab runtime: one life of the
  machine, 5,474 of 5,474 synced numbers, 0 errors, 82 builds, 40 of 40
  notebooks kept (the notebooks of 6 GB kept at least 1,827 MiB). The
  longest round of the guard was 2,080 ms, and 10 rounds took more than 1 s
  (version 9: 2,220 ms, 27). The longest call that gives back page cache
  took 1,573 ms, and 168 calls took longer than their round (version 9: one
  call of 2,130 ms). A short pass on Colab: 132 of 132 things that people do
  on a VM pass. A notebook that asks for 10 to 15 GB: in 15 of 15 runs only
  the notebook ended.
* `check-inproc.sh` checks: the first thread's storage (`stopgo`), the rseq
  length, the stack of another task (`stacks`), the vDSO place on a host
  without `personality()`, memory that stays within its limit after an hour
  of use (`aged`), and a host that stays short of memory (`short`, with
  `um.host_low`). Each failed on an earlier candidate. It also checks that
  `ubd.dirty=` gives a map (patch 0049), which `vm-state` needs.
* Candidate 8 (the guard of the memory counts what the host holds; its rules
  are in `BEHAVIOURS.md` of the author's tree) is in review. Version 8d
  passes `aged` and `short` on a host with Linux 6.12, 12 GB and `/dev/shm`
  without huge pages. With another process that keeps 650 MiB available on
  the host: 8 rounds of 3 programs of 120 MiB end nobody, and a machine
  started then lives in 10 of 10 starts (candidate 7: a panic in 3 of 3). A program of 2,000 MiB is the only
  one ended. Open in 8d, found by reading: the time of the last blame stays
  from an earlier shortage, so a later growth ends a program without waiting;
  rule 2a gives no free pieces back when the cold cache is below 256 MiB.
* Version 8e (the main process drops its mapping of guest memory; programs
  get an OOM score of 500, init and the main process 0 to 100) is read:
  the reading found no race and no loss of data. A host with Linux 7.3.7, 8 GB, 4 CPUs and
  `/dev/shm` with `huge=always` passes the whole round: `aged` holds at most
  1,010 of 1,088 MiB, `short` ends nobody, 8 rounds with 650 MiB available
  end nobody, a machine started then lives in 4 of 4 starts, and of a program
  of 2,000 MiB and its neighbours only that program ends. The trim has no
  cost that three pairs of runs can show.
* Version 8f closes the open points of 8d. Its tree
  (`60992bb171cd426b2a34abfdef28199869e1a12a`) and the SHA-256 of `linux`
  (`37815d65...`) are the same from its author and from podos. The round
  passes on hosts with Linux 6.12.122 and 6.18.68, with the same `/dev/shm`.
  The image of `main` (run 49998756494) boots, starts again, powers off and
  restores its state with it.
* Version 8g: the OOM score of the guest sets that of the host, the trim runs
  each second when the host is short, and the guard ends the program that
  grew, not the largest one. The first 8g ended a small service first when a
  program grew after a fork (3 of 4 runs): the count of a process does not
  show that growth. It is withdrawn. In the second one (tree
  `30c906789ebd5886bca40751eb79697733e2933b`, `linux` `756bdcef...`) growth
  decides only when it explains a quarter of the shortage, else the size. It
  passes the round on Linux 7.3.7, the checks of the image, the fork case
  (7 of 7) and the case of a server with an OOM score of -500 that grows (10
  of 10; 8f ended 9 others first). Its author saw that last case fail in 1 of
  4 runs, when a program of the guest reads `/proc/meminfo` all the time.
  It also passes the round on Linux 6.12.122 and 6.18.68.
* Versions 8h and 8i are stopped. In 8i only the guard counts, and a reader
  of `/proc/meminfo` gets its last sum. After a large program has ended this
  sum is old for 0.6 s, and earlyoom then ended an idle program and small
  services (5 of 6 rounds; 8g: 0 of 6).
* Version 8g (`756bdcef...`, run 50027298477) is withdrawn. While a program
  grew by less than some 100 MB in a second, the guard could miss it, and the
  host ran dry. There were two causes:
  1. Each reader of `/proc/meminfo` set the clock of the guard back. With one
     read in a second or more, the guard did not count. Now only the guard
     writes its clock, its start values and the marks of the programs. A
     reader still gets a new sum.
  2. A count used the old number again for a program whose run time was the
     same. The clock of the scheduler has steps of 10 ms, so a program that
     takes memory for a short time and sleeps has a run time of 0. Now the
     count also looks at the context switches of each thread, and always
     looks at a program of 16 MiB or more.

  The test: the host has 1,000 MiB left and no swap, and a program of the
  guest takes 2,500 MiB with 40 MB in a second.

  | reads in a second | 8g: lowest on the host, end | 8l: lowest on the host, end |
  | --- | --- | --- |
  | 0 | 673 MiB, the guard ends the program | 669 to 673 MiB, the guard ends the program |
  | 2 | 108 MiB, the guard ends the program | 666 to 674 MiB, the guard ends the program |
  | 50 | below 47 MiB, the host ends a process | 667 to 672 MiB, the guard ends the program |
  | 0, 2 and 50, aimed between the steps of the clock | not run; with cure 1 only, 223 MiB in 1 of 2 | 650 to 668 MiB, the guard ends the program (12 of 12) |

  A host with swap does not show the fault: the swap takes what the program
  writes. A test of a short host must run with `MemorySwapMax=0`.
* Version 8l (`e8ead32c...`, run 50068165703, CI gives the same SHA-256) is
  withdrawn. After a fork the quick number of a count has the shared memory
  two times, until the next exact look. A mark for growth from this number is
  too high: a program of 1,200 MiB forked, the child wrote to all of it, and
  the guard ended nobody in 3 of 5 rounds (the mark went from 1,395 to 2,595
  MiB). When a child ends, the number is too low: the guard ended a large
  program that had not grown in 1 of 4 rounds. 8g has the same code. The
  author also saw a storm of 20,000 processes run the host dry with 8l: there
  the quick number was 42,021 MiB and the exact one 15,099.
* Version 8p (`46a2ddea...`, run 50099167645): a mark comes only from an exact look, or from a sum that is near
  the last one when little was forked since. Near the line and below it an
  exact look comes after 4 times its cost, and who grows waits for it. Only the
  thread of the guard writes what the guard reads. A reader of `/proc/meminfo`
  makes a sum of its own, not older than 0.1 s or 4 times its cost.
  A small forked program is read for its exact number in a sample of 256, always
  the same ones.

  Rounds without swap, 1,000 MiB left on the host, with 0, 2 and 50 reads of
  `/proc/meminfo` in a second and with earlyoom: a program that takes memory
  between the steps of the clock, 4 of 4 right (654 to 666 MiB at the lowest);
  a child that writes after a fork, 8 of 8 (666 to 714 MiB); short-lived
  children while somebody outside takes the memory, 6 of 6 end nobody; 21
  workers beside a fast program, 4 of 4; 600 children of mixed size of which 20
  change in a second, 3 of 3 end nobody, and the exact number is at most 117 MiB
  from the truth.
* Version 8p is withdrawn. A storm of 20,000 processes on 8 CPUs stopped the
  guest for ever. A CPU switched to a program, with the lock of its run queue
  held, and waited in `um_claim()` for a thread of its host process. The only
  thread ran another CPU, which wanted that lock. A second thread needs a block
  of a stock, and the stock was empty: only a fork, an exec or a new thread
  filled it, and the guard had stopped all programs. 8g has the same code. A
  test that takes the blocks away from outside hangs 8g and 8p in 2 s.
* Version 8r: the thread of the guard also fills the stock, forks and the
  zygote leave a reserve for `um_claim()`, a CPU with no program leaves the
  process when blocks are short, and `um_claim()` takes a block with
  `alloc_pages_nolock()` when there is none. The same test: 3 of 3 right, the
  longest standstill is 0.05 s. Open: the host refuses the thread (T-099).
* Version 8r (`c4315ae9...`) is not released. In a storm of 6,000 programs of
  4 MiB the guard let all waiting programs go on at once, with the host just
  below its reserve. To wake 2,400 programs takes 0.3 s, the guard does not
  look in that time, and the host went from 873 to 192 MiB.
* Version 8t: the guard wakes 32 programs in a tick, the longest waiting first,
  looks at the host, and stops the others again when the host has lost a
  sixteenth of its reserve. While all stand still, one exact look is enough for
  all endings. Who waits looks every 30 s, not every 5 s, at the guard: the
  wakes cost page tables. (8s had an error in this and is void.)
* An exact look reads `smaps_rollup`, and the host walks all that a process has
  mapped, also the memory of the guest. After 2 h of work the 256 reads took up
  to 3.4 s. The guard saw nothing in that time, and the host ended a notebook.
  In version 8w the number of programs that a look reads follows their cost (50
  ms for each part). A look is broken off only when the host is near its reserve
  and falls by a quarter of it. Nobody is ended without a look that came to its
  end, and while all stand still the third look always does. Versions 8u and 8v
  broke looks off also when the host had gigabytes left, and ended programs that
  had not grown: they are void. Open, for the next series: when a program grows
  by gigabytes and the host gets short in the same second, the mark is from
  before that growth.

  Rounds on 8w with no swap. A server of 7 GiB with six workers forks, and
  somebody outside takes all but 1,000 MiB: 10 of 10 end nobody. Then a program
  takes memory: 8 of 8 end only that one. The same while somebody outside takes
  and gives 300 MiB again and again: 4 of 4. The test that empties the stock of
  thread blocks: 3 of 3. 100, 400 and 850 programs of three threads that wake
  all the time: no hang. 6,000
  programs of 4 MiB at once: 12 of 12, the host keeps 513 MiB or more, and ends
  nothing.

  Rounds on 9, the same machine. `tns` 15 min on 8 and on 2 CPUs: no hit,
  where 8w burns in less than a minute. `tnstime`: 0 of 1000. The first
  rounds above: 10 of 10, 6 of 6, 2 of 2, 4 of 4, 3 of 3, no hang with 100,
  400 and 850 programs, the storm 12 of 12 with 622 MiB or more.
* A COW file (`ubd0=COW,BACKING`) does not open: the host reads its bitmap
  into `vmalloc()` memory that is not mapped yet (`errno = 14`). A
  `memset()` of the bitmap before the read fixes it (`cow.sh`, 3 of 3). The
  series lacks patches 0046 and 0047.

Left, in this order:

1. Done: CI gives the same SHA-256 of `linux` for 9 (run 50199435141).
2. Done: run 50199435141 of `vm.yml` (commit `b15ffec`) made the candidate
   of the release. Its checks pass. `SHA256SUMS`: `5677af77...`.
3. Done: the release, on the word of the author's side: version 9 in
   `vm-20261218-b15ffec`, version 10 in `vm-20261218-b1258e1`.
4. For the release after, whom the guard ends while the host is short:
   * A crowd that grows together (8 programs of 160 MiB, as `make -j8`): no
     program has a quarter of the growth, so the guard goes by size and ends an
     idle program of 500 MiB first (8 of 8 rounds with 8g).
   * A step of `docker build` has the score -500 of `dockerd`. The score must
     count in proportion to what a program has.
   * After a kill for the host, the first look below the line ends the next
     program, also for 9 MiB. The guard must try to take memory back before
     each further kill.
   * Measured again on 2026-12-17 with the counters of the kernel, 8g, the
     files of run 50027298477. `docker build` with the score 0 and -500: 5 of 5
     and 5 of 5 ended only the build step. `cow.sh` and `prot.sh`: 6 of 6. With
     a reader of `/proc/meminfo` 50 times in a second: 3 of 6 ended the right
     program, 3 ended nobody. This was the fault of 8g above. The host of these
     rounds had swap.
   * `steady`, which says who goes on when only growing programs are stopped,
     is still written by the count of a reader. With 10 reads in a second, a
     program that grows slowly is not stopped. Nobody is ended for it.
   * A process whose first thread has ended and that shares its memory with
     another process (`CLONE_VM`) can pass as not running, below 16 MiB.
5. For the release after: the rule of 8i, where a reader can ask the guard for
   a new count (it must be at most 0.1 s old). Compare `HZ=250` with `HZ=100`. A seal of a new
   memfd (`F_ADD_SEALS`) can give EBUSY under pressure with 2 CPUs; one round
   of `HZ=100` gave 1 EBUSY in 10,415 seals, idle 940 ms of CPU in 60 s, and
   builds of 13.8 to 15.2 s. Also: a program under a limit of 64 MiB is
   killed too early when huge pages are `always` (18 of 21 rounds), and
   patches 0046 and 0047 and the COW fix go into the series.

## Prove

```sh
kernels/linux/build.sh uml-inproc all   # runs check-inproc.sh
vm/boot/check.sh .work/linux/out/uml-inproc/linux PASST IMAGE .work
```

2026-12-25, Linux 7.4. Run 51732633590 of `kernels.yml` (commit `b53bf533`) is green for
`uml-inproc`: the whole boot check on an Intel Xeon (459 s, 50 of 50 power-offs), and 25 of
25 rows of the hosts that refuse things. The kernel has the SHA-256 `6c8626ab…`, the same
as from a leased machine. There the boot check passed on an AMD EPYC of Zen 4, and on one
of Zen 2. This kernel has `HZ=250` and `inproc/0126` to `0149`.

## Done

2026-12-25. The kernel is in `vm-20261225-dac5838`, with `HZ=250`, patches 0046 and 0047, and a COW file
(`cow.sh`: three boots, `bad=0`, `e2fsck` clean). What the list above left for later, read in the code of
`inproc/0115` and run where it says so:

| Point | Where it is now |
| --- | --- |
| a crowd that grows together, a score of -500, one more kill at once | the guard goes by the growth of a crowd, counts the score in proportion, and gives memory back first: the tests `crowd`, `protected` and `cachefirst` of `check-guard.sh` |
| `steady` is written by a reader | only `um_count_one()` of the guard writes it |
| memory shared with `CLONE_VM` | `um_ran()` counts such a program as running, whatever its size |
| a reader asks for a new count | the threads of `UM_EYE_READ`, not older than 0.1 s or 4 times the cost |
| a limit of 64 MiB with huge pages `always`, EBUSY of a seal | T-250 |

# T-096: The TLB sync of UML can undo a change of a page table entry

**Source:** The review of T-095 (2026-12-16)
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

`um_tlb_sync()` read an entry, changed the host mapping and wrote the entry
back without `_PAGE_NEEDSYNC`, with a plain store and without the lock of
the page table. Another CPU can change the entry between the two. The write
then puts the old entry back: the page table points to a page that is free,
or a new page table is lost.

## Premise

Read in `arch/um/kernel/tlb.c` with the patches of `uml-smp`. Not shown: the
window is some ns, and `tlbsmp` did not meet it. The lost result of T-092
can have this cause.

A second fault of the review is not here: in `uml-inproc`, `flush_tlb_mm()`
leaves out a range that two threads unmap at once, and private memory is
lost. The check `unmap2` shows it there in each run. In `uml-smp` the first
flush of the unmap covers the pages (`tlb_end_vma()`), and the check passes
on the release `podos-20261209-20df62d` without a patch.

## Approach

1. Patch 0048: read the entry one time, take the mark out with `cmpxchg()`,
   and with an atomic `and` in an upper entry.
2. The check `unmap2` in the boot check of each SMP target.

## Prove

```sh
kernels/linux/build.sh uml-smp all   # tlbsmp and unmap2 pass
```

## Done

2026-12-16, release `podos-20261216-ad0aa94` (run 49869377304): `unmap2` and `tlbsmp` pass: no range stays readable, no memory is lost.

# T-097: uml and uml-smp have no IPv6 NAT: Docker makes no network with IPv6

**Source:** The operator's side, 2026-12-17 (a VM of `vm/` on `uml-smp`)
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

With the kernel `uml-smp` Docker cannot make a network with IPv6:
`ip6tables: No chain/target/match by that name`. `uml-inproc` can.

## Premise

`vm.config`, which only `uml-inproc` has, sets the options `IP6_NF_*`.
`netfilter.config`, which each guest kernel has, sets none of them.

## Approach

1. Find the options of `vm.config` that `ip6tables -t nat` with MASQUERADE
   needs, and move them to `netfilter.config`.
2. `uml-inproc` must keep its configuration: compare its `config` before and
   after.
3. The boot check of `uml` and `uml-smp` makes a MASQUERADE rule for IPv6.

## Prove

```sh
kernels/linux/build.sh uml-smp all
```

## Correction

2026-12-24. The missing option is `IP6_NF_IPTABLES`, not a NAT option: without
it `xt_addrtype` registers no match for IPv6. On the released `uml-smp`
(7.3.7) `ip6tables -t nat -A POSTROUTING ... -j MASQUERADE` works, and
`ip6tables -t nat -A PREROUTING -m addrtype --dst-type LOCAL -j DOCKER` fails:
`Extension addrtype is not supported, missing kernel module?`. The same kernel
has no `REJECT`, `limit`, `LOG`, `TCPMSS`, `CONNMARK`, `statistic`, `recent`
and `owner`, no `ip rule`, and no vxlan, macvlan or ipvlan link.

## Done

Partial, 2026-12-24, on the branch `wip/targets74`. `netfilter.config` sets
these options for each guest kernel, UML too. The check `xt6`
(`linux/boot/feat.c`) asks nf_tables for 20 matches and targets, for IPv4 and
for IPv6. It passes on `native-x86_64`, `tcg-arm64`, `tcg-riscv64`,
`tcg-loongarch64`, `tcg-ppc64le` and `tcg-s390x` with Linux 7.4 (run
51505421653), and on `uml-smp` with Linux 7.3.7 (run 51525511661).

2026-12-24, second part. The check `nat` (`linux/boot/nat.c`) makes a
masquerade and a redirect rule for IPv4 and for IPv6, and connects through the
redirect. It passes on the same 11 targets.
`vm/boot/guest.sh` makes a Docker network with IPv6 and
connects to a port that is published on an IPv6 address: it passed with the
`uml-smp` of run 51596361011 and the image `ubuntu-vm` of the last release
(Docker 29.10.2). `uml-inproc` runs `nat` when its series is on the next build.

# T-098: A guest can end a program while its free memory goes back to the host

**Source:** A boot check of `uml-inproc`, 2026-12-17 (GitHub #66)
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** done

## Problem

The check `stopgo` fills nearly all free memory of a guest with `mem=1G`. One
time the OOM killer of the guest ended the test, with 16 MiB free, although
the same test fits in all other runs. The report accounts for all pages but
some 137 MiB.

On the released kernel `6c05c6b5` (`vm-20261218-b15ffec`), on a host of 8
CPUs that runs in an Incus container, `stopgo` failed in 4 of 20 starts while
the host stopped and continued the guest about 5 times a second. Each time
the OOM killer of the guest ended `init` with 15 to 17 MiB free (min 22 MiB),
and the free lists held 0 blocks of 2 MiB and 3 of 4 MiB. An earlier version
failed in 0 of 40 starts
on another host. On the same host later: `6c05c6b5` 0 of 20 more (so 4 of 40),
`d4b36e3e` 1 of 14, and 0001-0012 (`ee8373f5`, with the author's 0012 for
this fault) 0 of 20. The fault is old, and it comes in bursts: 0 of 20 does
not prove 0012, which is a cure by reading. 0012 is released in version 10
(`vm-20261218-b1258e1`, T-095): free page reporting keeps the reserve plus
one batch for each order. The Prove below is not met yet.

## Premise

Read, not shown: free page reporting takes up to 32 blocks of 2 or 4 MiB from
the free lists (`PAGE_REPORTING_CAPACITY`), and gives them back when the host
has punched the holes. Until then no one can allocate these up to 128 MiB, and
the allocator does not wait for them. The check stops all processes of the
guest for 30 ms at a time, which makes that time longer.

Two more causes, shown on 2026-12-24 and 2026-12-25:

1. The lists of the guest CPUs. Linux lets them hold an eighth of all memory, and
   empties them only when reclaim gives something. A guest of 1 GiB that was full
   of tmpfs files ended a program with 14 MiB in the free lists and 54 MiB in the
   lists of the CPUs.
2. The guard. It took free memory that the host still held for memory in use,
   called the guest full, and ended a program with 68 to 97 MiB free.

## Approach

Patch `linux-7.4/inproc/0115`:

1. The guard counts memory in the lists of the CPUs and on its way to the host as
   free. Free memory that the host still holds does not make the guest full:
   programs that take memory wait while it goes back, so that all fits into
   `mem=`, and none is ended for it.
2. An OOM notifier empties the lists of the CPUs, and waits for the host, before
   Linux ends a program. It empties the lists 500 times in a second at most.
3. The test `refill` of `check-guard.sh` fills the last 110 MiB again and again
   while they go back to the host. `page_reporting.hold_ms=100` makes that time
   longer.

Rounds with an ended program: released kernel `ee8373f5` 28 of 160 on a runner of
GitHub (run 51643425160) and 27 of 160 on a leased machine. Patch `0115` with all
three: 0 of 240 on the same leased machine.

## Prove

```sh
kernels/linux/boot/check-guard.sh IMAGE .work ZIG refill fullcache fulldirty   # ended nobody
```

## Done

2026-12-25. Patch `inproc/0115`. `refill` on GitHub runners: 0 of 160 rounds ended a program
or found no memory, the released kernel 26 of 160 (run 51734042724). The job `guard` of
`kernels.yml` runs the table with it on each build of `uml-inproc`: 0 of 56 tests failed (run
51745206861). Released in `vm-20261225-dac5838`.

# T-099: uml-inproc stands still while the host refuses one more thread

**Source:** The hang of 8p, 2026-12-17 (GitHub #67)
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** done

## Problem

When the host refuses a new thread (`pids.max`, `TasksMax=`, `ulimit -u`, or
no memory), all guest CPUs can spin. The guest goes on when the host has room
again. Shown with 12 programs of 8 threads and a unit that is at its limit.

## Premise

`um_claim()` waits for a thread of the host process with the lock of a run
queue held. `um_spawn_thread()` gets an error from `clone()` and is asked
again. The CPU that uses the only thread can want that lock. `um_hp_new()`
waits for the zygote in the same way.

2026-12-25, shown each time with `ulimit -u 60` (and 45), `ncpus=4` and 24 programs of
8 threads. Two CPUs spin in `um_claim()` below `um_switch_mm()` with the lock of a run
queue held. The CPUs that have the only threads of those two processes want that
lock in `wake_up_new_task()`. The watcher (`inproc/0126`) shows these calls and ends the
guest with exit code 13 after 60 s. Before it, the guest stood until the host had
room.

## Approach

1. Done: the guest ends (`inproc/0126`), with exit code 15 and a line that names the limit,
   for a thread and for a process (`inproc/0139` and `0147`; boot check "few processes").
2. Done: `inproc/0151`. `um_switch_mm()` looks for a thread for a short time only. Without
   one the CPU goes to the first process, where each guest CPU has a thread of its own.
   `um_finish_switch()` waits, with no lock held and with interrupts on, and other tasks
   run on that CPU meanwhile. A CPU in the process that runs another task leaves
   it. One that runs the program gives way at its next tick.
3. Done: `inproc/0151`. A visit (`um_run_in_mm()`) that finds no thread asks the guest CPU
   in the process to do the work, in an interrupt.
4. Not needed. Each process has one thread, so a program whose second thread never comes
   goes on with that one. No program ends for it.
5. Done: `inproc/0152`. An `exec` fails when the host makes no more processes. It waited in
   `um_hp_new()` with interrupts off before.

## Prove

```sh
kernels/linux/build.sh uml-inproc boot   # turns: 12 programs of 8 threads while the host refuses each new thread and process
```

## Done

2026-12-25, patches `inproc/0150` to `0152`, on a leased machine (AMD EPYC 9V74, 5 CPUs),
4 guest CPUs. The limit of processes is 1 for all processes of the guest, so the host refuses each new one.

| `turns` | Without the patches | With them |
| --- | --- | --- |
| 12 programs of 8 threads, 10 s | exit code 15 after 25 s | passes, the longest standstill of a thread 568 ms |
| 24 programs of 8 threads, 15 s | not run | passes, 1120 ms |
| 1 program of 8 threads, the limit goes and comes back each 20 ms | exit code 13 in 3 of 12 | passes, 5 of 5 |

In 10 s guest CPUs waited 1,324 times for a turn and gave way 6,129 times, and the CPU
inside did 5,951 changes of mappings for others (`/proc/inproc`).

An hour of load on the same machine, patches `0150` to `0153`: containers of PostgreSQL, Redis, Spark and
Python that start and end, `pgbench`, and a host that holds the disk, stops processes and ends
passt. 91,081 forks, 598 waits for a turn, 0 faults in the kernel log, 0 failed logins but for 2 beside an
ended passt, exit code 0, and a clean disk. A clean build from the patch files passes the whole boot check (659 s).

A second person read the patches, and found that a task that spins in the kernel for the owner of a mutex
kept the thread that this owner waited for (`FUTEX_LOCK_PI`, and the same in a mutex and an rwsem). Two threads
at one mutex with priority inheritance, 2 guest CPUs, 8 s: 167 and 172 gaps of more than 50 ms before, 13 and 16
with the end of the spin, and three times the steps (`turns 1 2 8`).

Left: T-252.

# T-100: uml-inproc: a program in a time namespace can spin for ever in the vDSO

**Source:** podvm, 2026-12-17: `iptables` of docker in docker spun in
`clock_gettime` on `d4b36e3e`.
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

A program in its own time namespace can read the clock from a page that is
not its own. The page can be any page of the guest. The program then spins
in the vDSO, all in user mode, and does not stop. Its clock can also be
wrong by the offset of its namespace. The test below hits on `d4b36e3e`
within 80 s (2 of 2 runs). In each of those guests up to 6 idle host
processes held such a page.

## Premise

1. In a time namespace the vDSO reads the data page of the namespace. The
   host process maps that page into its top, above `STACK_TOP`.
2. `um_hp_recycle()` keeps the top of a host process for the next program,
   because the top is the same in each process (`um_map_vdso()`). It is not
   the same after a time namespace. The namespace can go, and its page can be
   used again for other data.
3. The next program in a time namespace that gets this process does not
   unmap the top: `um_unmap_vdso()` returns when `hp->vdso` is false. No
   fault comes, so the stale page stays.
4. `timens_commit()` called `um_unmap_vdso()`, which works on `current`. For
   the child of a fork, `current` is the parent. The child reads the clock of
   the root namespace until its next `exec`.

## Approach

1. `um_hp_recycle()`: unmap the top when `hp->vdso` is false.
2. `um_timens_vdso(tsk)` replaces the call in `timens_commit()`. It works
   on the host process of `tsk`. For the child of a fork, it marks the top
   as stale, and `um_tlb_sync()` unmaps it in the child's own process. No
   page table entry of the guest maps the pages of `um_map_vdso()`, so the
   zap of `vdso_join_timens()` alone does not reach the host.
3. Put the cure into the series with its author, and build a new candidate.

Steps 1 and 2 are in patch 0008 of the author (candidate 9 of T-095), in
another form: `um_hp_fork()` marks the child of a fork into another time
namespace, and the child empties its own top in `um_child()`.
`um_map_vdso()` empties the top first. Step 3 is done: `vm-20261218-b15ffec` has
the cure. GitHub #68 tells that a program could read a freed page of the
guest, which can hold the data of another program or container.

A draft of steps 1 and 2 on `d4b36e3e` (kernel `51931ac1`) passes: `tns`
ran 900 s on 8 CPUs and 600 s on 2 CPUs with no hit, and `tnstime` gives
0 of 1000. Afterwards no idle host process holds a foreign page.

## Prove

The tests are `tns.c` and `tnstime.c` (review folder of the operator).

```sh
./tns 900 1 & ./tns 900 2 & ... ./tns 900 6   # in the guest; no count stands still for 20 s
./tnstime 1000                                # prints "0 of 1000 rounds disagree"
```

## Done

2026-12-18, `ee8373f5` and before it `6c05c6b5`: patch 0008 of the series has
the cure, and `vm-20261218-b15ffec` is the first release with it. The commands
of Prove passed on the draft (`51931ac1`): `tns` 900 s on 8 CPUs and 600 s on
2 CPUs with no hit, `tnstime` 0 of 1000.

# T-101: vm.yml can take the image of an earlier run

**Source:** The image jobs of run 50160031051, 2026-12-17: the Ubuntu
snapshot server hung for 55 min, then answered 503.
**Category:** feature
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

The image job of `vm.yml` downloads each package from the Ubuntu snapshot
server. When that server is slow or down, no candidate of a `vm-*` release
can be made, although the image would be the same bytes as before.

## Premise

The snapshot and the recipe in `vm/image/` are pinned. Two runs with the
same `vm/image/` make the same image (`bdccf9f8...` in all candidates of
2026-12-17 and 2026-12-18). The artifacts of a run stay 90 days.

## Approach

1. A new input of `vm.yml`, `image_run`. Empty is the default, and then
   nothing changes.
2. With it, the image job does not build. It takes the artifact `vm-image`
   of that run. It stops unless `vm/image/` of that run's commit and of
   `HEAD` are the same, and unless the file has the SHA-256 in that run's
   sums.
3. The summary of the run, a line beside `SHA256SUMS`, and the release notes
   name the run that the image comes from. `HOLD` and the boot job stay as
   now.
   Done: `vm/earlier-image.sh`. On `main` it takes only a run of `main`.
   Shown by run 51644729360 with the image of run 51639500548 (2026-12-24): the job
   `image` takes it in 14 s, and it boots with `uml-smp`.
4. For image builds outside `vm.yml` too: a mirror of the packages of the snapshot that
   podos keeps. Done on 2026-12-25: `vm/image/kept.env` and
   `images/systems/ubuntu/kept.env` (`images/tools/mirror.py`, T-093).

## Prove

```sh
gh workflow run vm.yml -f candidate=true -f kernel_sha256=SUM -f image_run=RUN
# the image in its SHA256SUMS is the one of RUN; a changed vm/image/ stops it
```

## Done

2027-01-01: the release `vm-20270101-08e22e9` has the image of run 51893123737, byte for byte. Its run 53072422458
took it with `image_run`, booted it with both kernels, and named the run in its summary.

# T-102: uml-inproc: the guard takes a wrapped MemAvailable of lxcfs as a large host

**Source:** The aged rounds with a holder of 4 GiB, 2026-12-18, on a fleet
container where `/proc/meminfo` is a mount of lxcfs.
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

The guard of `uml-inproc` reads the host's `MemAvailable` from
`/proc/meminfo` with `simple_strtoul()` (`um_host_read()`). In a container,
lxcfs computes this value from the cgroup. When the container is at its
limit, lxcfs can print a value below zero as an unsigned number near 2^64 kB.
The guard then sees about 16 EiB of host memory. At the edge of the host it
gives nothing back and blames no program, and the host's OOM killer ends a
program.

One read is recorded: in round f1 of candidate 9 (`6c05c6b5`), `um_host_avail`
held `0x3fffffffffffd5` MiB (2^54 - 43) from the host's freeze at 31 MiB until
after the host's kill, about 4 s. A wrap in the guard's own page arithmetic
would give about 2^56, not 2^54. The defect is in both kernels: the code is the
same in `d4b36e3e`.

## Premise

Colab runtimes and the fleet's containers mount lxcfs on `/proc/meminfo`. The
cgroup files `memory.max`, `memory.current` and `memory.stat` give the same
limit without lxcfs.

## Approach

1. In `um_host_read()`, take a `MemAvailable` above `MemTotal` as 0, and
   parse a leading minus sign as 0.
2. Give the fix to the author of the series for version 10. If version 10
   does not have it, add it as a podos patch with this reproducer.
3. Count how often lxcfs prints such a value: a 0.05 s log of the raw line
   beside `memory.current` and `memory.max` during rounds at the limit.

Steps 1 and 2 are done: the fix is the author's 0011, released in version 10
(0001-0012, `ee8373f5`, `vm-20261218-b1258e1`, T-095). The guard of
0001-0012 saw no wrapped value in 3 aged rounds at the limit. lxcfs printed
none in three later 0.05 s logs (12,047 lines) and in no later test log of
version 10, so the fix has no proof on a wrapped value yet. Left: step 3.

A proof on a wrapped value, 2026-12-24: the test `wrap` of
`kernels/linux/boot/check-guard.sh` mounts a file of its own over
`/proc/meminfo`, whose `MemAvailable` wraps below zero. On a runner
of GitHub the host was dry for 60 ms with the new guard. On a slower host it was
dry for 1798 ms with version 9 (`6c05c6b5`) and for 355 to 1011 ms with the new
one.
The value comes from the test, not from lxcfs. How often lxcfs prints one is not
counted.

## Prove

```sh
kernels/linux/boot/check-guard.sh IMAGE .work ZIG wrap   # dry-ms= is below 1500
```

## Done

2026-12-25. `podos-20261225-013ed82` (run
51774233266, commit `013ed82e`). The job `kernels / guard` ran the test `wrap` of
`kernels/linux/boot/guard-tests.txt`: `guard ok wrap: ended nobody; ... dry=33 dry-ms=73`
(the limit is 1500). The count of step 3 (how often lxcfs prints a wrapped value) was not
made. The fix does not depend on it.

# T-103: uml-inproc: after a panic of the guest, the host process does not end

**Source:** The `stopgo` loop on the released kernel `6c05c6b5`, 2026-12-18 (GitHub #66)
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

In 2 of 20 starts of `stopgo` (`mem=1G ncpus=2 panic=-1`), PID 1 of the
guest found no program to end (`Out of memory and no killable processes`),
and the guest panicked (`System is deadlocked on memory`). The console ends
with `um: the guest has panicked, its processes end`. The host process did not
end: `timeout 120` ended it (exit 137). The loop that stops and continues the
guest found its processes only one time in those 2 starts, against about 75
times in the others. A host that waits for the machine to end waits for ever.

## Premise

Not shown: with `panic=-1` the kernel reboots at once. A reboot of
`uml-inproc` can start the kernel again with another command line, or wait
for a host process of the guest that does not end.

## Approach

1. Make a guest panic on purpose (`echo c >/proc/sysrq-trigger`) with
   `panic=-1` and with `panic=0`, and look at the host processes and their
   command lines after the panic.
2. Make the host process end after a panic, with the exit code that the
   reboot or the halt gives; give the fix to the author of the series.

The state of 2026-12-24: the hang was not reproduced, so its cause is still
not shown. The kernel changed all the same (T-120): `um_end_guest()` asks the
first process to end with its own code (11 after a panic), then sends it a
signal whose handler ends it, and `SIGKILL` last. After a panic on purpose,
with and without `panic=-1`, the kernel ends with 11 and leaves no process
(`ends.sh` on a host with Linux 6.6). Left: the `stopgo` loop that showed the
hang.

## Prove

```sh
# in the guest: echo c >/proc/sysrq-trigger; on the host the kernel ends within 5 s
timeout 30 ./linux mem=1G panic=-1 ...; echo $?    # not 124 or 137
```

## Done

2026-12-25. 40 of 40 boots of the `stopgo` loop ended with 0 and left no process, with
79 to 99 stops in each (`wip/inproc-4`, 5 host CPUs). 600 of 600 starts of a guest
that powers off at once ended with 0, with 1 to 4 guest CPUs. An exit code 139 after
one second, seen one time with a test kernel of 7.3.7, did not come again. After a
panic the kernel ends with 11 (check `panicked`).

# T-104: The link of a UML kernel uses the GNU ld of the host

**Source:** A build of `uml-inproc` on an Ubuntu 22.04 host, 2026-12-18
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** partial

## Problem

`kernels/linux/build.sh uml-inproc all` failed on Ubuntu 22.04 (GNU ld 2.38)
in the last link of `vmlinux`: `/usr/bin/ld: DWARF error: invalid or
unhandled FORM value: 0x22`, then `llvm-objcopy: error: Link field value 53
in section .rela.plt is not a symbol table`. The same recipe passes on
Ubuntu 24.04 (CI) and Debian 13 (GNU ld 2.44). So the link of a UML kernel
uses a tool that podos does not pin, and the result can depend on the host.

## Premise

A UML kernel is a host program, and `arch/um` links it with
`$(CC)`. The pinned clang has no `-fuse-ld=lld` for that link, so it takes
`ld` from `PATH`.

## Approach

1. Find which link of `arch/um` calls the host `ld`
   (`make V=1` in the last step).
2. Make it use the pinned `ld.lld`, or check the version of the host `ld`
   in `build.sh` and stop with a one-line error.
3. Build `uml-inproc` on Ubuntu 22.04 and on Debian 13: the same SHA-256.

Step 2 is done with the check: `check_ld` in `build.sh` wants GNU ld 2.42. On
Ubuntu 22.04 (2.38) it stops with one line and exit code 64, on Ubuntu 24.04
(2.42) and Debian 13 (2.44) it goes on. Left: a pinned `ld` for this link, so
that the host does not count at all. `ld.lld` gives another kernel: it needs all
boot checks.

## Prove

```sh
kernels/linux/build.sh uml-inproc all && sha256sum .work/linux/out/uml-inproc/linux   # the same on both hosts
```

# T-105: The unkernel bundle for a distribution with systemd

**Source:** The operator, 2026-12-23 (`PodUtils/bunix`: a Linux system in a browser tab)
**Category:** feature
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

`PodUtils/bunix` runs the unkernel bundle in a tab, with a Debian that has a
stock systemd. The one-CPU kernel had no IPv6, `fq_codel`, HID, io controller
or `bpf(2)`, so units lost `IPAddressDeny=`, `IOWriteBandwidthMax=` and
others. A program that the user stopped with Ctrl-Z made each snapshot fail
with EBUSY. The OOM killer could take the session server of the host. The pin
was 172 commits behind.

## Premise

Measured on 2026-12-23: `kernels/unkernel/OPTIONS.md` has the size, the memory
and the boot time of each option. The new pin has its own `kw.cache=MiB`, so
two patches of podos go.

## Approach

1. Move the pin to `0f20c071` and rebase the series.
2. Four patches: a stopped task parks (`patches/linux/0005`), root can
   replace the boot id (`patches/linux/0006`, for a copy of a snapshot), a
   rename over a file of the lower layer of an overlay leaves no empty file
   after a crash (`patches/linux/0007`), and kwtty is safe from the OOM killer
   (`patches/unkernel/0008`).
3. Add the options, with `measure.sh` to measure each group alone.
4. Build `unkernel64.wasm` too, and boot each form in the smoke test.
5. Run `kernels.yml` with this commit, and release it.

## Prove

```sh
kernels/unkernel/build.sh all        # the smoke test and the four forms pass
kernels/unkernel/measure.sh table
```

## Done

2026-12-25. Steps 1 to 5. `podos-20261225-013ed82` (run
51774233266, commit `013ed82e`) has `unkernel.wasm`, `unkernel64.wasm`, the
SDK and `unkernel-smoke.txt`. The job `kernels / unkernel` says `forms: ... pass` for
`unkernel.wasm` and `unkernel64.wasm` with 1 and with 2 CPUs, and each `sdk:` and `park:` line
says `pass`. `kernels/unkernel/measure.sh table` prints the measurements of
`kernels/unkernel/OPTIONS.md`: that command was not run again for this close.

# T-106: Build each image in a container, for both architectures

**Source:** T-107: an arm64 image on an x86_64 host with no root and no qemu-user
**Category:** feature
**Milestone:** M2
**Priority:** P2
**Effort:** S
**Status:** partial

## Problem

`images/build.sh` needs the packages of Debian or Ubuntu and root on the
host, and qemu-user in the binfmt_misc table of the host for the other
architecture.

## Premise

Measured on 2026-12-23: a user namespace has a binfmt_misc table of its own
since Linux 6.7. mmdebstrap works as root of such a namespace in a docker
container, and the table of the host stays as it is.

## Approach

1. `images/tools/container.sh ARCH COMMAND`, with `Dockerfile` from the pinned
   snapshot and `arch-ns.py` for the namespace.
2. Compare the files of a build in the container with those of `images.yml`. Done on
   2026-12-26, amd64: the OCI archives of `agent-box` and `agent-box-browser` and the lists of
   packages are the same bytes. The erofs and ext4 files are not: a runner has erofs-utils
   1.7.1 and e2fsprogs 1.47.0, the container 1.8.6 and 1.47.2.
3. So `images.yml` builds in the container too, and the versions of a runner no longer
   matter. A native build there makes no user namespace. Not run yet.

## Prove

```sh
images/tools/container.sh arm64 images/build.sh web arm64
```

# T-107: The image web: a stock systemd for a browser tab

**Source:** The operator, 2026-12-23 (`PodUtils/bunix`)
**Category:** feature
**Milestone:** M2
**Priority:** P1
**Effort:** M
**Status:** partial

## Problem

The unkernel bundle has images of upstream with an init of its own. The
browser product needs a Debian whose PID 1 is the systemd of Debian: units,
timers, sockets, cgroups, `systemctl --user`, a journal that survives, `apt
install`. A boot in a tab must be short, and a power off must leave a clean
disk.

## Premise

Measured on 2026-12-23: with `systemd-sysv` alone a boot waits 90 s for
`dev-hvc0.device`, because no udevd makes the device unit; with `udev` it
reaches `running`. Each start of a unit costs about 25 million instructions of
1,800 million, so the count of processes sets the time of a boot.

## Approach

1. The leaf `web` on `base` (`images/layers/web.list`, `images/files/web/`,
   `images/files/guest/`, `images/hooks/web.sh`, `images/hooks/guest.sh`), with
   no change of a file of systemd.
2. `images/web/kwroot.sh`: the root for the bundle, the files of a boot first.
3. Build it with `images.yml` for both architectures, and compare two builds.
4. Run the cross-rung check with it (`release.yml`, job `rungs`).

Done, 2026-12-25: steps 1, 2 and 4, in the release `podos-20261225-013ed82` (run
51774233266, job `rungs (web)`). Step 3: `images/repeat.sh IMAGE ARCH` builds two times and
compares each file, and `repeat.yml` runs it each Tuesday for both architectures. amd64
passed on a rootless docker with Linux 6.18: 5 files with the same bytes. For arm64 the
runs 51750443508, 51774233266 and 51800776176, of three commits, gave the same four
files. Left: the first run of `repeat.yml`.

## Prove

```sh
images/build.sh web arm64 && images/build.sh web amd64
```

## Correction

2026-12-25. Steps 1, 2 and 4 are done: in run 51774233266 the jobs `images / build (web,
amd64, ubuntu-24.04)`, `images / build (web, arm64, ubuntu-24.04-arm)` and `rungs (web)`
passed, and `podos-20261225-013ed82` has the image. Open: the second half of step 3. No run that
compares two builds of `web` for one architecture was found. Build each architecture two times
from one commit and compare the SHA-256 of the files of the image.

2026-12-29: `images/repeat.sh web amd64` ran on `podos-g1`. Before the fix in `images/build.sh`, four files had
the same bytes (`erofs`, `ext4.zst`, `oci.tar`, `packages.txt`); only `BUILDINFO.txt` differed, because the
`units.sh` self-test prints its two ordering cycles in a random order. With the `podos-cycle-[ab].service` lines
omitted from `BUILDINFO.txt`, two builds of the same commit give `repeat.sh: 5 files, the same bytes in both
builds` (exit 0, `BUILDINFO.txt` SHA-256 `bc37a10f6f42aac1fea49ed936246e61d8de6ec5dae1157a03763418dfd6d97d`).
Open: two builds of `web arm64`.


# T-108: The golden snapshot and the system checks of the image web in each release

**Source:** T-107
**Category:** feature
**Milestone:** M3
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

A cold boot takes seconds, and a copy of a running machine starts in less. But
two copies must not share the machine id, the boot id, the SSH host keys or a
random state. And only a test on a booted machine shows that systemd works as
on other hosts.

## Premise

Measured on 2026-12-23, one CPU, 512 MiB, x86_64 host: from the golden
snapshot to a ready machine 1.9 s in Node; a first boot to `running` takes
4.2 s. 12 of 13 checks passed in Node and in Chromium. The check of cgroups has
one known limit: `IOWeight=` needs BFQ (`kernels/unkernel/OPTIONS.md`).

## Approach

1. `images/web/golden.mjs` makes the snapshot; `/usr/lib/podos/guest`
   gives each copy its identity. Its operations have hooks, a time limit and a
   result that the host reads.
2. `images/web/system/`: checks in three parts (general, systemd, debian), in
   Node and in Chromium. The general part knows no systemd, for other systems.
   Check 14 upgrades an old machine that its user has changed.
3. `web-set.json` describes the kernel variants, the image and the golden
   snapshots, so that bunix has none of these facts in its code.
4. `web.yml` runs both on the artifacts of a run, and `release.yml` calls it.
5. Run `web.yml` on the first runs of `kernels.yml` and `images.yml` with
   T-105 and T-107.

## Prove

```sh
gh workflow run web.yml --repo PodUtils/podos -f kernels_run=ID -f images_run=ID
```

## Done

2026-12-25. Steps 1 to 5. `podos-20261225-013ed82` (run
51774233266, commit `013ed82e`) has `web-golden.json`, `web-golden.disk.gz`,
`web-golden.snap.gz`, `web-set.json`, `web-checks-node.json` and `web-checks-chromium.json`.
The release run called `web.yml`: each job `web / checks`, `web / containers` and `web / set`
passed. The two files of checks have no check in the state `fail`.

# T-110: No check runs the faults of the vector driver that patch 0011 fixes

**Source:** The move of the UML targets to Linux 7.4, 2026-12-24
**Category:** measurement
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** partial

## Problem

Patch `linux-7.4/0011` fixes five faults of the vector network driver. The
boot check moves packets on `bess` and `tap`, but it passes without this
patch too. A new kernel version can bring a fault back, and no check sees it.

## Premise

Read in the source of 7.4: the TX timer that stays off after a down and an
up, the second free of a packet with a bad header, the header size of `gre`
and `l2tpv3`, and the lock in a freed queue (`ethtool -S` on a device that is
down). Seen one time in a boot check of `uml`: `vec0: Budget exhausted after
napi rescheduled`. Not measured: each of these faults on a kernel without the
patch.

## Approach

1. Add a check to `/init`: set `vec0` down and up two times, read its
   statistics while it is down (`ETHTOOL_GSTATS`), then ping the peer.
2. Let the peer of `uml-net.py` send a burst of more than 64 frames.
3. Run a `gre` pair in a network namespace, with a packet whose key is wrong.
4. Run each check on a kernel without patch `0011`, and keep those that fail
   there.

Done on 2026-12-24: step 1 and step 2, as `vecnet` (`boot/vecnet.c`). It fails
on a kernel without part 5 of `0011` (14 of 14 boots). It also found a fault
that was not known: `bess` lost its network after a down and up or a reboot (part 6).
Not done: step 3. The TX timer, the lock in a freed queue, and the packet with
a bad header still have no check that fails without their fix.

## Prove

```sh
kernels/linux/build.sh uml-smp boot   # passes with the patch, fails without it
```

# T-111: An idle UML kernel loses the wake of a disk request or a packet

**Source:** The comparison of Linux 7.4 with 7.3.7, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

Writes of 128 KiB to `ubd` had a second, slow mode in the comparison. Single
requests took up to 0.5 s, in one case 18.6 s.

## Premise

Measured: the slow windows hold one long request each. They come with 7.3.7
and with 7.4, with and without free page reporting. Read: `os_idle_sleep()`
did not look at a pending `SIGIO` and did not block it before its sleep.
`uml-inproc` has an idle of its own, which does not have this fault.

## Approach

Block each signal that can wake a CPU before the checks, and permit it in
`ppoll()` (`linux-7.4/0056` for `uml-smp` and `uml-smp-bbr3`, `0058` for `uml`).

## Prove

```sh
kernels/linux/build.sh uml-smp boot   # the machine boots; the numbers are in the text of patch 0056
```

## Done

2026-12-24, on a Google Colab runtime. Windows of 256 writes with a request over 20 ms, before and after: `uml-smp`
52 of 383 and 0 of 702 (one CPU), 48 of 269 and 1 of 322 (four CPUs), `uml` 8
of 92 and 0 of 108. The boot check does not measure this.

# T-112: A guest signal handler that interrupts the host clock function and forks

**Source:** The review of patch `linux-7.4/0057`, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P3
**Effort:** M
**Status:** done

## Problem

Where the host refuses `personality()`, each stub of a UML kernel has its host
vDSO at another address. A guest process can take a signal while it runs the
host clock function. When the handler forks, the child has a stub of its own.
The return from the handler in the child goes to the address in the vDSO of
the parent, and the stub of the child has nothing there.

## Premise

Read, not run: the guest vDSO takes the address of the host function from the
data of its stub at each call (`linux-7.4/0023`), so only a call that is
interrupted has the old address. Patch `0057` moves a vDSO only when it is
below the end of the guest addresses. With `ADDR_NO_RANDOMIZE` each stub has
the same address.

## Approach

1. Write a guest program that reads the clock in a loop, forks in the handler
   of a timer signal, and returns in the child. Run it under `noperso`.
2. If the child dies: let each stub move its vDSO to the same address when
   `personality()` is refused, also when it is above the guest addresses.
3. Compare the time to start a process before and after.

## Prove

```sh
kernels/linux/build.sh uml-smp boot   # the new check fails without the change
```

## Done

2026-12-24, on a Google Colab runtime. Each child that was forked inside the
host clock function died: 1858 of 1858. With `0057` as it is now each stub has
its vDSO at one address: 0 of 2167 died. `forksig` in the noperso boots of
`uml`, `uml-smp` and `uml-smp-bbr3` checks it. The time to start a process does
not change beyond the noise of that host (4 runs each, under load).

# T-113: A host SIGTERM or SIGINT can cost the last writes of a UML guest

**Source:** The runs of T-111, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

A host `SIGTERM` to a busy `uml` guest gave a panic at the signal in 29 of 340
power-offs. Also with no panic the last writes were not on the disk when the
guest had no working `/sbin/poweroff`: 50 of 50 power-offs of `uml` and of
`uml-smp`. The kernels of 7.3.7 have both faults.

## Premise

Traced: `ptrace()` returns `ERESTARTSYS` at the signal, and the handler of
`SIGTERM` and `SIGINT` had no `SA_RESTART`. Read: `orderly_poweroff()` only
queues a sync and does not wait for it. `uml-inproc` has the same race: it lost
the last write in 7 of 24 power-offs with one CPU, and in none of 56 with two
or four.

## Approach

`linux-7.4/0059`: `SA_RESTART`, a `ptrace()` that ended with `EINTR` is made
again, and a reboot notifier syncs before the power-off.

## Prove

```sh
kernels/linux/build.sh uml boot && kernels/linux/build.sh uml-smp boot   # power_off_boots: 50 power-offs each
```

## Done

2026-12-24, on a Google Colab runtime. 50 of 50 power-offs of `uml` and of `uml-smp` are clean, with the last write on
the disk. The kernels of 7.3.7 fail the same check.
`uml-inproc` has the sync of `0059` since its move to 7.4: 50 of 50 (run 51637018433).

# T-115: The LKL library is on Linux 6.18: its port to 7.4 hangs before init

**Source:** The move of the kernel targets to Linux 7.4, 2026-12-24
**Category:** feature
**Milestone:** M2
**Priority:** P3
**Effort:** M
**Status:** done

## Problem

`liblkl.a` was on Linux 6.18.0, and each other kernel of podos is on 7.x. The
smoke program of a port to 7.4 stopped before its first call.

## Premise

`lkl/linux` has no tree after 6.18 (master `0c39b6fbf482`, read on 2026-12-25), so
podos keeps the port as `0001` of `kernels/lkl/patches/`.

The cause: `lkl_run_init()` set `init_pid_ns.child_reaper` to 0 and then started
`idle_host_task`. `alloc_pid()` of 7.4 gives -EINVAL for each PID but 1 in a
namespace with no reaper; 6.18 asks that for `set_tid` only. The result was not
read. With no `idle_host_task` nothing gives the CPU of LKL to a host thread. Task
1 did not sleep in `begin_new_exec()`: a debugger shows that `lkl_start_kernel()`
returned and that the first `lkl_syscall()` waited.

## Approach

1. Patch `0003`: `child_reaper` stays PID 1, and a failure there is a panic with
   one line.
2. Patch `0004`: barriers for the virtio devices (pull request 660 of `lkl/linux`).
3. `0112` and `0113` of `kernels/linux/patches/linux-7.4`: a shorter boot.
4. `kernels/lkl/check.sh`: the tests of LKL as static programs, `virtio-race.c` and
   `kallsyms.c`, in each build.
5. The 6.18 pin, its patches and its kept copy are deleted.

## Prove

```sh
kernels/lkl/build.sh all   # smoke, then 9 lines "check: ..."
```

## Done

Measured on 2026-12-25 on a Linux 6.18 x86_64 test machine with 5 CPUs:

* Without `0003` the smoke program stops for 120 s; with it, `lkl-getpid 1`. No other
  change between the two runs.
* `check.sh` passes on the released 6.18 library and on this one: boot 35 tests, disk
  10 each with ext4, btrfs, XFS and VFAT, net 11 each on loopback and on a pipe.
* No hang: 100 of 100 smoke runs, 150 of 150 boot tests, and 100 of 100 for loopback
  and for each file system.
* Two clean builds in two directories give the same bytes in each file.
* Speed, 6.18 against 7.4: `getpid` 48 to 89 ns against 47 to 77 ns (medians of five
  runs), boot 82 ms against 55 ms (median of 15, with `0112` and `0113`).
* `liblkl.a` is 21.8 MB; it was 20.6 MB. The three largest causes: 0.72 MB of
  `.rela.data`, because `kallsyms` of 7.4 makes a relocation for each name (a linked
  program has none of them); 0.37 MB more code in `.text`; 0.20 MB of its relocations.
  `KALLSYMS_ALL` is off, and `0002` drops the names of data: 1.04 MB less.
* `virtio-race.c`, 1000000 rounds on x86_64: the released 6.18 library lost 4836 to
  5988 kicks in three runs, and this one 0. A lost kick is a request that waits for ever.
* `kallsyms.c`: 22121 of 51238 names had a wrong address before the change of `0002`,
  and 0 after it. The 6.18 library has the same fault.

`CONFIG_CRYPTO` is not set on 7.4. On 6.18 only Btrfs selected it, for its checksums; on
7.4 Btrfs takes them from `lib/crypto`. The disk test passes on Btrfs with each of
`crc32c`, `xxhash`, `sha256` and `blake2b`. The file `/proc/crypto` is gone. No program
could use an algorithm of that list: the socket for it (`AF_ALG`, `CRYPTO_USER_API`) was
off on 6.18 too. `CRYPTO_ANSI_CPRNG` of the LKL configuration does not exist on 7.4.

# T-116: PVM host interface updates and open review items

**Source:** A review of the PVM port to Linux 7.4, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** L
**Status:** partial

## Problem

`pvm-host` is on Linux 7.4 with patch `0001` of `kernels/linux/patches/pvm-74/`,
a merge of `kholia/linux` `pvm-730` (7.3.6) by podos. The review found no
fault of the merge. It found interface items in `kvm_pvm` that remain open.
The patch series `0003` to `0043` carries the fixes of `virt-pvm/linux` after
the `pvm-612` base and the podos port updates.

## Premise

`pvm-730` is based on the branch `pvm-612` of `virt-pvm/linux` as it was in June
2026. The fixes are later commits of that branch.
`kernels/linux/PVM-SECURITY.md` lists the open review items and the measured
tests.

The nested check hangs on an Intel Xeon Platinum 8370C, with the pair of 7.3.6
and with the pair of 7.4 (run 51528079905, copy 5).

## Approach

1. Done: take each fix as a patch of its own in `patches/pvm-74/`, with its origin.
2. Done: give the nested check a test for each item that fails without the fix. Two
   need `boot/pvm-inject.diff`, which plays a CPU that no runner is: `TSC_AUX` (`0049`) and
   `0050`. Three have none: the L1D flush, `0044` and `0053` (`PVM-SECURITY.md`).
3. Done: the cause of the hang on the Xeon 8370C (below).
4. Remove `HOLD` from `pvm-host.env` when the list at the end of `## Correction` is done.

A reader of 2026-12-26 (by reading, the switcher and the shadow page tables) found, and the lead has
checked the first in the code:

* **Blocker:** the end of an NMI (`asm_exc_nmi`, `entry_64.S`) has `PARANOID_RESTORE_CR3` and no
  `SWITCHER_RESTORE_CR3`, which `paranoid_exit` has. An NMI in the switcher goes back to it with the page
  tables of the host: the guest can run with the address space of the VMM.
* `pvm_prepare_switch_to_guest()` drops the result of each `kvm_set_user_return_msr()`.
* `pvm_flush_tlb_guest_current()` returns at once for a shadow root that is not valid, though a flush of the
  PCID was asked for (likely; inside the guest).
* `pvm_flush_hwtlb_gva()` misses PCIDs that have no software root (inside the guest).
* A narrower linear range (MSR) leaves the shadow entries outside it in use.
* To be settled: `gfn_to_pfn_cache_invalidate_all()` against the last access of the switcher to the PVCS page.

Patches `0054` to `0057` of 2026-12-26 close the first, the third, the fourth and the fifth. No test shows them.

## Prove

```sh
gh workflow run kernels.yml -f targets="pvm-host pvm-guest"   # pvm-nested: pass
```

## Correction

2026-12-24. An independent review of the whole series found these items. Each
has a patch, in the build after `549de14`:

* `0038`: PCID mode bit handling in the guest.
* `0039`: ASID allocation after a CPU return.
* `0040`: host instruction pointer state on a double fault.
* `0041`, `0042`: error reporting and CPUID input handling in the guest.
* `0043`: vmalloc area size after KASLR; `vmalloc_check()` in `boot/feat.c`
  tests it.

`main` has `0003` to `0043` since `44dae7a`.

2026-12-25. Patches `0044` to `0053` close the open items and what a review of the
whole module found. `kernels/linux/PVM-SECURITY.md` has a table with the patch, the
test and the red result of each, the CPU models, and the list of what a hostile guest
can try. The nested check has the tests `abi` and `stress`. They fail before the patches
and pass after them on 16 runners with 6 CPU models.

The hang on the Xeon 8370C is the 5-level fault of the guest, which `0025` and `0037`
repair. The Xeon 6973P-C hung in the same way and passes now.

The second review found no error in `0044` to `0053`. It could not finish the rest.

2026-12-26. An independent reader has read the switcher, the changes of PVM in `entry_64.S` and `calling.h`, and the
shadow page tables (the findings are in `## Approach`). The owner takes this reading, so no person has to read these
parts. `HOLD` stays for what is left, in this order (`PVM-SECURITY.md`, "What is left before the HOLD goes"):

1. A new reader for `0054` to `0057`, with the files that the last one did not have.
2. The results of `kvm_set_user_return_msr()`, and the question on `gfn_to_pfn_cache_invalidate_all()`.
3. The parts that were reviewed in part only, and the runs that no machine of podos can do (T-280).
4. Then remove `HOLD` from `pvm-host.env`.

# T-117: tcg-riscv64: the first JITed BPF program panics the kernel

**Source:** The boot check of `tcg-riscv64` on 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

A process of the guest that loads a BPF program panics `tcg-riscv64`:
`Unable to handle kernel paging request at virtual address ffffffff78000000`,
in `bpf_fill_ill_insns()`. A process needs `CAP_BPF` for that. Linux 7.3.7 has
the same code, so the released `tcg-riscv64` kernels must have the fault. That
is read in the source and not measured.

## Premise

`pgtable_cache_init()` of `arch/riscv/mm/init.c` makes the top-level page table
entries of the modules region with `CONFIG_MODULES` only. The BPF JIT uses the
end of that region in each kernel, and the podos guests have no modules. The
old boot check loaded no BPF program that the JIT compiles.

## Approach

1. Done: `kernels/linux/patches/linux-7.4/0090-riscv-mm-page-tables-of-the-BPF-JIT-region-without-modules.patch`
   makes the entries of the BPF region also without modules. The check
   `features` of the boot check loads and runs a JITed program.
2. A release with the fix.

## Prove

```sh
gh workflow run kernels.yml -f targets=tcg-riscv64 -f unkernel=false -f lkl=false   # podos-boot: features: ... a BPF program
```

## Done

2026-12-24. Patch `0090` is in `main` since `a56505b`. Run 51549596301 passed for `tcg-riscv64` and every other job.

# T-118: pvm-guest: a BPF program with a per-CPU map panics the guest

**Source:** The nested PVM check with a new test of the BPF JIT, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

A JITed BPF program that uses a per-CPU map or `bpf_get_smp_processor_id()`
panics `pvm-guest` under PVM: `BUG: unable to handle page fault for address
fffff0003ed15030`, `RIP: bpf_prog_...+0x49`, `Fatal exception in interrupt`
(run 51545992232, on AMD EPYC 7763 and 9V74 and on Intel Xeon 6975P-C). The
kernel of that run is `pvm-guest` of Linux 7.4 without patch `0030`. The
released `pvm-guest` kernels of 7.3.6 have no such fix: not measured.

## Premise

`pvm-guest` is a PIE kernel, and under PVM it runs outside of the upper 2 GiB.
The JIT cuts the address of the per-CPU offset to 32 bits. `pvm-guest` under
TCG or KVM does not move, so its own boot check passes.

## Approach

1. Done: `0030` and `0031` of `kernels/linux/patches/pvm-74/`, ported from
   `virt-pvm/linux` (`7ee5bb619948`, `3d085a93f5eb`). The check `features` of
   the boot check runs a program with a per-CPU array.
2. A release with the fix.

## Prove

```sh
gh workflow run kernels.yml -f targets="pvm-host pvm-guest"   # pvm-nested: pass
```

## Done

2026-12-24. `pvm-74/0030` and `0031` are in `main` since `a56505b`. Run 51549596301 passed for `pvm-guest` and `pvm-nested`.

# T-120: uml-inproc: a guest CPU enters the host process of a program that ends

**Source:** GitHub #69; ends of guests on hosted notebooks and leased machines
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** partial

## Problem

A guest of `uml-inproc` ends itself with memory free (`the host has ended
process N (no memory left?) while it ran guest CPU M in the kernel: the guest
ends`), or it stands still with no message.

## Premise

Shown with a kernel that prints the exit status of each host process and each
entry into a process with no user. Host: Linux 6.6, 4 guest CPUs, load:
`spawn-burst`, programs that dirty a 2 MB file with `MAP_SHARED` and exit, and
a build of QEMU:

```text
CPU 2 enters process 610933 that has no user: um_run_in < um_tlb_flush_now, detached 1
process 610933 ended with guest CPU 2 on it: si_code 1 status 0 retired by 610933
```

1. Writeback takes a page from a program that ends at the same time.
   `um_tlb_flush_now()` entered its host process with no reference, after the
   last user had left. The process ended by itself, with exit code 0.
2. The block of its thread went to the next process, and the guest CPU still
   pointed to it. Shown by a memory dump of a guest that stood still on the
   released kernel: the thread and the process of the block do not exist, the
   block says `go 0, running 0`, and `um_vcpus[1].lost` points to it. So the
   watchdog had seen the loss, but it acted only on a block with `go` or
   `running` set. While the new owner of the block runs, the guest ends with
   the message, and names that new process. When the new owner is parked, the
   guest stands still: the lost CPU holds a page table lock, and RCU reports
   stalls.
3. A second way to lose a guest CPU needs no foreign CPU: a thread gives up
   its host process before it wakes who waits for its guest CPU, a second
   thread comes in between, leaves last and ends the process. With both
   windows held open 3 of 3 guests stood still (after 36, 6 and 6 s). With
   the fix 362 s with 5,626 such holds lost nothing.

With a delay of 300 us between the look and the entry, 3 of 3 guests of the
old code lost a CPU and stood still. The released kernel ended 3 times
in 63 minutes of the full load on one host, and stood still once in a later run.

## Approach

1. A reference only under a lock of the MM (`um_hp_tryget()`). No way into a
   process by a bare pointer.
2. One host thread reads the exit status of each process. Only an end that is
   no retirement counts. The message names the signal or the exit code.
3. A process ends only when its other threads are parked.
4. The same on Linux 7.4.

## Prove

```sh
./p.sh                 # in the guest, um.diag_delay=300: red on the old code, green for 30 min
kernels/linux/build.sh uml-inproc boot
```

## Correction

2026-12-25, Linux 7.4. `spawn-burst` (5 guest CPUs, 12 GB) ended the released
kernel after about 2 minutes on a leased machine. The new one lived for
50 minutes on the same machine and lost no program in 51 rounds. The boot check
passes, and the VM image with it (run 51655717460).
Open: hours of load on a real machine.

# T-121: uml-inproc warns at the boot with more guest CPUs than host CPUs

**Source:** The runs of T-120, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

With 5 guest CPUs on 2 host CPUs (`taskset -c 0,1`) `uml-inproc` prints
`WARNING: kernel/sched/topology.c:3142 at build_sched_domains`. The released
kernel `ee8373f5` does so too. The guest works. `uml-smp` was not tried.

2026-12-24: it does not work as it should. With 8 guest CPUs on 4 host CPUs
(`taskset -c 0-3`, a kernel of 7.3.7) all programs ran on guest CPU 0: after
7 minutes of 12 containers `/proc/inproc` had 1,120,811 hand-overs for cpu0 and
0 for each of cpu1 to cpu7. The load was 21. The same load with 4 guest CPUs on
4 host CPUs gave about 90,000 for each CPU in one minute. So a user with fewer
host CPUs than `ncpus=` has one CPU for all programs.

## Premise

Not shown: two guest CPUs with the same host CPU get core and cache masks
that do not nest (`um_topology_init()`).

## Approach

1. Print the masks of all levels in this case.
2. Make them nest, or give no topology when guest CPUs share a host CPU.

## Prove

```sh
taskset -c 0,1 ./linux mem=1G ncpus=5 ... | grep -c build_sched_domains   # 0
```

## Done

2026-12-24. The warning meant more: all programs ran on CPU 0 (T-213, patch
`linux-7.4/inproc/0136`). Guest CPUs on one host CPU are threads of one core now.

# T-122: uml-inproc: the host ends a process of the guest with SIGSEGV

**Source:** The first candidate of T-120 on a machine under a CPU limit, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** partial

## Problem

A kernel with the cure of T-120 ended 2 times in 12 minutes of the full load on
a host with a CPU limit (82 to 94 % of the periods throttled) and AVX-512:
`host process N was ended by signal 11 ... while it ran guest CPU 3 in the
kernel: the guest ends`. The process lived for less than 0.2 s. No handler ran.

## Premise

The signal stack of a thread was full. The kicks (SIGUSR1, SIGUSR2) had
`SA_NODEFER`, so they nest without a limit, and the host puts one frame on the
other before a handler runs its first instruction. A frame has 3.1 KB with
AVX-512. When the next one does not fit, the host ends the process with
SIGSEGV. Measured on a host of that kind, 5 guest CPUs with 1.5 host CPUs:

| signal stack | old kicks | with the cure |
| --- | --- | --- |
| 24 KB | ended by signal 11 in 2 of 6 runs, after 3 and 189 s; up to 21,568 bytes in use | 6,144 bytes in use in two of 10 min |
| 14 KB (test build) | ended by signal 11 in 2 of 2 runs, after 176 and 9 s | no end in 2 runs of 10 min, 6,144 bytes in use |

Both times the reaper showed seven frames on the stack of 24 KB, each nested in
the one before: six of SIGUSR2, one of SIGUSR1, and 3 KB left. The process
was 0.3 s old, had one or two threads and ran a guest CPU in the kernel, as in
the two events above.

A second way was found by reading: `um_hp_fork()` blocked SIGSEGV too.

## Approach

1. A kick holds up the other kicks until its handler is done.
2. Nothing blocks SIGSEGV, SIGBUS, SIGSYS, SIGTRAP, SIGILL and SIGFPE.
3. `um_claim()` sends one signal for one request, not one each 2,000 spins. A
   handler that finds no room for one more frame says so and ends the guest.
4. The reaper shows the signal stacks, the age and the last step of a process
   that such a signal has ended.
5. Left: a host with AMX, whose frames can have 11 KB (`AT_MINSIGSTKSZ`).

## Prove

```sh
grep 'signal stack' /proc/inproc   # in the guest, under a CPU limit: two frames at most
```

## Correction

2026-12-25. The boot check of the kernel for 7.4 passes (run 51637018433).
Open: hours of load under a CPU limit, and step 5.

# T-127: uml-inproc: a program that reads, copies or cuts its own code meets the jumps

**Source:** `PodUtils/podnet#1029`, and the review of patch `0114`, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P3
**Effort:** M
**Status:** open

## Problem

The kernel rewrites `syscall` instructions in its copy of a program. Up to
`vm-20261218-b1258e1` it also overwrote the bytes after them, and programs
crashed. Patch `0114` does not do that any more, and `textpatch` checks it.
These limits stay, on the released kernel too:

1. A program that reads its own text in memory finds a jump in place of one
   instruction before a hot `syscall`: a check sum over its own code differs.
2. A program that copies such a function to other memory and runs it there
   jumps to a wrong address: the jump is relative.
3. A shared library or PIE that unmaps the end of its own text, and then makes
   a system call, ends with SIGSEGV: the stubs lie in the last page. The guest
   goes on.
4. `rt_sigreturn` keeps its trap (about 2 us for each signal), because
   unwinders compare the 9 bytes of that call.
5. A process that made the last page of a text writable, or put other memory
   over a part of the text, or whose text a debugger wrote to in more than 16
   pages, stops new stubs in that text for all processes. Sites that are not
   rewritten yet keep their trap. No program gets a wrong result.
6. The proof that an instruction begins at an address looks at the bytes before
   it. 15 bytes or more of data right before a function, whose first bytes
   decode in another step, could defeat it. No such program is known.
7. The second copy of a text (patch `0118`) is memory of the host that no cgroup
   of the guest is charged for, as the first copy.
8. DynamoRIO, Pin and other tools with a dynamic loader that translate a program
   see the jumps. They were not run.

## Premise

Shown for 3: a case that maps the file, unmaps all but the first page and
calls the site gives signal 11 for ET_DYN and the right result for ET_EXEC,
the same on the released kernel. 1, 2 and 8 follow from the design and were
not run. No program that does 1, 2 or 3 is known.

## Approach

1. A switch for one program, for example a `prctl()` before `exec`, that gives
   its mappings the unchanged text (`VM_UMFILE` of patch `0118`).
2. For 3: give the rest of the text its own pages when a part is unmapped.
3. For 4: look for a way that leaves the 9 bytes as they are.

## Prove

```sh
kernels/linux/build.sh uml-inproc boot   # textpatch has a case for each point
```

## Correction

2026-12-25. The case `control` ended one time by its alarm of 60 s (run
51630496831). It was no hang. The sender of the signals had no pause, and the
next signal was there before the handler was done. On a runner of GitHub the
program did 2,400 to 7,800 calls in a run, with more than a million signals.
Each 16 signals now wait for a call that is done: 550,000 to 700,000 calls with
as many signals (run 51637018433). The released kernel still ends in this case.

# T-128: uml-inproc: a mapping that only reads a program shows changed bytes

**Source:** the work on `PodUtils/podnet#1029`, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

A private mapping of a program that had run in the guest, and a shared mapping
of a file that is open to read only, showed the jumps of patch `0114`. A tool
that reads through `mmap()` stored them: `git hash-object -w` of a used
busybox made an object with other contents than the file.

## Premise

Measured on the released kernel and on the fixed one, on one host.

## Approach

Patch `0118`: only a mapping that runs the program sees the changed bytes.

## Prove

```sh
kernels/linux/build.sh uml-inproc boot
```

`textpatch`, case `views`: red on `vm-20261218-b1258e1`, green with the patch.
Cases `dontneed` and `emulator`: red on the first form of the patch (`8763546`).

## Done

2026-12-24: `0118`. The full boot check passes, and `git hash-object -w` of a used
busybox gives the object of the file.

# T-129: uml-inproc: one single step of a debugger ends the machine

**Source:** the work on `PodUtils/podnet#1029`, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

`PTRACE_SINGLESTEP` through a rewritten system call entered the kernel with the
trap flag set: `Kernel panic - not syncing: a fault in the kernel at
um_entry_start`. Each user of a guest can trace an own child, so each user
could end the machine. A breakpoint behind a rewritten call broke the program.

## Premise

Measured on the released kernel and on the fixed one, on one host.

## Approach

Patch `0119`: a step runs the copy of the instruction and ends in the program. A
trap flag in the kernel is dropped. A debugger reads the bytes of the file, and
its write puts the rewritten sites of that page back for this process.

## Prove

```sh
kernels/linux/build.sh uml-inproc boot
```

`textpatch`, cases `step` and `debugger`: red on `vm-20261218-b1258e1` (`step`
ends the guest), green with the patch. Case `nesting`: ends the guest with the
first form of the patch (`8763546`).

## Done

2026-12-24: `0119`. The full boot check passes.

# T-130: unkernel: a save is refused while a program is traced or its vfork parent waits

**Source:** `PodUtils/bunix`, and the message of the podos patch linux/0005 of the unkernel
**Category:** defect
**Milestone:** M2
**Priority:** P2
**Effort:** M
**Status:** done

## Problem

A snapshot of the unkernel guest ends with EBUSY after 2 s when a program is
under a debugger (`gdb`, `strace`), when a stopped child of `vfork()` holds its
parent, or when a task waits longer than 2 s for the disk of the host.

## Premise

Shown on the kernel of run 51542533222 with `smoke/park.mjs`, with one CPU and
with two (run 51627829039): `errno 16, park[143]:t did not park` for a traced
program, `park[143]:D` for the parent of a stopped vfork child, and `dd[88]:D did
not park after 1995 ms` for a write that the host has for 5 s.

## Approach

1. linux/0014. The parent of a vfork child parks in its wait, with
   its state on the heap, and the child parks as each other task.
2. linux/0015. A task in `ptrace_stop()` stays there and counts as
   parked. After a restore it goes on behind the stop on a fresh stack.
3. linux/0016. While the host has a disk request, a phase waits up
   to 15 s in place of 2 s.
4. The stops at an event, and FUSE: T-185.

## Prove

```sh
kernels/unkernel/build.sh sdk    # park: pass, with 1 CPU and with 2
```

## Done

2026-12-24. Linux 0014, 0015 and 0016 of the unkernel, in `dc3f405`. Run 51647750030
passed `smoke/park.mjs` with one CPU and with two: nine kinds of stops of a tracer and
a stopped vfork child, each with a snapshot and with two restores, and a write that
the host has for 5 s. The web checks of run 51656026367 used that bundle.

# T-131: unkernel: a stored machine starts only with the same count of CPUs

**Source:** `PodUtils/bunix`
**Category:** feature
**Milestone:** M2
**Priority:** P3
**Effort:** L
**Status:** open

## Problem

A snapshot with four CPUs does not start on a host that gives two. The SDK
refuses it (`snapshotCpuMismatch`), and the machine boots cold from its disk.

## Premise

`__kw_resume` starts the CPUs that were on at the save. The tasks of a CPU that
is not there need another one. Read in the source, not run.

## Approach

1. Take the CPUs that go offline (`cpuhp`) in the guest before the save, or as
   the first step after a restore with one CPU.
2. Let the SDK pass the new count, and bring more CPUs online after the restore.

## Prove

```sh
node images/web/system/run.mjs --cpus 4 --only 13    # with a restore on 2 CPUs
```

# T-132: unkernel: packs for the 64-bit kernel and for more than one CPU

**Source:** `PodUtils/podos#81`, its section "Not done"
**Category:** feature
**Milestone:** M2
**Priority:** P3
**Effort:** L
**Status:** open

## Problem

A pack of translated code runs only on the kernel with a 32-bit memory and one
CPU. A machine with more CPUs or more than 4 GiB gets the error `abi` and runs
the JIT alone: a boot of the image `web` takes 4.1 s in place of 2.7 s.

## Premise

A pack has no notice when another CPU changes a page of code (`smp=0` in the ABI
text of `pack.zig`), and its addresses are 32 bits wide.

## Approach

1. Clear `valid` of a page on each CPU when one writes to it, with the flush
   that the TLB has already.
2. Make the pack compiler (`aot/` of `PodUtils/bunix`) write 64-bit addresses.

## Prove

```sh
# stats().packs.active is 1 with cpus: 2, and with unkernel64.wasm.
```

# T-133: unkernel: native WebAssembly programs in place of hot guest programs

**Source:** `PodUtils/bunix` (research, `CONFIG_KW_NATIVE`)
**Category:** feature
**Milestone:** M3
**Priority:** P3
**Effort:** L
**Status:** open

## Problem

kwemu runs a compiler about ten times slower than the host. bunix has a kernel
patch, `CONFIG_KW_NATIVE`, that starts a WebAssembly module in place of a guest
program. No branch of podos has it.

## Premise

bunix reports 13 to 25 s against 135 s for `cc1` of one file. podos has not
measured it, and the patch is not published.

## Approach

1. Ask bunix for the patch and its interface (a COORD issue).
2. Review what a module can do that a guest program cannot, and measure it.

## Prove

```sh
# The same cc1 run with and without the module, three rounds in turns.
```

# T-134: The feature layers of images/systems as files of a release

**Source:** `PodUtils/bunix`, which builds them itself at its pin of podos
**Category:** feature
**Milestone:** M3
**Priority:** P2
**Effort:** M
**Status:** open

## Problem

`release.yml` has the systems of `images/systems/` but no feature layer (code,
containers, docker, x86). A layer fits only the root that it was made from, so
bunix builds the roots again.

## Premise

`images.yml` builds them with `SYSTEM-features` and checks each selection. Two
systems have the same file names (`code.erofs`), so a flat list of assets cannot
hold them. The check of an upgrade that a kill cuts uses the live archive of
Debian and has failed once (run 51448376347).

## Approach

1. Compare the root of a features job with the root of the plain system job:
   they must be the same bytes (T-106, step 2).
2. Name the assets `SYSTEM-NAME.erofs`, and write that name into the selection.
3. Find why `dpkg` did not finish after the kill, then add the jobs to
   `release.yml`.

## Prove

```sh
gh workflow run images.yml -f images="debian-features ubuntu-features arch-features alpine-features" -f kernels_run=ID
```

# T-135: tb-link of riscv64 stopped once under qemu-pcache, not explained

**Source:** the runs of the TCG tests of upstream for GitHub #80, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P3
**Effort:** S
**Status:** open

## Problem

`tests/tcg/multiarch/tb-link.c` for riscv64 stopped one time with SIGSEGV
(exit 139). It ran in a debug build (`--enable-debug-tcg`, glibc) of
qemu-pcache 11.2.0, with a warm cache and `QEMU_PCACHE_VERIFY=1`. The run
compared 1368 blocks and found all of them equal. There is no backtrace.

## Premise

Seen once, not explained. Measured after it, in the debug build with the
later fixes of the cache: 0 of 1800 runs stopped with patch 0005 of
`hypervisors/qemu/patches/`, and 0 of 1800 without it (600 each with no
cache, a warm cache and the verify mode; run 51562048475). So patch 0005 is
not shown to be the cure. Without patch 0005, `munmap-pthread` stops in 1 of
5 runs of a release build; its backtrace is `target_munmap`,
`tb_invalidate_phys_range`, `tb_jmp_cache_inval_tb`. Not measured: the build
that stopped, in a loop.

## Approach

1. `hypervisors/qemu/variants/check-pcache.sh` runs `tb-link` for each guest with the cache and in the
   verify mode on each build. Keep the output of a run that stops.
2. When it stops again, run it in a loop in a debug build with core files,
   and read the backtrace.

## Prove

```sh
PODOS_QEMU_VARIANT=pcache hypervisors/qemu/build.sh amd64   # pcache-tcg: riscv64: no status differs
```

# T-140: A discard sends the same free area again for each deleted file

**Source:** The operator of a leased machine (`uml-inproc`, `vm-20261218-b1258e1`), 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

A guest had its root on an ext4 with the mount option `discard`. 42 GB were
deleted. 40 minutes later a kworker still sent discards, 1.4 TB in all on a
disk of 53 GB. The I/O pressure was 60 to 75 %, an `fsync()` took 70 to 320 ms,
and logins timed out. A remount with `nodiscard` did not stop it.

## Premise

Measured in a small guest with the released kernel:

* 2000 deleted files of 16 KiB (32 MB) sent 60 GB. The queue was empty after
  21 s, and the worst `fsync()` took 581 ms.
* The count of sectors is right: `strace` on the host saw `fallocate()` calls
  for the same number of bytes.
* 599 discards were 285712 `fallocate()` calls.

Three causes:

1. ext4, since commit 68da4c44b994 and also in 7.4: `ext4_try_to_trim_range()`
   discards from a freed extent to the end of the free area around it.
2. `inproc/0101`: a discard of up to 1 GiB, but `do_io()` cuts it by a mask
   that has room for 64 sectors, and reads past it.
3. `ext4_discard_work()` does not look at the mount option.

## Approach

Patches `0080` to `0082` of `linux-7.4`, and `boot/discard.sh`. `inproc/0101`
must lose its own limit of a discard in the move to 7.4.

## Prove

```sh
kernels/linux/boot/discard.sh uml-smp .work/linux/out/uml-smp/linux WORKDIR ZIG ncpus=2 seccomp=on
kernels/linux/boot/check-inproc.sh uml-inproc .work/linux/out/uml-inproc/linux WORKDIR ZIG
```

## Done

2026-12-24. Patches `0080` to `0082` pass in the boot check of `uml`, `uml-smp`
and `uml-smp-bbr3` on Linux 7.4 (run 51517038912). The three fixes also passed
on `uml-inproc` 7.3.7. `uml-inproc` on 7.4 passes
too: 1.0 times the bytes that were freed (run 51637018433).

# T-141: hostfs share handling and attributes (GitHub #77)

**Source:** GitHub #77
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

`hostfs=DIR` does not restrict mounts to the named share, and extended
attributes `user.*` are not available on shared files.

## Premise

Read GitHub #77. The released `uml-inproc` of `vm-20261218-b1258e1` has the
earlier hostfs behavior: a mount path can resolve outside `DIR`, and a `touch`
in the guest does not reach the host.

## Approach

Patches `0083` to `0085` of `linux-7.4`, and `boot/hostfs.sh`. The host names its
shares (`hostfs=DIR`, `hostfs.NAME=DIR`, mconsole), and only named shares can be
mounted. Each lookup starts at the share directory and follows no link. The
target disables `/dev/mem` and `/proc/kcore`. The machine of `vm/` shares its
seed only. `inproc/0108` and `gpu/0211` must drop `hostfs_owner=` and the check
of `..` in the move to 7.4.

## Prove

```sh
kernels/linux/boot/hostfs.sh uml-smp .work/linux/out/uml-smp/linux WORKDIR ZIG ncpus=2 seccomp=on
```

## Correction

2026-12-24. An independent review found the first form of these patches not
sufficient for link resolution, share layout and file modes. `boot/hostfs.sh`
covers these cases, and the kernel before the change fails them. A second review
found share paths that depended on writable directory contents and directory
mode changes that affected setuid behavior. The kernel now refuses to start with such shares.
`uml-inproc` on 7.4 passes `hostfs.sh` (run 51637018433).

2026-12-25. The cost of `0085` (the attributes `user.*`): 2,000 files on a share, two
`uml-inproc` kernels that differ in this patch only, in turns, on a leased machine with
no other work (EPYC 9V74, `ncpus=2`). The time of one call, the median of 10 boots:

| Call | without `0085` | with it |
| --- | --- | --- |
| `stat` | 6.7 us | 6.7 us |
| `open`, `close` | 10.5 us | 11.6 us |
| `open`, `read`, `close` | 13.9 us | 14.7 us |
| `open`, `write`, `close` | 15.0 us | 15.1 us |
| `listxattr` | 5.5 us | 9.1 us |
| `getxattr` of `security.selinux` | 5.9 us | 6.4 us |

The boots of the two kernels overlap in each line, least in `listxattr`, which asks
the host now.
By reading, `0085` adds nothing to `stat` and `open`. `ls -l` of 2,000 files asks for the
attributes: about 7 ms more.

## Done

2026-12-25. Released in `podos-20261225-013ed82` and `vm-20261225-dac5838`. T-238 has the run on
gVisor.

# T-145: The disk of a UML kernel does not see that its file grew

**Source:** A launcher whose machine filled its disk, 2026-12-24
**Category:** feature
**Milestone:** M2
**Priority:** P2
**Effort:** M
**Status:** done

## Problem

The image lets `/` grow at boot (`vm-seed grow`). A machine that runs cannot
get more room: the guest keeps the size of the disk from its start.

## Premise

`ubd_add()` in `arch/um/drivers/ubd_kern.c` is the only place that reads the size
of the file (`ubd_file_size()`) and calls `set_capacity()`. `ubd_config()` of the
management console refuses a disk that is in use. ext4 grows while it is
mounted (`resize2fs`).

## Approach

1. Let the guest ask for the size again: a write to a file in
   `/sys/block/ubda/`, or the `config` command of the console with the same file.
   Only a larger size counts: `set_capacity_and_notify()`.
2. The map of the changed parts (patch 0049) must get the new size too.
3. `podos-vm-alive.service` of the image asks each 10 s and calls `vm-seed grow`.

## Prove

```sh
kernels/linux/boot/grow.sh uml-smp .work/linux/out/uml-smp/linux WORKDIR ZIG ncpus=2 seccomp=on
truncate -s +1G disk    # on the host, with a writer in the guest
# in the guest within 20 s: df shows 1 GiB more, and e2fsck is clean after the power-off
```

## Done

2026-12-24. Patch `0086` of `linux-7.4`: `/sys/block/ubdX/rescan` and the mconsole
command `config ubdN=rescan`. The map of `ubd.dirty=` grows too, and `vm-state`
begins again when the disk grows during a save. `boot/grow.sh` passes for `uml`,
`uml-smp` and `uml-smp-bbr3` (run 51517038912), and `vm/state/check.sh` grows the
disk of a real machine during its saves. `vm-seed alive` asks each 10 s, and
`vm-seed grow` asks at once. `uml-inproc` on 7.4
passes `boot/grow.sh` too (run 51637018433).

# T-146: The UML kernels make 13 network interfaces that nobody asked for

**Source:** The command lines of the launchers, 2026-12-24
**Category:** defect
**Milestone:** M2
**Priority:** P3
**Effort:** S
**Status:** done

## Problem

A machine starts with `bond0`, `dummy0`, `ifb0`, `ifb1`, `tunl0`, `gre0`,
`gretap0`, `erspan0`, `ip_vti0`, `ip6_vti0`, `sit0`, `ip6tnl0` and `ip6gre0`. Each
new network namespace gets the tunnels again. A usual server has none of
them, because there these drivers are modules.

## Premise

`uml` and `uml-smp` have only `dummy0` and `sit0` (measured 2026-12-24).
Measured with `uml-inproc-linux` of `vm-20261218-b1258e1`: with the words
`fb_tunnels=none dummy.numdummies=0 ifb.numifbs=0 bonding.max_bonds=0`, only `lo`,
`eth0` and `tailscale0` are there, a new namespace has only `lo`, and
`ip link add dummy7 type dummy` works.

## Approach

1. Make these values the defaults of `uml-inproc`: an embedded bootconfig, with no
   patch (T-201).
2. Take the row out of `vm/README.md`.

## Prove

```sh
# in the guest, with no such word on the command line:
ip -br link | wc -l     # 3 or less, with no Docker
```

## Correction

2026-12-25. `uml-inproc` takes `linux-7.4/0071` too, with the check `netdevs`: the kernel
without it had 13 such devices.

## Done

2026-12-25. `linux-7.4/0071` is in `uml`, `uml-smp`, `uml-smp-bbr3` and `uml-inproc`. The
check `netdevs` (`kernels/linux/boot/umlreview.c`) fails on each network device but `lo` and
`vec*`. It is in the list of each of these four kernels, and each boot check of
`podos-20261225-013ed82` (run
51774233266, commit `013ed82e`)
says `every check of /checks passed`. `vm/README.md` gives the new default.

# T-147: The host can only read on the console that it is short of memory

**Source:** The launchers, 2026-12-24
**Category:** feature
**Milestone:** M2
**Priority:** P3
**Effort:** S
**Status:** done

## Problem

When others on the host take its memory, `uml-inproc` gives memory back and
says `um-memory: the host has been short` on the console. A launcher counts
these lines to tell the people in the machine. A change of the text breaks it.

## Premise

`/proc/inproc_memory` in the guest has the numbers of the guard. The image can
write to `rw/` of the seed (`vm/SEED.md`).

## Approach

1. `vm-seed alive` reads from `/proc/inproc_memory` what the host has and below
   which size it is short, and writes `host_free_mb=` and `host_short=` to `rw/state`.
   Done. `vm/boot/check.sh` fails when the text of the kernel changes.
2. For the host: `um-memory` writes one line of 128 characters to
   `UML_DIR/UMID/memory`, with fixed keys: `state`, `host_mib`, `reserve_mib`,
   `guest_mib`, `ended`, `last` (patch `linux-7.4/inproc/0115`). `vm/README.md` tells a
   launcher how to read it. Done. `check-guard.sh` checks the states, the count and
   the last name.
3. The image read two sentences of `/proc/inproc_memory`. Put the same
   line there, and let `vm-seed` read it.
4. The text on the console stays as it is.

## Prove

```sh
vm/boot/check.sh KERNEL PASST IMAGE .work   # with a holder of memory on the host: rw/state says host_short=1, then 0
kernels/linux/boot/check-guard.sh IMAGE .work ZIG large full never
```

## Done

2026-12-25. Point 3 is done. The first line of `/proc/inproc_memory` is that of
the file for the host (patch `linux-7.4/inproc/0164`), and `vm-seed` reads it.

# T-150: A fork that the host refuses leaves a freed MM in the list of the UML kernel

**Source:** The review of PR #71, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

`init_new_context()` puts the new MM into `mm_list` and then starts its stub. When
that fails, the caller frees the MM, and the list keeps the pointer. A limit of
processes of the host (`ulimit -u`, `pids.max`) is enough. Linux 7.3.7 and 7.4 have
this fault, and so has each UML kernel with a stub that podos released.

## Premise

Measured on a GitHub runner, 2026-12-24 (runs 51505375855 and 51509943394): with 60
tasks for the kernel, `forklimit 5` (`kernels/linux/boot/umlthreads.c`) hangs
`uml-smp` of `podos-20261216-ad0aa94` after "clone failed, errno = 11". With the
patch the guest gets 5 refusals, and the next fork works.

## Approach

`linux-7.4/0060`: take the MM out of the list when its stub does not start. The
same failure leaked a page of the kernel process each time.

## Prove

```sh
kernels/linux/boot/check.sh uml-smp linux /tmp/w zig | grep 'few-tasks: pass'
```

## Done

2026-12-25. Released in `podos-20261225-013ed82` (run 51774233266: `few-tasks` passes on each UML kernel with stubs).

# T-151: The patches of PR #71 in the common UML kernels (GitHub #72, #73, #74, #75)

**Source:** GitHub #72, #73, #74, #75 and PR #71
**Category:** feature
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

PR #71 has a target `uml-gpu` with eleven patches: a gVisor host, devices of the
host, the threads of a guest program side by side, page cache that goes back to
the host, the data of a seccomp trap, `/proc/cpuinfo` and `hostfs_owner=`.
Consumers want these in the usual kernels, not in one more target.

## Premise

A review found faults in the form of the PR. Shown on a runner or on a test
machine (runs 51505375855 and 51526265773): in ptrace mode one busy program takes
the CPU for ever; with `ulimit -n 512` the guest does not start; when the host
refuses a mapping while a program gets its second host thread, programs end by a
signal; when the stub dies at that moment, a CPU hangs; when the host has no room
for a queued signal, a busy thread is never stopped again. Found by reading only: a
mark that stays set after a refusal at the third thread, and a walk of page tables
with no lock.

## Approach

`linux-7.4/0061` to `0071`, `0074` to `0078`, and `0072` for ptrace mode, in `uml`,
`uml-smp` and `uml-smp-bbr3`. `um_host_free=` (`0070`) works by itself: the guest keeps a
reserve of the host free, 5 % of the smaller of `mem=` and what the host or the
limit of its container has, from 128 MB to 1 GB. There is no target `uml-gpu`. `hostfs_owner=` is part of the hostfs
work. The larger fault-around window of the PR (1 MiB) is not taken: it makes up to
256 mappings of the host for one fault, and nobody has measured it on plain Linux.

Three faults of this work came up in the checks after the merge with `main`, and
are gone (2026-12-24): `0072` took `0100` out of `uml` again (T-169: 17 of 83 rounds
of `refill` read freed pages, then 0 of 81); a stub that the host ended while it
worked on a queue made the guest panic (`0061`: 6 of 20 starts with 8 CPUs, then
0 of 20); the alignment check flag (T-180).

Two reviews (2026-12-24) found more, and each point is fixed. Shown before and
after on a test machine: a stub that the host ends in a full batch of mappings, or
at its start, hung the guest for ever with one CPU (`0061`); a pin of memory for a
device that failed was only a line in the log (`0068`); a reserve above the memory
of the host ended programs, and one failed look at the host switched it off
(`0070`); a write after `mprotect()` of 1 GiB took 55 ms (`0069`, now 2.5 ms). The
checks are in `kernels/linux/boot/umlreview.c` and `umlmodes.sh`.

## Prove

```sh
kernels/linux/build.sh uml-smp all && kernels/linux/build.sh uml all
gh workflow run kernels.yml -f targets="uml uml-smp uml-smp-bbr3"    # the job gvisor, too
```

## Done

2026-12-25. Released in `podos-20261225-013ed82`, with the job `gvisor` of the same run. T-183 has the open cost of
`uml_threads=`.

# T-152: gVisor maps a sealed table into each stub, and no UML kernel starts there

**Source:** The gVisor test of PR #71, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

gVisor (systrap) rewrites the system call instructions of a program into jumps
through a table, and maps the table between 0x60000 and 0x70000 of the program.
Since 2026-10-06 (gVisor commit c89b5d137) the table is sealed. The first `munmap()`
of a new stub, which clears its address space, fails with EPERM, and the guest ends
at its first program. The fault data of GitHub #72 is a second fault, behind this
one.

## Premise

Measured with runsc release-20261221.0 on a GitHub runner (run 51505375855): `uml`
and `uml-smp` of `podos-20261216-ad0aa94` and the kernel of PR #71 all end with
"Attempted to kill init! exitcode=0x0000000b". Read in the source of gVisor: a
program that sets its GS base is left alone.

## Approach

`linux-7.4/0073`: the first call of a stub sets its GS base to 0. The job `gvisor`
of `kernels.yml` runs the kernels in a pinned runsc, and in the newest one, which may
fail: the cure depends on a rule of gVisor.

Measured on a GitHub runner, 2026-12-24 (run 51641372660): the Ubuntu disk in the
sandbox with systemd, `apt-get update`, Docker, Podman, a compiler, a power-off and
`e2fsck`. `fstrim` does not work there: gVisor makes no hole in a file. With the
host sockets (`runsc --network=host`) a download through passt stood still after
24 KB; with the network stack of gVisor it did not.

## Prove

```sh
kernels/linux/boot/gvisor-check.sh uml-smp linux /tmp/w zig passt-linux-amd64 ubuntu-vm-amd64.ext4.zst
```

## Done

2026-12-25. Released in `podos-20261225-013ed82`: the job `gvisor` boots the three kernels in the pinned and in the newest
runsc. T-198 closed a lost interrupt there.

# T-153: A GPU of the host in the guest with no step by hand (GitHub #72)

**Source:** GitHub #72 and PR #71; the work on `linux-7.4/0068`, 2026-12-24
**Category:** feature
**Milestone:** M3
**Priority:** P1
**Effort:** M
**Status:** partial

## Problem

`uml-smp` gives the guest an NVIDIA GPU of the host (`hostdev=`,
`linux-7.4/0068`). A person still has to copy the driver files into the guest,
install the container toolkit and write the CDI file.

## Premise

Read: a program in the guest needs the user-space files of the driver in the
version of the kernel module of the host, so an image cannot hold them.
Measured on 2026-12-25 on a Tesla T4 (driver 580.82.07, host kernel 6.6, 2 CPUs,
13 GB of memory) with the kernel `2736d55c8129` of run 51668707461: each of the 22
steps of `gpu-test.sh` passes, in 20 minutes. CUDA in one and in 8 threads, with
threads that sleep until an event of the GPU, programs that `kill -9` ends in their
work, memory pressure while the GPU reads a mapped file that the program can only
read (61 to 62 reads, the same bytes), and a Docker container with the GPU. No
pin of memory failed, and the kernel log of the guest has no warning. That host has
a `/dev/shm` with `noexec`: the guest memory was in a memfd (`0065`).

| Copy, GB/s | Host | Guest |
| --- | --- | --- |
| pinned memory, to the GPU and back | 12.4 and 13.1 | 11.9 and 12.8 |
| ordinary memory, to the GPU and back | 4.6 and 4.4 | 4.1 and 3.7 |
| pinned memory, a program that sleeps until the event | not measured | 2.7 and 2.6 |

Measured on 2026-12-25 on two machines of the same kind, with the disk of `f656ca63` and no step by
hand:

* `gpu-test.sh` as a whole: PASS, with the kernel of run 51833444832 and `mem=3000M`.
* One disk, five boots. Boot 1 copies the driver (756 MiB), and `docker run --device
  nvidia.com/gpu=all` has CUDA. Boot 2 copies nothing. Boot 3, with another text in the file
  `version`, copies again. Boot 4 with no GPU, and boot 5 with no `driver/`, give one line in
  `rw/problems`.
* Two guests with one GPU at the same time: 75 and 67 rounds in 30 s, no wrong sum.
* `kill -9` of a program of one guest (3 times) and of the whole guest in its work: the other
  guest goes on, and the host has no GPU process of the dead guest after 1.2 s.
* A guest in a gVisor sandbox: CUDA with 1 and 4 threads and with threads that sleep. The
  released `runsc` does not start on that machine, a container that refuses new
  namespaces. So it was a build of the branch `go` of gVisor with no namespaces, no seccomp
  notify, two files in `/sys/module`, and the driver ABI of 580.95.05. The copy of the driver
  took 4 minutes, so the unit has 900 s now. `docker run` with the GPU in that guest gave no
  output in 4.5 minutes, one try, cause not known.

Copies and rounds of `cuda.py` in 10 s, host and guest in turn on a quiet machine, the median of 5
runs in the guest and 10 on the host:

| | Host | Guest, `uml_threads=1` | Guest, `uml_threads=4` |
| --- | --- | --- | --- |
| pinned memory, to the GPU and back, GB/s | 12.1 and 13.0 | 10.5 and 11.0 | 10.9 and 11.6 |
| ordinary memory, GB/s | 4.2 and 4.6 | 4.0 and 4.4 | 4.5 and 4.5 |
| pinned memory, the program sleeps until the event, GB/s | 12.0 and 12.9 | 2.7 and 2.7 | 2.7 and 2.7 |
| rounds with 1 thread | 172 | 59 | 57 |
| rounds with 4 threads | 180 | 50 | 66 |

Not shown: another model or driver version, two GPUs, hours of work, a released `runsc`,
graphics. T-310 has the slow rows of the table.
Measured on 2026-12-24 on a machine with no GPU: each step of the test but the
container, with a CUDA library that computes on the CPU and with `/dev/zero` under
the names of the devices.

An event of the driver that the kernel took before the program asked is kept for
the program now (`hostdev_irq()`). Read in the source of the driver. `cuda.py ...
blocking` passes on the T4; no test shows a lost event without it.

## Approach

1. Run `gpu-test.sh` in a gVisor sandbox for an hour. It needs a host where the released
   `runsc` starts, with a driver of its list (`runsc nvproxy list-supported-drivers`). Look at
   `docker run` with the GPU there.
2. Run it on another model, and on a host with two GPUs.

## Prove

```sh
kernels/linux/boot/gpu-test.sh uml-smp-linux passt-linux-amd64 ubuntu-vm-amd64.ext4.zst /tmp/gpu 60 | tail -n 1    # PASS
```

# T-154: uml-smp: a program that had threads gives no stub back to the pool

**Source:** The review of PR #71 (patch 0204), 2026-12-24
**Category:** measurement
**Milestone:** M1
**Priority:** P3
**Effort:** S
**Status:** open

## Problem

The stub pool (`linux-7.4/0020`) takes the stub of a program that ends, so that
the next fork needs no `clone()` and `execveat()` of the host. A stub with more
than one host thread (`linux-7.4/0067`) does not go to the pool. A program with
threads that starts and ends often (a compiler with threads, a Go tool) pays for
a new stub each time.

## Premise

Read in `stub_pool_put()`. Not measured: how much of the time of a real build
this is.

## Approach

1. Measure a build of a Go module and one of a Rust crate, and count the stubs
   that the pool refuses.
2. When it is more than 2 % of the time: end the further threads when the MM ends
   (a stub call `exit()` for each slot but the first), and pool the stub.

## Prove

```sh
kernels/linux/boot/check.sh uml-smp linux /tmp/w zig && grep fork_4t /tmp/w/uml-smp/bench.txt
```

# T-155: hostdev=: an ioctl() that waits takes a CPU of the guest

**Source:** The review of PR #71 (patch 0203), 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P3
**Effort:** M
**Status:** done

## Problem

The stub makes the `ioctl()` of a host device with all its signals blocked, and
the thread of the UML CPU sleeps until it is done. An `ioctl()` that waits for
something (`KVM_RUN`, a read of an event) holds that CPU, a signal does not end
it, and each TLB flush of the program spins until it ends. An `ioctl()` that makes
a file descriptor fails: the file would be in the stub only. `kernels/README.md`
says so.

## Premise

Shown on 2026-12-25 with a terminal of the host whose writer is stuck (`waitdev.py`):
`ioctl(TCXONC)` waits for that writer. With the kernel before the repair, a guest with one
CPU hangs, and one with two CPUs says `rcu_sched self-detected stall on CPU`.

## Approach

`linux-7.4/0186`: the stub makes the call as guest code, so the kick ends it, and the task
sleeps while it waits. Measured with 1, 2 and 4 CPUs: `kill -9` ends the program after 5 to
28 ms, a signal with a handler after 5 to 8 ms, and a sleep beside the call is at most 9 ms late.
Another thread that maps memory waits 24 to 91 ms at most.
A signal that comes before the host has made the call gives no EINTR: 0 of some 150000 short calls
beside a timer of 1 ms (`hostdevsig`), about 300 of 100000 with the first form of the patch.
`linux-7.4/0187`: such a device (`/dev/pts/N`) made the guest panic at its start.

An `ioctl()` that makes a file descriptor still fails with `EOPNOTSUPP`. No user of a GPU has
asked for one: `kernels/README.md` names it as a limit.

## Prove

```sh
kernels/linux/boot/check.sh uml-smp linux /tmp/w zig | grep 'hostdev-wait: pass'
```

## Done

2026-12-25. The whole boot check of `uml-smp` passes with both patches on a clean tree, and `gpu-test.sh`
as a whole passes with them on a Tesla T4, the last form of `0186` without that run. `hostdev-wait` and `hostdevsig` are red without
the patches.

# T-310: hostdev=: a program that sleeps until the GPU is ready copies slowly

**Source:** The speed test of T-153, 2026-12-25
**Category:** measurement
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** open

## Problem

With `CU_CTX_SCHED_BLOCKING_SYNC` a program sleeps in `poll()` until the GPU has an event. Copies
of pinned memory then run at a fifth of the speed of the host. Many short calls are slow, too:
the rounds of `cuda.py` in the table of T-153.

## Premise

Measured: 5 rounds in turn on a quiet machine (T-153). Read in `hostdev_tick()`
(`linux-7.4/0068`): nothing wakes the guest when the device has an event. It asks the host once
in each tick of 4 ms. A copy in several parts waits for a tick at each part. Not
measured: how many parts a copy has, and where the time of the rounds goes.

## Approach

1. Put the device into the epoll set of the UML interrupts (SIGIO), so that an event wakes the
   waiting program at once. Keep the tick as a fallback for a driver with no wake-up.
2. Count the calls of one round of `cuda.py` (`hostdev_trace=1`) and their time, on the host with
   `strace -c`.

## Prove

```sh
cuda.py 10 4 16 blocking    # in the guest: pinned memory at 80 % of the speed of the host or more
```

# T-156: The usual UML kernels lack options that a distribution uses

**Source:** PR #71 (its kernel has the whole `vm.config`), and the review of it, 2026-12-24
**Category:** feature
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

Only `uml-inproc` has `vm.config`. With `uml` and `uml-smp` a guest has no
`ipset`, no routing by rules, no LVM, no FAT and few parts of `tc`.

## Premise

Measured on a GitHub runner, 2026-12-24 (run 51544263977, `ncpus=2`, 10 boots
each): with the whole `vm.config` `uml-smp` grows from 16.1 to 43.4 MB, the start of
`/init` goes from about 295 to 415 ms, and an idle guest of 1 GiB has 24 MB less.

## Approach

`linux-7.4/0075`: half of the time to `/init` was `nbd_init()` (150 ms for 16 devices,
run 51546881262). UML had no interrupt of a CPU for itself, so each `irq_work`, and
with it each grace period of SRCU, waited for the next tick of the timer.

`uml-distro.config`: the part of `vm.config` that costs little. Limits: 40 ms to `/init`, 8 MB of
guest memory, 8 MB of binary. `kernels/README.md` lists what is left out.

## Prove

```sh
kernels/linux/build.sh uml-smp all && kernels/linux/boot/check.sh uml-smp linux /tmp/w zig
```

## Done

2026-12-25. `kernels/linux/fragments/uml-distro.config` is in the fragments of `uml`,
`uml-smp` and `uml-smp-bbr3`. `podos-20261225-013ed82` (run
51774233266, commit `013ed82e`) built the three kernels, and each
boot check says `every check of /checks passed`. The three limits of `## Approach` (time to
`/init`, guest memory, size of the binary) were not measured again for this close.

# T-157: The released reader of podcrates reads no manifest of podos-artifact-2

**Source:** The check of GitHub #26 for T-085, 2026-12-24
**Category:** defect
**Milestone:** M3
**Priority:** P1
**Effort:** S
**Status:** open

## Problem

`pod_release::manifest` of podcrates v0.96.0 takes only the schema
`podos-artifact-1`, so it refuses each manifest of the next release. It also
refuses two manifests of version 1 of `vm-20261218-b1258e1` already:
`uml-inproc-artifact.json` (the role `modules_builtin`) and
`ubuntu-vm-amd64-artifact.json` (the field `ext4`).

## Premise

Run on 2026-12-24: the reader takes each of the 33 manifests of
`podos-20261216-ad0aa94`, and refuses the two of the VM release and each kernel
manifest with `boot_requirements`. Read in the crate: `Role` has no
`modules_builtin`, `Declared` has no `kernel`, `library`, `build` or `vm_image`.
podvm skips a manifest that it cannot read, with no line that says so.

## Approach

1. Give podcrates (`PodUtils/podcrates#327`) the schema and the list of changes.
2. Run its new reader on each manifest of the next release before a consumer
   moves its pin.

## Prove

```sh
# a program that calls pod_release::manifest::read() on each *-artifact.json
# of a podos-* and a vm-* release: 0 refused
```

# T-158: uml-inproc does not check that the host has FSGSBASE and XSAVE

**Source:** The CPU flags of `boot_requirements` (T-085), 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** partial

## Problem

`uml-inproc` uses `wrfsbase` (`arch/um/inproc/entry.S`), `xgetbv` (`cpu.c`) and
`xsave64` (`trap.c`) with no check. On a host CPU without them, or a host
kernel that does not turn on `FSGSBASE` (before Linux 5.9, or `nofsgsbase`),
it must end with SIGILL and no line that names the cause.

## Premise

Read, not run: no patch of the series reads `AT_HWCAP2` or tests a CPU flag;
only the help of `CONFIG_UML_INPROC` names the need. The released program
has 6 `wrfsbase` instructions, `uml` and `uml-smp` have none. The manifest gives
the flags as `cpu_flags`.

## Approach

1. In `os_early_checks()`, test `HWCAP2_FSGSBASE` of `AT_HWCAP2` and the bit
   OSXSAVE of `cpuid`. Without one, print one line and exit with a fixed code.
2. Do the same there for syscall user dispatch, which now ends the machine
   with SIGKILL.

## Prove

```sh
kernels/linux/boot/hostcpu.sh linux /tmp/w zig   # a kernel of uml-inproc: 4 lines with "pass"
```

## Correction

2026-12-25. Both steps are in `linux-7.4/0131`, which `uml-inproc` has and
`podos-20261225-013ed82` released. `need_cpu()` tests OSXSAVE and `HWCAP2_FSGSBASE`, and the
kernel prints one `um: host:` line. The boot check of the release proves the refusal of syscall
user dispatch: `refused: memfd wx threads processes sud waitid: one line, exit 14 or 15 for
each`. Not proved: the refusal for FSGSBASE and for XSAVE, which no run has shown. To prove
it, boot the released `uml-inproc-linux` in a QEMU guest with `-cpu max,-fsgsbase` and again
with `-cpu max,-xsave`: each time one line that names the feature, the exit code of a refusal
(`kernels/HOSTS.md`), no SIGILL.

## Done

2026-12-25. `linux-7.4/0131` (T-121) has the tests; each ends with exit code 14 and
one line. `hostcpu.sh` boots `native-x86_64` in QEMU (TCG) with one feature off and
starts the kernel in it. The job `guard` of `kernels.yml` runs it.

| Machine | `vm-20261218-b1258e1` | `podos-20261225-013ed82` |
| --- | --- | --- |
| `-cpu max` | boots, 0 | boots, 0 |
| `-cpu max,-fsgsbase`, or the word `nofsgsbase` | SIGILL | 14, `um: host: cpu: the FSGSBASE instructions` |
| `-cpu max,-xsave` | SIGILL | 14, `um: host: cpu: XSAVE` |

Syscall user dispatch: the line `dispatch` of `hostrows.txt`.

# T-159: No boot check proves the mode pvm-guest, and a runner can skip gVisor

**Source:** `ncpus_verified` of `boot_requirements` (T-085), 2026-12-24
**Category:** feature
**Milestone:** M3
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

`ncpus_verified` is empty for `pvm-guest`, the default mode of the target
`pvm-guest`: no boot check runs a PVM guest. `gvisor` is `null` when a runner
cannot start the sandbox, and the build then says so in one line and goes on.

## Premise

Read: no workflow loads `kvm_pvm` on a host and boots a PVM guest on it.
Since 2026-12-24 `kernels.yml` opens `/dev/kvm`, and `boot/record.sh` boots
`native-x86_64` and `pvm-guest` with KVM.

## Approach

1. Done: the job `pvm-nested` of `kernels.yml` boots `pvm-host` in QEMU, loads
   `kvm_pvm`, and boots `pvm-guest` in it. `bootreq.py --boot` then adds the boot to
   the manifest of `pvm-guest`. The job runs only when the run has both targets, so a
   release has the value when `HOLD` of `pvm-host` is gone (T-116).
2. Done: `UML_GVISOR: require` in the `linux` job of `kernels.yml`. There is no
   target `uml-gpu`: `uml` and `uml-smp` run in the sandbox (T-152).

## Prove

```sh
gh workflow run kernels.yml -f targets="pvm-host pvm-guest"   # pvm-nested: "bootreq.py: boot pvm-guest 2"
```

## Done

2026-12-25. Run 51818199202: the manifest of `pvm-guest` has `ncpus_verified` `[2]` for
the mode `pvm-guest`, and its `SHA256SUMS` holds.

# T-160: The kernel uml accepts seccomp=on, and its guest then loses a process at a SIGBUS

**Source:** `boot/record.sh` on Linux 7.4 (T-085), run 51548548171, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

`uml` with `seccomp=on` boots and fails the check `sigbus`: `Unexpectedly lost MM
child! Affected tasks will segfault`, `wait_stub_done_seccomp : failed to wait for
stub`, `the child died by signal 11`. Nothing tells the user that this mode is
not one of `uml`.

## Premise

Read, not run for `uml-smp`: `uml.env` does not list the patches of seccomp mode (0015 to 0017, 0019, 0020,
0022, 0023, 0033, 0035, 0037, 0039, 0042, 0055), and `uml-smp.env` does not list
those of ptrace mode (0025, 0026, 0041). So the ptrace mode of `uml-smp` has no
filter in its stub, and the stub keeps the memory file open. The boot check of
`uml-smp` runs few boots with `seccomp=off`.

## Approach

1. Give all UML targets with stubs one series, with each patch right in both
   modes. Then `uml-smp` with `ncpus=1` replaces `uml`, or `uml` has both modes.
2. If that is not possible, each kernel refuses the mode that it does not carry,
   with one line and an exit code.
3. Change `modes_of()` of `kernels/linux/bootreq.py` to the result.

## Prove

```sh
kernels/linux/build.sh uml-smp all   # the whole boot check in both modes, ptrace mode first
```

## Done

2026-12-26, step 1. `uml-smp` has both modes, and the target `uml` is gone.

* `linux-7.4/0160` to `0163`: in ptrace mode the stub keeps no memory FD and has a filter, the
  guest reads the host clock, and `seccomp=never` refuses each other mode.
  A host that refuses the filter: ptrace mode goes on without it and says so in the kernel
  log, and `seccomp=never` ends with 14. `close_range()` is not needed.
* The series was slower than `uml` at first: 2 to 9 % for a system call. `0171` (`current`
  with no call), `0172` (no lock when nothing is to be synced), `0173` (no filling after a
  flush) and `0174` (the FP registers stay in the stub) turned that round.
* Instructions of the host with all its processes, `uml` to `uml-smp` in ptrace mode (QEMU
  `-icount`): a system call 37,500 to 28,100, `fork()` and wait 1.88 to 1.80 million, fork and
  exec 3.23 to 3.14 million, with `vfork()` 1.51 to 1.47 million.
* Wall clock on a quiet host (Xeon 8573C, one CPU, 10 boots each in turns, the 10th
  percentile of short batches) against the released `uml`: system calls 12 to 21 % faster,
  a pipe between two programs 19 %, the first write to memory 67 %, `mprotect()` 5 to 9 %.
  `fork()`, fork and exec, and `vfork()` and exec: 0.5 to 2.1 % slower, inside the spread of
  the boots. Page faults on single pages with huge pages off: 4 % slower. The guest reads the
  clock in 26 ns, as with `uml`.
* The part `flood` of `ubdsync` failed one time in ptrace mode, on a host with a load of 11: a
  read waited 1899 ms (the limit is 1000). On a quiet host: 11 to 53 ms, and 12 to 43 ms with
  `uml`. With ten busy programs beside it: 84 to 297 ms, and 75 to 486 ms. Taken for load.
* `0174` can leave old numbers in the registers of a program when a place is forgotten. The
  check `fpregs` fails without each of the four resets, and when the code of the stub uses an
  FP register.

Ptrace mode of `uml-smp` on hosts that refuse something, each cell from a run:

| The host refuses | `uml` of `podos-20261225-013ed82` | `seccomp=off`, or no word | `seccomp=never` |
| --- | --- | --- | --- |
| `close_range()` | exit code 14 | starts, with all protection | starts, with all protection |
| one more seccomp filter | exit code 14 | starts, and the kernel log says that the filter is missing | exit code 14 |
| the same, and ends the program for the call | exit code 14 | as above | exit code 14 |
| `close_range()`, and ends the program for it | exit code 14 | exit code 14 | exit code 14 |

T-201, step 1: a kernel for both modes cannot take the mode from its name. With no word it
starts in ptrace mode, the safe one.

# T-161: uml-smp on Linux 7.4: one of 50 power-offs by SIGTERM does not end

**Source:** `kernels.yml` run 51548548171, job `linux (uml-smp)`, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

On a runner of GitHub (`ncpus=2 seccomp=on`) the check of T-113 gave `25 SIGINT:
ok`, `24 SIGTERM: ok` and `1 SIGTERM: did not end in 30 s`. The other 49 kept the
last write. `uml` passed 50 of 50 in the same run. A release build stops at it by
chance.

## Premise

Not known: whether the guest stands still, or is slow. The log of the run does
not have the console of the boot that failed: `power_off_boots()` keeps it in the
work directory only.

## Approach

1. Print the last lines of the console, and the state and the stack of the
   threads of the kernel, for a boot that does not end.
2. Repeat the check some hundred times on a normal Linux host with 4 CPUs, and
   find the cause.

## Prove

```sh
UML_POWEROFFS=500 kernels/linux/build.sh uml-smp boot   # each power-off ends
```

## Done

2026-12-24, branch `wip/perf`, patch `linux-7.4/0120` (`uml-smp`,
`uml-smp-bbr3`). The cause, from a boot that did not end (1 of 300 power-offs on
a host with 4 busy CPUs; `boot/umlstack.py` and `gdb`):

* `machine_power_off()` on CPU 0 killed the stub of each process while CPU 1 ran
  init. Init got a SIGSEGV, and CPU 1 panicked ("Attempted to kill init!").
* The panic stopped CPU 0 in `os_exit()`, in a write to stderr with the lock of
  that stream held. CPU 1 then waited for the lock in `fflush(NULL)`.
* When CPU 0 does not hold the lock, UML ends with SIGABRT and not with 0.

`0120`: the CPU that exits stops the others first and waits for them. The check
`exit_boots` (`boot/slowerr.py`) makes the case certain: init makes system calls
on the other CPU, and nobody reads stderr for 3 s. The kernel of run 51596361011
ends 0 of 6 such boots with 0, the new one 12 of 12, and 4 of 4 with `ncpus=4`.
Then 3000 of 3000 power-offs of a busy guest ended (8 at once). The check of
T-113 now prints the console, the threads and their stacks for a boot that does
not end.

# T-162: uml-inproc: the guard cannot tell which of the forked programs has taken the shared memory

**Source:** `check-guard.sh`, 2026-12-24 (GitHub #78, limit 4)
**Category:** defect
**Milestone:** M2
**Priority:** P3
**Effort:** M
**Status:** done

## Problem

A child writes to memory that a fork left shared, and the host gets short. The
guard ends one of the programs that forked, by their size. An idle program that
has forked and is larger goes first.

## Premise

The numbers of each process have the shared memory in them before the child
writes. So no program shows growth. `um_pick()` leaves out only the programs
that never forked. In the first form of the test `forkidle` the idle program was
itself a child without an `exec`, and it was ended.

## Approach

1. Keep for each large forked program the share that the last exact look found
   (`Pss_Anon`), and move it with the mark.
2. Choose by the growth of that share.

Done in part: a crowd of forked programs that are smaller than 16 MiB each is
judged by its session, before the largest program of all is taken. Three of 20
fork bombs had ended the idle program (run 51726073180).

## Prove

```sh
kernels/linux/boot/check-guard.sh IMAGE .work ZIG forkidle forkidle2 rpools rold rstale rstaleidle rmix
```

## Done

2026-12-25. The share of each program does not do it: half of what a parent has
goes to its child at the fork, and comes back when the child ends. The sum of the
shares of a whole family of forks grows only by a write. Patch `linux-7.4/inproc/0163`
gives each family a number, remembers the sum of each at the mark, and ends the
youngest large program of the family that has grown. The test `forkidle2` has an idle
child without an `exec` that is larger: it was ended without the patch.

The second reading found three more ways to end the wrong program, each with a test that
is red without its repair: several families that grew together (`rpools`), marks from
long ago (`rold`), and large programs reckoned from a part (`rstale`).

# T-163: uml-inproc: the memory guard ends programs of a crowd that does not grow

**Source:** GitHub #78, limit 6
**Category:** defect
**Milestone:** M2
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

The guard reads the shares of some forked programs and reckons the others from
them. When members of the sample end, the sum of the crowd moves, although no
program grew. The guard then ends a program without need.

## Premise

Shown on 2026-12-24 on a quiet runner: in `sample`, 100 children of a parent come
and go, 20 in a second, while others take the memory of the host. The released
kernel `ee8373f5` ended children in 5 of 20 runs on one runner (run 51656203900)
and in 0 of 20 on another. A test build with only the cgroup limits and the count
of swap did it in 9 of 25 runs. The first form of the test did not see such an
end: it looked only at the programs of its script, and not at their children.

The guard asked 8 to 64 of the 100 large ones. The error of the sum was larger
than the growth for which it ends a program.

## Approach

Done in patch `linux-7.4/inproc/0115`:

1. As many are asked as fit into 50 ms, at most 1024.
2. The guard reckons the error of the sum and of the mark from the programs that
   were asked. Growth must be larger than four times that error. The sum of the
   private memory (`statm`), which has no such error, shows growth too.

Left: in a crowd that is too large for 50 ms, writes to memory that a fork left
shared are seen later than before.

Result: 40 of 40 runs of `sample` ended nobody (runs 51643425160 and 51656203900).

Result (2026-12-25), for what was left: 1500 children write 2 MiB each to memory that a
fork left shared (test `herd`). The guard cannot ask all of them in 50 ms. It saw
the growth in time, but ended an idle program of 700 MiB that had forked too, in each
run. Now large programs are judged by the sum of their family, and when no family has
grown only the small ones are left (`linux-7.4/inproc/0163`). The crowd goes, and the
host keeps 500 to 556 MiB of its reserve of 750.

## Prove

```sh
for i in $(seq 20); do kernels/linux/boot/check-guard.sh IMAGE .work ZIG sample; done   # no program is ended
kernels/linux/boot/check-guard.sh IMAGE .work ZIG herd   # the idle program stays
```

## Done

2026-12-25. Patch `linux-7.4/inproc/0115`, released in `vm-20261225-dac5838` and
`podos-20261225-013ed82` (run
51774233266, commit `013ed82e`). The test `sample`, 20 rounds in each of the runs 51643425160 and
51656203900: `guard ok sample: ended nobody` in 40 of 40 rounds of the new kernel. In run
51656203900 the released kernel of that time failed 5 of 20 rounds (`the guest ended 1
programs` to `9 programs`). The job `kernels / guard` of the release run passed `sample` and
`sample2`. The limit of the last paragraph of `## Approach` stays.

# T-167: uml-inproc: mremap() that grows and moves a file mapping leaks pages

**Source:** Kernel logs of hosted machines, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

The guest kernel writes `BUG: Bad rss-counter state ... type:MM_FILEPAGES
val:N` (N from 1 to 15) at the end of programs, and `BUG: Bad page cache in
process rm` when a file is deleted. One machine had 15 of the first line with
a sum of 176, and 176 of the second. Each such page counts as mapped until the
machine ends, and its memory does not come back.

## Premise

Shown with a program of 40 lines on `uml-inproc`: map 11 pages of a file with
`MAP_SHARED`, grow the mapping to 40 pages with `mremap()` so that it moves,
end, delete the file. Each run gives `val:9` and 9 lines for `rm`. A mapping
that grows in place gives none.

`copy_vma_and_data()` called `um_vma_map()` for the new part before
`move_page_tables()`. For page cache this maps the first page of the part and
the pages around it (fault-around, 64 KiB), also those below the part. The
move then wrote over these entries. Both entries name the same page of the
file, so the program reads the right contents.

`uml` and `uml-smp` have no such call. The check `growmap` passes there on
Linux 7.4.

## Approach

1. Patch `inproc/0121`: call `um_vma_map()` after the entries have moved.
2. The check `growmap` in the boot check (`boot/filemap.c`).
3. Done: `inproc/0153`. When `move_page_tables()` finds no memory for a page table, generic
   code moves the entries back. The private memory at the host moves back too now. Before,
   the program lost all of it, and the call only said ENOMEM.
4. The check `moveback` (`boot/moveback.c`).

## Prove

```sh
kernels/linux/build.sh uml-inproc boot   # growmap: 0 lines about leaked pages
                                         # moveback: no page is lost
```

## Correction

2026-12-25. `growmap` passes on 7.4 (run 51637018433).

## Done

2026-12-25. Steps 1 and 2 are in `vm-20261225-dac5838`. Step 3, `moveback` with 1 and 2 guest CPUs: `mremap()` of
1 GiB in a cgroup with a limit of 1 MiB fails. Without `inproc/0153` 512 of 512 private
pages of the program are lost, with it 0.

# T-168: uml-inproc: a huge page stays mapped at the host after it was freed

**Source:** The search for the cause of T-167, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P0
**Effort:** S
**Status:** done

## Problem

A program with a shared mapping of memory in huge pages (memfd, shared
anonymous memory, a file after `MADV_COLLAPSE`) can see memory of somebody
else through the mapping, and write to it.

## Premise

Shown: threads read a mapping of a memfd, others punch a hole of 2 MiB, write
it again and compare. The released kernel on 4 CPUs had a stale mapping in 14
of 2364 rounds. With no huge pages in shared memory (`shmem_enabled` at
`deny`) it had none in 681 rounds. A file on ext4 with `MADV_COLLAPSE` had 1
in 1048 rounds.

`um_tlb_sync()` read the PMD and took `_PAGE_NEEDSYNC` out of the entry later,
with no comparison and with host calls between the two. The mark of another
CPU that had taken the page away meanwhile was lost, and its flush unmapped
nothing.

## Approach

1. Patch `inproc/0122`: take the mark out of the value that was read only
   (compare and exchange), and before the host call.
2. The same patch closes four gaps of the same class that were found by
   reading. No test shows them.
3. The check `hugezap` in the boot check (`boot/filemap.c`).

## Prove

```sh
kernels/linux/build.sh uml-inproc boot   # hugezap: freed memory was still mapped in 0
```

## Done

2026-12-25. `inproc/0122` and `0123` on 7.4: `hugezap` had 44,249 rounds, and
freed memory was still mapped in 0 (run 51637018433). T-169 has one more way to the
same fault, which needs `linux-7.4/0100`.

# T-169: UML page-table synchronization updates

**Source:** A review of UML page-table synchronization for `uml-inproc`, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P0
**Effort:** L
**Status:** done

## Problem

The `arch/um` host-mapping sync uses marks in guest page tables. A new page
table at the PMD, PUD or P4D level must propagate the mark of its entry to the
new table; a full-MM flush must mark all user addresses; and the fault path
must read the PMD under its lock. Without these updates, a marked range can
miss its host-mapping sync.

By reading only, the code is mainline Linux `arch/um`, not a podos change.
Upstream Linux builds with `CONFIG_PT_RECLAIM=y` have the same logic. An
upstream build was not tested. The released Linux 7.3.7 kernels predate these
updates.

## Premise

The review found the upper-level marks and the full-MM flush range in
addition to the PMD mark. Patch `0100` covers the PMD level; `0101` to `0103`
cover the upper levels, the flush range and the PMD lock. The boot checks are
`refill`, `upper` and `low` (`kernels/linux/boot/refill.c`,
`refill_upper.c`).

## Approach

1. Patch `linux-7.4/0100`: `pmd_populate()` passes the mark of its PMD to the
   empty entries of the new table; `um_tlb_sync()` takes the mark of an upper
   entry for its whole range.
2. Patch `0101`: `pud_populate()` and `p4d_populate()` pass the mark of the
   old entry to the new table.
3. Patch `0102`: `flush_tlb_mm()` marks all user addresses.
4. Patch `0103`: the fault handler reads the PMD under its lock; a build guard
   refuses unexpected page-table moves.
5. The checks `refill`, `upper 5` and `low 5` run in the UML boot check.

## Prove

```sh
kernels/linux/build.sh uml boot   # refill, upper and low: 0 bad rounds
```

## Correction

2026-12-24. Shown on a lease with a UML build of Linux 7.4 and the patches:
with `0101` disabled and `0102` reversed, the boot check failed in `upper`
(1 round, 1 bad round at the 1 GiB boundary) and printed `PODOS-BOOT-FAIL`.
With `0100` to `0103` it passed (`upper`: 20 rounds, 0 bad; `low`: 1144
rounds, 0 bad; `PODOS-BOOT-OK`). `low` passes with `0102` reversed on this
configuration because `tlb_end_vma()` marks the range of the removed VMA
before `tlb_finish_mmu()`; `0102` stays as a guard for a full flush of a
detached address.

2026-12-24, `uml-inproc`. It has its own sync, flush and fault code, so `0102` and
`0103` change nothing in it, and it has no `CONFIG_PT_RECLAIM`. It needs `0100`:
a huge page of a memfd is freed while no guest CPU runs its program, and
`process_vm_readv()` of another program puts a page table there before the
unmap. The new check `remote` (`boot/filemap.c`) shows it. The program saw the
freed memory in 10 of 10 rounds on `vm-20261218-b1258e1`, and in 10 of 10 on a
kernel of 7.3.7 with all of `inproc/` but without `0100`. A huge page of a file
on ext4 has the same fault: 10 of 10 on that kernel, with `MADV_COLLAPSE` and a
hole in the file. So `shmem_enabled=deny` is a stopgap with a limit. Guests with
`transparent_hugepage/enabled=never` had 4 to 123 MB of `FileHugePages` from
readahead in normal use, and `thp_file_mapped` was above 0 on two of three. The
other two steps are rare: a hole or a truncate of a mapped file, and an access
from outside (`process_vm_readv()`, a debugger) before the program runs again.
On 7.4 without the part of `0100` in `pmd_populate()` the program saw freed memory
in 10 of 10 rounds with a memfd and in 10 of 10 with a file. With it: 0 and 0, on
the same machine and in run 51637018433.
`upper` passes there
without `0101` (471 rounds), and `low` without `0102`. `upper` now runs with no
huge pages in shared memory: with `shmem_enabled=always`, as in `uml-inproc`, a
read behind the end of a small file gives 0 and not SIGBUS.

## Done

2026-12-24. Merged in `747dc03`. Patches `linux-7.4/0100` to `0103` are on
`main`, with the checks `refill`, `upper` and `low`. Run 51596361011 passed for
`uml`, `uml-smp` and `uml-smp-bbr3`. Bench `fork_exec` in that run against run
51557617841 (4 host CPUs): `uml` 1.75 ms against 1.64 ms, `uml-smp` 0.417 ms
against 0.367 ms, `uml-smp-bbr3` 0.374 ms against 0.394 ms. The other
operations of the first two were also slower in that run; this comparison does
not isolate a regression.

# T-170: uml-inproc: no state can be saved after the disk has grown

**Source:** `vm/state/check.sh` with `uml-inproc` on Linux 7.4, run 51650348176, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

After the disk of a running machine has grown, `vm-state save` ends with `no guest
runs with this map of changed parts`, until the next start of the machine.

## Premise

The line of `ubd.dirty=` names a host process. The kernel writes the line again when
the disk grows (patch `0086`), with `os_getpid()`. In `uml-inproc` that is the
host process of the program that wrote to `rescan`. Shown with `boot/grow.sh`: the
line named process 3724 at boot and 3854 after the growth. When that program had
ended, the process was gone. No released kernel has `0086`.

## Approach

1. Patch `inproc/0125`: the line names the process that made the map.
2. `boot/grow.sh` compares the process and the place in both lines.

## Prove

```sh
kernels/linux/build.sh uml-inproc boot   # growth
vm/state/check.sh KERNEL PASST IMAGE VM-STATE WORKDIR   # the save after one with --still 0
```

## Done

2026-12-25. Patch `inproc/0125`. `grow.sh` is red on the kernel without it and
green with it, and `vm/state/check.sh` passes (run 51655717460).

# T-171: The heap and .bss have exec permission in each UML kernel

**Source:** The check `nxjump limit` for `uml-inproc`, 2026-12-25
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

A program can run the bytes in its heap and its `.bss`. A native x86_64 kernel
gives SIGSEGV.

## Premise

`/proc/self/maps` in a guest shows `rwxp` for both, and a jump into the heap ran
(measured on `uml-inproc`, 2026-12-25). `arch/x86/um/asm/vm-flags.h` defines
`VMA_DATA_DEFAULT_FLAGS` for 32 bits only, so x86_64 gets the default of
`linux/mm.h`, which has exec. The file is the same for all UML targets. Not
measured on `uml` and `uml-smp`.

## Approach

1. Patch `linux-7.4/0150`, for each UML target: `VMA_DATA_FLAGS_TSK_EXEC`, as x86. A
   program with the personality `READ_IMPLIES_EXEC` keeps the old form.
2. The check `nxjump limit` in the list of each UML target.
3. A run of `uml`, `uml-smp` and `uml-smp-bbr3` with it.

## Prove

```sh
kernels/linux/build.sh uml-smp boot   # nxjump limit
```

## Done

2026-12-25. Steps 1 to 3. `linux-7.4/0150` is in each UML target. In `podos-20261225-013ed82` (run
51774233266, commit `013ed82e`)
the boot checks of `uml`, `uml-smp`, `uml-smp-bbr3` and `uml-inproc` say `nxjump limit: a jump
to a page without exec permission gives SIGSEGV`.

# T-172: uml-inproc: the waits with no bound, and what ends each

**Source:** The independent review of the 7.4 series, 2026-12-25
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** done

## Problem

A guest CPU that waits for ever with interrupts off stops the machine.

## Premise

By reading `arch/um/inproc/` with the patches up to `0131`. "13" is the watcher of
`inproc/0126`: a CPU that spins ends the guest after 60 s with exit code 13 and the
name of the function. It does not end a guest that the host holds up.

| Wait | For | What ends it |
| --- | --- | --- |
| `um_claim()` | a thread of a host process | some ms, then the CPU goes to the first process and waits there with interrupts on (`inproc/0151`, T-099). An `exec` waits for a visit in its new process, which is short |
| `um_hp_new()` | the zygote | an `exec` has waited before, asleep, and can fail (`inproc/0152`). From `um_mm_lost()`: 15 when the host makes no process, else 13 |
| `seg_lock()` | another CPU in one host call | the host call; 13 |
| `list_lock()` (`um_list_lock`) | another CPU that takes a host process from a list or puts one back | a few instructions with interrupts off; 13 when that CPU is gone |
| `um_gs_begin()` | another thread of the program that maps one page | one host call; 13 |
| a fault in a part of a program file | reclaim, for the lock of the page table | one page of reclaim, with interrupts on (`inproc/0145`) |
| `mmap(MAP_FIXED)` over more than 4 MiB in use | the host | in pieces since `inproc/0149`; a loader still does it in one call |
| `um_tlb_sync()` | the lock of the address space at the host | the call of the other CPU, which is short since `inproc/0130` |
| `um_hp_fork()`, a list of more than some 230 ranges | the child to read it | interrupts are on; the reaper marks a child that has ended |
| `um_hp_fork()`, the `clone()` | the host copies the page tables | one call that cannot be cut: about 10 ms for each GiB that is in use |
| `mprotect()`, `mremap()` of private memory | the host | one call each; no page is made or freed |
| `um_image_punch()` | the lock of the memory file | one call for one program file, with interrupts on |
| free page reporting | the same lock | at most one block of 4 MiB for each call |
| `um_hprintf()` | who reads stderr | 20 times 200 ms, then the lines are lost |
| `um_hp_recycle()`, the threads of the timer, the reaper and the I/O | other host threads | no guest CPU waits there |
| `um_vcpu_thread()`, `smp_prepare_cpus()` | the start of a CPU | at the boot only |
| the idle CPU | a request | the timer; 13 when a request waits |

## Approach

1. Done: `inproc/0130` for `MAP_POPULATE`, `mlock()`, `madvise()` and `munmap()`.
2. The disk write of a guest CPU, the console and hostfs: T-207 and its patches.
3. Done: `inproc/0150` to `0152`, no wait for a thread or a process that the host refuses (T-099).

## Prove

```sh
kernels/linux/build.sh uml-inproc boot   # bigrange, standstill, turns, helddisk
```

## Done

2026-12-25. Steps 1 and 2 are in `vm-20261225-dac5838`. Step 3: the check `turns` (T-099).
Calls on hostfs that a guest CPU still makes itself are T-222.

# T-175: uml-inproc: the speed of the memory guard on an aged guest, and what each program costs the host

**Source:** The records of the author of the series, read on 2026-12-24. No issue
has these points.
**Category:** research
**Milestone:** M2
**Priority:** P3
**Effort:** M
**Status:** partial

## Problem

These limits of `um-memory` were measured on other hosts, before the change for
GitHub #78:

1. The first giving back on a guest that has worked for hours: about 300 MiB/s.
   A program outside that takes memory faster empties the host.
2. One `smaps_rollup` of one program: 20 to 50 ms for each GiB. A host thread
   reads it now, and the guard looks at the host meanwhile. After 2 s with no
   answer the guard goes on without it, and says so (test `stucklook`).
3. Page tables of the host: programs keep the memory of the guest mapped. 2 GiB
   of page tables came in 209 s.
4. Writable and executable memory that is mapped two times counts two times.
5. A program under a small memory limit, with huge pages set to `always`, is
   ended at its limit for memory that it does not use.
6. Not fully explained, and not a fault of the guard: with the series before
   `inproc-5` a guest stood still in 10 of 40 fork bombs (runs 51726073180 and
   51734042724, kernel of b62f87e). In the first four, all host threads slept in
   a futex. The threads of both guest CPUs were in `um_park_loop()`: a
   CPU was given to a host process and did not come back. The five threads of the
   guard had no question to answer, so no read of `smaps_rollup` was the cause.
   On top of `inproc-5` it came in 0 of 40. Which patch cures it was not tested.

## Premise

Measured in passing on a runner of GitHub with 4 CPUs, 2026-12-24:

| Point | Result | Test |
| --- | --- | --- |
| 1 | 1119 MiB/s over a second after 45 s of small files on an ext4; 3400 MiB/s with a clean cache | `aged`, `fast` |
| 2 | 7.4 ms for 2600 MiB in a parent and its child, 17.6 ms for 2273 MiB in 100 children | `forkidle`, `sample` |

Points 4 and 5, 2026-12-25, on `uml-inproc` with the tests `twice` and `sparse`:

| Point | Result |
| --- | --- |
| 4 | Not so: a guest of 1 GiB has 600 MiB of shared memory at two addresses, to write and to execute, and its state is `ok`. The memory counts one time |
| 5 | By default a program that writes one byte in each 2 MiB of a GiB has 34 MiB, under a limit of 64. With huge pages set to `always` it is ended, and on `uml-smp` too: Linux does that (T-260) |

A guest of 45 s is not one that has worked for hours. `guard-host.py` prints the
most page tables of each test (`page-tables=`).

Six hours of small files on an ext4, then 3300 MiB taken outside at 400 MiB/s, on `uml-inproc`,
2026-12-26: nobody was ended, the host was never dry and kept 999 MiB at
the least, and the page tables of the host were 37 MiB at the most. So points 1 and 3 are not seen
there. The test was red for one reason: a round of the guest took 1392 ms, and 1000 are allowed.
The log is not kept, so the cause is not known. The test is `aged` with these lines in
`guard-tests.txt` (36 times the two lines with `work`), and `GUARD_TIMEOUT=22500`:

```text
= aged6 6000 5200 4096 nobody 100 most=1000 ext4
files 60000 24 21600
work 590
numbers
sleep 15
host take 3300 400
sleep 18
```

## Approach

1. Run `aged6` again and keep its log: which round took 1392 ms, one beside the work or one
   while the memory went back?
2. For 2: read the shares of a large program in parts. `/proc/PID/pagemap` can be
   read in parts, and bit 56 says that no other process has the page. Measure its
   cost first.
3. For 3: a limit for the page tables. The guard drops the mapping of the memory
   file in programs that sleep, as `um_trim_first()` does for the first process.
4. For 4 and 5: done.

## Prove

```sh
kernels/linux/boot/check-guard.sh IMAGE .work ZIG aged   # and aged6 of the premise: longest-round= at most 1000
```

# T-176: A full guest of the other kernels can end a program while memory is free in the lists of its CPUs

**Source:** The work on T-098, 2026-12-24
**Category:** defect
**Milestone:** M2
**Priority:** P3
**Effort:** S
**Status:** done

## Problem

Linux lets the lists of the CPUs hold up to an eighth of all memory. When reclaim
gives nothing, it ends a program and does not empty these lists. A small guest
with no swap that is full of tmpfs files can lose a program while tens of MiB are
free.

## Premise

Shown on `uml-inproc` only (T-098). By reading, `mm/page_alloc.c` of Linux 7.4 does
the same in each kernel: `__alloc_pages_direct_reclaim()` calls
`drain_all_pages()` only after progress. The guard of `uml-inproc` is not in the
other kernels.

## Approach

1. Run the steps of `refill` (`kernels/linux/boot/guard.c`) in `uml-smp` with
   `mem=1G` and 4 CPUs.
2. When it fails: empty the lists one time in `__alloc_pages_may_oom()`, as a patch
   for all targets. Look first if a newer Linux has it.

## Prove

```sh
kernels/linux/boot/pcpfull.sh NAME IMAGE .work ZIG ncpus=4 seccomp=on   # uml-smp: 0 of 60 rounds had no memory
```

## Done

2026-12-25. The steps of `refill` do not show it on `uml-smp` (0 of 40), for they wait
2 s after each free, and the lists get empty by themselves meanwhile. When another CPU
wants the memory at once, Linux ended a program in 29 and 20 of 60 rounds, and init in a
third run (1 GiB, 4 CPUs). Patch `linux-7.4/0200`, for each target: 0 of 180 rounds. A guest
that is really full loses its largest program as before. Linux master of 2026-12-16 has
the same code as 7.4.

# T-177: uml-inproc: memory of the guest kernel that grows on a short host is not stopped

**Source:** The review of patch `0115`, 2026-12-25
**Category:** defect
**Milestone:** M2
**Priority:** P3
**Effort:** M
**Status:** done

## Problem

The guard ends programs for their private memory, and makes a tmpfs full for
files and shared memory. Buffers of pipes and sockets, and other memory of the
guest kernel, are in none of the two. A program that fills them empties the host.

## Premise

By reading only: `um_programs()` and `um_shm_check()` of
`arch/um/inproc/memory.c` count private memory and `NR_SHMEM`. `mem=` still limits
the sum.

## Approach

1. A test that fills pipes (`F_SETPIPE_SZ`) at 500 MiB/s on a short host.
2. Compare all that the guest has in use and cannot give back (`um_fixed()`) with its
   value at the mark. When that has grown and programs and files have not, stop
   those that take memory in the kernel.

## Prove

```sh
kernels/linux/boot/check-guard.sh IMAGE .work ZIG pipes socks pipesout   # the host keeps 100 MiB
```

## Done

2026-12-25. Shown, and worse than by reading. With pipes that nobody reads,
and with sockets, the host had nothing left for 6.6 and 4.8 s, and the guard ended an
idle program that was larger. The hog went on.

Patch `linux-7.4/inproc/0161` (`arch/um/inproc/held.c`): the guard keeps a mark for the
memory of the guest kernel. When that has grown, it looks through the open files of
all programs for who has it in pipes and sockets, and ends that one. The host keeps
547 to 677 MiB. Nobody is ended when only others take the memory (`pipesout`).

Left out: other memory of the kernel (page tables, inodes) belongs to no file. The
guard ends nobody for it.

# T-178: uml-inproc and uml-smp: a guest CPU makes the holes for free memory

**Source:** The review of patch `0115`, 2026-12-25
**Category:** defect
**Milestone:** M2
**Priority:** P2
**Effort:** M
**Status:** done

## Problem

Free page reporting calls `fallocate(FALLOC_FL_PUNCH_HOLE)` on the guest CPU that
runs its worker. When the host holds this call up, the guest CPU takes no
interrupt, and soon all others wait for it.

## Premise

By reading only: `uml_free_report()` of `arch/um/kernel/free_report.c`. One hole
takes 10 to 600 us. The memory file is on a tmpfs, but at the limit of a cgroup, or
when the file is on a disk, the call can sleep. The host threads of
`arch/um/inproc/eyes.c` read files only.

## Approach

1. Count the time of the longest hole on a host at its limit.
2. Make the holes on a host thread, a batch at a time. The worker sleeps
   meanwhile.

## Prove

```sh
kernels/linux/boot/hostjob.sh NAME IMAGE .work ZIG ncpus=2   # "a hole: N ms" stays below 1000
```

## Done

2026-12-25. Shown with a host that holds one hole up for 4 s (`slowcall`, `hold=`):
the clock of a guest CPU stood still for 4005 ms on `uml-smp`, 4001 ms on `uml-inproc`
and 4019 ms on `uml`. With patch `linux-7.4/0143` a host thread makes the holes, up to 32 in
one job: 46 ms on `uml-smp` and 50 ms on `uml-inproc`. The guard of `uml-inproc` gives
free pieces back by itself. It has a thread of the guest for that and looks at the
host meanwhile (`linux-7.4/inproc/0162`).

# T-179: uml-inproc: a fork bomb makes a short host dry for seconds

**Source:** `check-guard.sh`, test `bomb`, 2026-12-25 (run 51734042724)
**Category:** defect
**Milestone:** M2
**Priority:** P3
**Effort:** M
**Status:** done

## Problem

A fork bomb on a host with 2400 MiB free: the guard ends the bomb and keeps the
idle program, in 20 of 20 runs. But the host has nothing left for 0.04 to 13.6 s,
in half of the runs for more than 7 s. A host at a real limit can end the whole
guest in that time.

## Premise

The numbers of the host are from a simulation, which counts memory that
thousands of programs share only about. The log shows two causes:

1. From the first dry moment to the first end it takes 1.7 s: an exact look at
   thousands of programs, and three rounds.
2. A round ends 70 to 370 programs, and the next one comes 0.3 to 0.9 s later,
   when their host processes are gone. What a program frees is reckoned too high
   when its parent has also grown since the mark: 70 were counted as 376 MiB.

## Approach

1. Reckon what a forked program frees with `um_forked_frees()` also when it has
   grown.
2. When the host is dry, end as much as is missing, not half of it.
3. With a real memory limit (`GUARD_REAL=cgroup`), see if the guest survives.

## Prove

```sh
kernels/linux/boot/check-guard.sh IMAGE .work ZIG bomb   # stopped= stays below 6000
```

## Done

2026-12-25. The two causes above are the smaller part. With the number of the
cgroup of a quiet machine in place of the simulated one (`count=machine`), the
host was not dry with either kernel. The guest was: all its programs stood still
for 16 to 18 of 20 s, in 91 to 121 rounds, because the bomb came back after each
round. Causes: all marks moved up as soon as the host had its reserve, so what was
left began at no growth; a child shows 1 MiB of growth and the largest one 15, so
the small ones stayed; the oldest were ended first, and those only wait.

Patch `linux-7.4/inproc/0160`: a crowd stays to blame for ten seconds, more of it goes
each time that it comes back, and the newest go first. The bomb is over after 5 or
6 rounds. The test `bomb` runs for 20 s now, and fails when the programs are
stopped for more than 6 s (`stopped=`): 16215, 18299, 18433 and 17036 ms without the patch,
2967, 2956 and 3029 ms with it.

# T-180: uml-smp: a program with the alignment check flag loses its stub

**Source:** The gVisor check of the patches of PR #71 (T-151, T-152), 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

A guest program that sets EFLAGS.AC dies by SIGSEGV at times, and the kernel prints
"Unexpectedly lost MM child!". The host starts the signal handler of the stub with
the flags of the guest code and with all signals blocked. An unaligned access of
the handler then ends the stub.

## Premise

Read in the binary: the compiler merged the stores to `spin_skip` and `spin_miss`
into one of 8 bytes at the offset 0xf9c. `linux-7.4/0067` to `0074` moved these
fields. On `main` they are at a multiple of 8, so the fault is there only for
another layout. Measured on 2026-12-24 (4 CPUs, 5 rounds of the check `sigbus` with
8 processes): 40 of 40 processes died without `0076`, 0 of 40 with it. It is no
fault of gVisor.

## Approach

`linux-7.4/0076`: the handler clears the flag at its start. The return from the
signal brings back the flags of the guest.

## Prove

```sh
kernels/linux/boot/check.sh uml-smp linux /tmp/w zig | grep 'sigbus:'
```

## Done

2026-12-25. `linux-7.4/0076` is in `uml-smp` and `uml-smp-bbr3`. In `podos-20261225-013ed82` (run
51774233266, commit `013ed82e`)
both boot checks say `sigbus: ... an unaligned read with the alignment check gives SIGBUS at
(nil)` and pass. The red and green rounds are in `## Premise`.

# T-181: uml-inproc: a program with the alignment check flag ends the guest

**Source:** The check `sigbus` of T-180 on a kernel of `uml-inproc`, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

The kernel of `uml-inproc` runs in the process of the guest program. When the
program has EFLAGS.AC set, the code of the kernel seems to run with that flag:
the whole guest ends, not only the program. No right is needed for it.

## Premise

Measured on 2026-12-24 with a build of `uml-inproc` on Linux 7.3.7: 8 processes
with unaligned reads ended the guest in 7 of 7 starts with 1, 2 and 4 CPUs
("um: signal 11 on an idle host thread", or a segmentation fault of the process). One
process alone passes. Not measured: the kernels on Linux 7.4, and which access it
is. `check-inproc.sh` and `record.sh` do not run the check `sigbus` for this target.

## Approach

1. Clear the flag at each entry into the kernel (the signal handlers and
   `arch/um/inproc/entry.S`), as `linux-7.4/0076` does for the stub. Bring the flags
   of the guest back at the exit.
2. Add `sigbus` to the list of `check-inproc.sh`.

## Prove

```sh
# "sigbus" in /checks of the static init, ncpus=1, 2 and 4: the guest lives
kernels/linux/boot/check-inproc.sh uml-inproc linux /tmp/w zig | grep 'sigbus:'
```

## Done

2026-12-24. The kernel of `uml-inproc` on Linux 7.4 (run 51664967705) passes the same
check with 1, 2 and 4 CPUs, twice in each boot, and `oddflags` beside it. The fault
was in the kernels on Linux 7.3.7. `check-inproc.sh` runs `sigbus` with the 8
processes now.

# T-182: The check hostvdso fails at times where the host refuses personality()

**Source:** `kernels.yml` runs 51556485737 (`uml-smp`) and 51632656300 (`uml`), 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** open

## Problem

In a boot of `noperso_boots` the check `hostvdso 0` says "CPUTIME through the host
vDSO: rc 0, 3418352399685726059.140187732465104 s". The call gives 0, and the
result is what was on the stack before. The boot check of the target fails then.

## Premise

Measured: one boot in each of two runs on GitHub runners, with the same wrong value.
The first run had none of the patches 0060 to 0076, so they are not the cause. On
a test machine 25 boots of `uml` of `main` and 25 with these patches, with 10 checks
each, had no failure. Two causes are possible, and neither is shown: the check
takes a wrong pointer for the host function (`host_field()` takes the first word
in the vvar pages that looks like one), or the program does not see a write of the
kernel.

## Approach

1. Print the field and the function in the failure line, and the mappings of the
   stub at that address. Run the boots on a runner until it comes again.
2. When the pointer is wrong: read its place from the arch data of the vDSO, not by
   a search. When it is right: look for a lost sync of a page of the stack.

## Prove

```sh
# noperso_boots with 200 boots on a GitHub runner: each passes
kernels/linux/boot/check.sh uml linux /tmp/w zig | grep 'noperso: 6 boots pass'
```

# T-183: uml-smp: threads side by side lose time when they map and unmap memory

**Source:** The measurement of `linux-7.4/0067` on two hosts, 2026-12-24 (GitHub #73)
**Category:** measurement
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** open

## Problem

`uml_threads=N` lets the threads of one guest program run at the same time. It is off
by default: on one of two hosts it made four threads that map and unmap memory
half as fast, and first writes to pages 1.5 times as slow.

## Premise

Measured on 2026-12-24 (`benchthreads`, 13 runs in turn): the table in
`kernels/README.md`, "Threads". Read in `linux-7.4/0067`: each queue of new host
mappings stops the entry of all other slots until the stub has made it
(`stub_data.batch`), and each flush kicks each slot that runs.

## Approach

1. A new mapping where nothing was mapped needs no barrier: another slot that
   comes too early gets a page fault, and that one maps the page. Mark the range
   that a flush or a change of a mapping made, and set `batch` for that only.
2. Measure on both kinds of host again. When nothing is slower, make the number of
   CPUs the default.

## Prove

```sh
kernels/linux/boot/check.sh uml-smp linux /tmp/w zig && grep '_4t ' /tmp/w/uml-smp/bench.txt
```

# T-190: The guest kernels lack options that Docker, k3s, Incus, LVM and eBPF tools need

**Source:** `check-config.sh` of Docker 29.10.2 and of k3s v1.37.4 against each `.config`, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

A guest kernel loads no module, so an option that is off is a feature that is
not there. The ruling Q3 makes that a defect. Missing on `uml`, `uml-smp` and
`tcg-*`: IPVS (Docker Swarm, `--proxy-mode=ipvs`), XFRM with ESP (an encrypted
overlay network), Btrfs, device mapper (LVM and LUKS), nbd (`tcg-*`), nf_tables
for a bridge and for a device (Incus), matches of kube-proxy, sockmap, AF_XDP
and netkit (Cilium), task accounting. The native kernels had no function
tracer, so no fentry program of bpftrace.

## Premise

Compared by script: each option that the two check scripts name, and those of
Podman, Incus, kube-proxy, flannel, Tailscale, Cilium, bpftrace, LVM, LUKS and
systemd, against the `.config` of seven targets, without the names that the
Kconfig of 7.4 no longer has.

## Approach

1. `netfilter.config`: the network options, for each guest and for UML.
2. `programs.config`: file systems, block devices and accounting, for each guest
   but `uml-inproc`, whose `vm.config` has them.
3. `builtin.list`: a rule for the options that a consumer named.
4. Not added, with the reason: T-191 and T-192.

## Prove

```sh
kernels/linux/build.sh tcg-arm64 all
kernels/linux/check-builtin.sh fragments
```

## Done

2026-12-24. Steps 1 to 4. Size of the image before and after, in bytes: `uml`
16303712 and 19596976, `uml-smp` 16900288 and 20245792, `pvm-guest` 19506688 and
21014016, `native-x86_64` 20149760 and 22160896, `native-arm64` 58698240 and 64555520, `tcg-arm64` 19576840 and
23650312, `tcg-riscv64` 16373248 and 19854336, `tcg-s390x` 8658944 and 10493952.
Btrfs is the largest part (1.0 MB of code), then device mapper (0.3 MB).

Boot time to `/init`, one CPU, QEMU `-icount shift=0` (1 ns for each
instruction): `tcg-arm64` 192 ms before and 129 ms after, `tcg-riscv64` 239 and 185,
`tcg-s390x` 519 and 527. Without the patches `linux-7.4/0112` and `0113` it was
295, 349 and 672. `0113` leaves the text of each event format as it was: 854
events of `tcg-arm64` and 883 of `tcg-riscv64` compared, 0 different.

The bench of `uml-smp` before and after (run 51645810304, 48 samples each) shows
no loss: `fork_exec` 0.996, `fork_wait` 0.996, `page_fault` 1.007, `syscall_getppid`
1.007 of the time before.

All 11 targets pass (run 51640988184). `pvm-host` takes `UPROBE_EVENTS` and
`FTRACE_SYSCALLS` from `bpf-ext.config`, and `uml-inproc` gets `NFT_FLOW_OFFLOAD`:
neither was built with that. Open: these two, and a release.

2026-12-25. `podos-20261225-013ed82` (run
51774233266, commit `013ed82e`) built `uml-inproc` and `pvm-guest`, and their boot checks
passed. `uml-inproc-config` of the release has `CONFIG_NFT_FLOW_OFFLOAD=y`. The job `kernels /
linux (tcg-arm64)` passed, and the gate runs `kernels/linux/check-builtin.sh fragments`.
`pvm-host` is not in the release: its build with these options is a part of T-116.

# T-191: Options that cost much or that change each container: IPIP, GRE, AppArmor, SCTP, XFS, NFS

**Source:** the work on T-190
**Category:** feature
**Milestone:** M2
**Priority:** P3
**Effort:** M
**Status:** partial

## Problem

These options are off in the guest kernels but `uml-inproc`:

* `NET_IPIP`, `NET_IPGRE`, `IPV6_TUNNEL`: Calico and flannel in the mode `ipip`
  need the first one. Built in, each makes a device (`tunl0`, `gre0`,
  `ip6tnl0`) in each new network namespace, so in each container.
* `SECURITY_APPARMOR`: Incus and Docker give a container a profile when the
  kernel has it. It needs `AUDIT`, which podos keeps off.
* `IP_SCTP` (271 KB of code), `XFS_FS`, `NFS_FS` (`tcg-*`, UML), `MPTCP`.

## Premise

Docker, Podman, Incus and k3s with its default network (flannel, vxlan) start
without them. Object sizes were measured with the configuration of `uml-smp`.

## Approach

1. IPIP, GRE and the IPv6 tunnel are in `netfilter.config`. The default of
   `net.core.fb_tunnels_only_for_init_net` is 1 (`linux-7.4/0190`): no such device in a new
   namespace. UML had them already, with the value 2 (`0071`).
2. AppArmor stays off. Measured: see "Done".
3. Add XFS, NFS or SCTP when a consumer asks for one, with its size.

## Prove

```sh
kernels/linux/build.sh uml-smp all   # a new network namespace has only lo
```

## Done

2026-12-26, `tcg-arm64`, one CPU, 1 ns for each instruction:

| | Before | IPIP, GRE, IPv6 tunnel | and AppArmor with AUDIT, no profile |
| --- | --- | --- | --- |
| image | 23.65 MB | 23.78 MB | 24.18 MB |
| start of `/init` | 130.6 ms | 131.8 ms | 132.8 ms |
| `stat` | 1948 ns | 1949 ns | 2033 ns |
| read of 4 KiB | 963 ns | 963 ns | 1057 ns |
| one byte through a pipe | 1446 ns | 1446 ns | 1634 ns |
| open and close | 3134 ns | 3134 ns | 3266 ns |

AppArmor makes each call 4 to 13 % slower before a profile is loaded, and Docker, Podman, Incus and k3s
start without it. `uml-inproc` has it. Not measured: `bench.c` on UML.

The check `netns` (`kernels/linux/boot/feat.c`) fails with the value 0 (it names `tunl0`, `gre0` and four
more) and passes with 1. With 1, `ip tunnel add` works in the first namespace only, and
`ip link add ... type ipip` in each one. With 2 the first form works nowhere, also not for `sit`.

Open: a build of the other targets with these options.

# T-192: No fentry programs of BPF on tcg-* and pvm-guest

**Source:** the work on T-190
**Category:** feature
**Milestone:** M2
**Priority:** P3
**Effort:** M
**Status:** partial

## Problem

`FUNCTION_TRACER` is off on `tcg-*` (`tcg.config`) and on `pvm-guest`. fentry,
fexit and multi-kprobe programs do not load there. kprobes, uprobes, trace
points (those of system calls too) and BPF LSM do.

## Premise

With the tracer each kernel function starts with a NOP, which TCG emulates.
`pvm-guest` is a PIE kernel: the tracer patches calls in its text, and nobody
has tested that. Neither cost is measured.

## Approach

1. Build `tcg-arm64` with `FUNCTION_TRACER` and `DYNAMIC_FTRACE`; compare the
   size, the boot time and a loop of system calls.
2. Load a fentry program on `pvm-guest` under KVM and under TCG.

## Prove

```sh
kernels/linux/build.sh tcg-arm64 all   # a fentry program runs
```

## Done

2026-12-26. Decision: `tcg-*` keeps no tracer. Each instruction is emulated there, a call
gets up to 10 % longer, and nobody asked for these programs. `pvm-guest` has it as a
trial: when its boot check fails, the option goes away again.

The check `fentry` (`kernels/linux/boot/fentry.c`) loads a program at
the start and one at the end of a kernel function, and counts its calls. A trial build of `tcg-arm64` with the tracer gave 3 of 3; a kernel with none skips the check.
The cost on `tcg-arm64`, one CPU, 1 ns for each instruction (`-icount shift=0`):

| | Without | With |
| --- | --- | --- |
| image | 23.78 MB | 25.82 MB |
| start of `/init` | 131.8 ms | 134.7 ms |
| `getppid` | 337 ns | 341 ns |
| open and close | 3134 ns | 3298 ns |
| one byte through a pipe | 1446 ns | 1506 ns |
| a new UDP socket | 5376 ns | 5900 ns |

`fork`, `exec` and `wait` take 164 to 171 us with each kernel: no difference. In real time on a shared
machine no difference was larger than the noise (10 runs each).

Open: the boot check of `pvm-guest` and of `native-*`, which have not been built with `fentry.c` yet.

# T-193: uml and uml-smp take a segment base that an x86 kernel refuses

**Source:** a consumer's report on `arch_prctl(ARCH_SET_GS)`, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

`arch_prctl()` with `ARCH_SET_FS` or `ARCH_SET_GS` and an address at or above
`TASK_SIZE_MAX` gives EPERM on x86. `uml-smp` answered 0, `ARCH_GET_GS` then gave
the refused address, and the register kept the old base. On `uml` the process
got a SIGSEGV. `CLONE_SETTLS` and ptrace had the same fault.

The report named EINVAL for `ARCH_SET_GS` on `uml-smp`. That does not happen:
0 and a valid address work on both kernels, before and after the change.
Firefox ends with SIGSYS on `uml-inproc` only: `%gs` there holds the guest CPU,
and `arch_prctl()` of its series sends the signal on purpose.

## Premise

The check `segbase` (`kernels/linux/boot/segbase.c`) passes on a host kernel
(Linux 6.18) and failed on `uml` and `uml-smp` of run 51596361011.

## Approach

1. Patch `linux-7.4/0110`: the answers of x86 in `arch_prctl()`, `clone()` and
   ptrace.
2. `segbase` in the boot check of each x86_64 target but `uml-inproc`.
3. `uml-inproc`: keep the base of the program and swap it at each entry and
   exit of the kernel, as x86 does with SWAPGS. Its worker owns that.

## Prove

```sh
kernels/linux/build.sh uml boot   # segbase: as on a native kernel
```

## Correction

2026-12-25. Step 3: `inproc/0142`. A program of `uml-inproc` can have a base of `%gs`, and
`segbase` is in the list of its boot check. A first form lost the base when four
threads set the first one of their process at the same moment; `segbase` tests that
now. With 1, 2 and 4 CPUs, 40 programs of 4 threads under timer signals and forks had
0 wrong reads. `getppid()` on a leased machine: 1.1 us with a base, 0.9 us not
rewritten, 0.06 us for a normal program.

Step 3, second part: `inproc/0148`. A program can change `%gs` with an instruction, and the
kernel does not hear of it. `mov $0, %gs` ended the guest with a panic at the next
rewritten system call. That call works now, also after `wrgsbase` with an address that
is not mapped (check `gsinsn`). A first form lost a race: when a kick of the host came together with
the fault of that instruction, the guest panicked all the same. Not covered: `wrgsbase` with an address that is mapped and
writable. The way in does not fault there, writes into that memory, and the guest
panics. `AT_HWCAP2` is 0, so a program that asks does not use the instruction.

## Done

2026-12-24. Steps 1 and 2. `segbase` passes on `uml`, `uml-smp`, `uml-smp-bbr3`,
`pvm-guest` and `native-x86_64` (run 51640988184). Open: step 3, and a release.

2026-12-25. Step 3: `linux-7.4/inproc/0142` keeps the base of `%gs` of a program and puts it
back at each return to the program. `inproc/0148` does the same after an instruction that
changes the base. Both are in `vm-20261225-dac5838` and `podos-20261225-013ed82` (run
51774233266, commit `013ed82e`). The boot
checks of the release say `segbase: ARCH_SET_GS and ARCH_GET_GS as on a native kernel` for
`uml`, `uml-smp`, `uml-smp-bbr3`, `uml-inproc` and `pvm-guest`, and `uml-inproc` also says
`gsinsn: system calls work after "mov $0, %gs" and after wrgsbase`. One limit stays and is in
`kernels/README.md` (`0110` to `0113`): after `wrgsbase` with an address that is mapped and
writable, `uml-inproc` ends the guest with a panic, exit code 11.

# T-195: uml-inproc can stand still when two of its CPUs end the kernel at once

**Source:** the work on T-161, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

A panic on one CPU of `uml-inproc` stops the other CPUs with an IPI, wherever they
are, and does not wait for them. A stopped CPU can hold the lock of a stream of the
C library. `uml_abort()` then calls `fflush(NULL)`, which waits for that lock for
ever, and only SIGKILL ends the kernel.

## Premise

Read in the code of the 7.4 port, not run: `smp_send_stop()` of
`arch/um/kernel/smp.c` only sends, `uml_abort()` of `arch/um/os-Linux/util.c` has
`fflush(NULL)`, and `os_exit()` turns interrupts on, so the IPI reaches a CPU in its
write to stderr. `uml-smp` had the same three, and stood still by them (T-161). Its
trigger is not here: `uml-inproc` has no stubs that the CPU that exits can kill
under a running init. Another panic at that time is enough.

2026-12-25: `um_end_guest()` and the reaper of `uml-inproc` already bound the end of a
panic to some seconds, with SIGKILL last. Patch `inproc/0131` takes step 1 all the
same.

## Approach

1. Take these parts of `linux-7.4/0120`: `smp_send_stop()` waits until the other
   CPUs stand, the exit keeps interrupts off, and `uml_abort()` does not wait for a
   lock. Look if a CPU that stands can hold a lock that `um_go_home()` or an exit
   call wants.
2. Run `boot/slowerr.py` in `check-inproc.sh`, with a guest that panics (sysrq `c`)
   on one CPU while another one powers off.

## Prove

```sh
kernels/linux/build.sh uml-inproc boot   # each such boot ends, none by SIGKILL
```

## Done

2026-12-25. Step 2: `sigload both:US` and `slowerr.py --both`, four boots in
`check-inproc.sh`. The fault itself was never shown: with a panic 0 to 12 ms after the
power-off, 44 of 44 boots of the kernel before `inproc/0131` and 44 of 44 with it ended
with 0 or 11 and left no process (2 and 4 CPUs, both orders of the two ends). So the
check keeps this so, and does not prove that `inproc/0131` was needed.

# T-196: A UML guest whose memory file is on a disk stands still when the host throttles writers

**Source:** the work on T-202, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** open

## Problem

UML keeps the memory of the guest in a file. With `uml_tmpdir=` on a
disk, that file is on a disk. The guest then dirties pages of a
host file with each first store to a page. When the host has too many dirty pages it
stops the thread that stores (`balance_dirty_pages()`), here a CPU of the guest or a
guest process, at any place in its code. The guest is told nothing of this: the
kernel log has `Warning: tempdir DIR is not on tmpfs`, with no word on the cost.

## Premise

Read in the code: patch `0034` takes the first usable tmpfs, patch `0065` a memfd when
there is none. Only `uml_tmpdir=` still takes a directory on a disk. A host can be strict: Google Colab has `vm.dirty_ratio=2`. Other writes of a
guest CPU that a host can stop (a console in a file, hostfs) have a patch of their own.
Not measured: how long a guest stands still for this reason.

## Approach

1. Done by patch `0065`: a memfd comes before a file on a disk. It is a tmpfs of the
   host with no mount. What stays is `uml_tmpdir=` on a disk.
2. When the file is on a disk in spite of that, say in one line at the boot what it
   costs: the guest can stand still while the host writes to that disk.

## Prove

```sh
# No usable tmpfs, vm.dirty_ratio=2, and a program of the host that writes to the disk:
# the kernel takes a memfd, and no CPU of the guest waits in balance_dirty_pages().
kernels/linux/build.sh uml-smp boot
```

# T-197: The network driver of UML keeps a batch of packets behind a stopped queue

**Source:** the work on the ticks (patch `0125`), 2026-12-25
**Category:** feature
**Milestone:** M2
**Priority:** P3
**Effort:** S
**Status:** done

## Problem

`vector_net_start_xmit()` keeps a packet back when the stack says that more follow, and
a timer sends it when none comes. Two things are wrong there:

- The byte queue limit can stop the queue after such a packet. No other one comes then,
  and the batch waits for the timer: up to one tick.
- `mod_timer(&vp->tl, vp->coalesce)` sets the absolute time 2, which is always over. The
  timer runs at the next tick, whatever `ethtool -C` with `tx-usecs` says.

## Premise

Read in the code of Linux 7.4. Patch `0124` on the branch `wip/hz` sends the batch when
the queue is stopped, and sets the timer to `jiffies` + one tick. Measured with TCP and
UDP to the host through passt, on a busy machine, `uml-smp` with HZ=100:

- One CPU, 14 rounds: -2.4 to +3.8 %, no difference that is separate from the noise.
- Two CPUs, 4 rounds: 64 bytes there and back took 59 % longer (+18 to +409 %), and the
  kicks of the timer went down by 48 %. So a loss is possible, and it is not in a release.

## Approach

The steps that were planned:

1. Measure on a quiet host, with two and more CPUs, 20 rounds.
2. Find why the exchange of small packets got slower, or that it did not.
3. Take the patch only when nothing is lost.

## Prove

```sh
# TCP both ways, 64 bytes there and back, 16 streams of 200 bytes, UDP: two kernels in turns
kernels/linux/build.sh uml-smp boot    # "vecnet" passes
```

## Done

A part of `linux-7.4/0129` (T-235), 2026-12-25: the driver sends the batch when its queue
is stopped, and the timer is one tick. 64 bytes there and back through passt, `uml-smp`, exchanges
in a second, medians before and after: one CPU 7490 and 8799, four CPUs 5507 and 5187 (8 rounds,
the ranges overlap), two CPUs 6105 and 6390 (5 to 6 rounds). So the loss of 59 % with two CPUs did
not come again.

# T-198: On gVisor a UML guest can wait for ever for an interrupt whose signal came too early

**Source:** The job `gvisor (pinned)` of `kernels.yml`, run 51708943916, 2026-12-25
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

An Ubuntu disk did not get to its login on gVisor in 2 of 22 boots. The network, the
login manager and all other services stood in their start.

## Premise

A kernel that prints the state of a late request showed it (run 51728076408): the host
threads of `ubd` were idle, the list of finished requests was not empty, the byte that
rings for it was unread in its socket, and each request was under way.

UML gets an interrupt by SIGIO, and the handler asks an epoll FD which file it is.
Linux puts the event into the epoll FD first and then sends the signal. gVisor
(`release-20261221.0`, `pkg/waiter/waiter.go`) tells the listeners of a file in the
order in which they came, and UML asked for the signal first. The handler ran on another
CPU before the event was in the epoll FD, found nothing, and no second signal came.
`boot/sigorder.c` shows it with no UML, 3 runs of 2 million events in each order
(run 51734380660): 9, 10 and 19 had no signal after them when the signal was asked for
first, and none when the epoll FD was. On Linux 0 of 400000 in both orders.

A host must put an event into the epoll FD before it sends the signal, or tell its
listeners in the order in which they came.

## Approach

1. Ask for the signal after the epoll FD knows the file, and again after each change.
2. Let a driver look for itself when a signal does not come.
3. Count events with no signal after them on each host that the checks run on.

## Prove

```sh
kernels/linux/boot/gvisor-check.sh uml-smp KERNEL WORKDIR ZIG PASST DISK.ext4.zst   # the login of the disk, and "sigorder"
```

## Done

2026-12-25.

1. Patch `0126`: after each change in the epoll FD, UML asks for the signal again, so
   it is the last in the row. For `uml`, `uml-smp` and `uml-smp-bbr3`: `uml-inproc` does
   not run on gVisor. It covers the disk, the network, the console and hostfs.
2. Patch `0122`: `ubd` looks at its list when a request is under way for 2 s. A kernel
   that loses each 2000th ring on purpose hangs without this, and with it goes on: the
   longest request took 3.2 s. `ubd.late` counts these looks.
3. `gvisor-check.sh` counts events with no signal after them, in the order that UML asks
   for.
4. The Ubuntu disk on gVisor with both patches (run 51734380660): 75 of 75 boots reached
   the login, and `ubd.late` was 0 in each: `0126` alone was enough there. Without them 2
   of 22 boots in this loop stood still, and before that one boot of the CI.

# T-184: On gVisor the ptrace mode counts a third of the user time as system time

**Source:** The job `gvisor (newest)` of `kernels.yml`, run 51668707461, 2026-12-24
**Category:** measurement
**Milestone:** M1
**Priority:** P3
**Effort:** S
**Status:** open

## Problem

In a gVisor sandbox a program that computes for 2 s gets about 1.35 s of user time and
0.65 s of system time in ptrace mode. `time`, `top` and "openssl speed" show that.

## Premise

Measured on a GitHub runner, 2026-12-24 (run 51673505025, `uml-smp`, 10 times
2000 ms): 1260 to 1540 ms of user time in ptrace mode, with the pinned and with the
newest runsc; 1990 to 2000 ms in seccomp mode; 1910 to 1990 ms in ptrace mode with no
sandbox. Not known: whether the tick comes late, while the kernel has the stub
stopped (`linux-7.4/0012`).

## Approach

1. Count the ticks that come with `userspace_wait` set and those that do not, with
   the time since the last return to guest code.
2. When the tick waits for the stop of the stub: take the state from before it.

## Prove

```sh
kernels/linux/boot/gvisor-check.sh uml linux /tmp/w zig | grep 'cpu: 2000 ms'    # user 1900 ms or more
```

# T-185: unkernel: a program at an event stop of its tracer still refuses a save

**Source:** The patch linux/0015 of the unkernel (T-130)
**Category:** defect
**Milestone:** M2
**Priority:** P3
**Effort:** M
**Status:** open

## Problem

A snapshot ends with EBUSY after 2 s when a tracer holds a program at an event of
fork, clone, vfork, exec, exit or seccomp. A program that waits for a FUSE daemon,
or for a server on the network in a D-state sleep, refuses it too.

With more than one CPU a cycle can miss a program that its tracer lets go on in the
same pass of `kw_park_kick()`. The last count sees it, and the snapshot ends with
EBUSY. No data is lost.

## Premise

Linux 0015 leaves a task in `ptrace_stop()` only where the rest of the way to user
mode needs nothing of the stack (`ptrace_stop_site()`). Behind an event stop comes
the rest of `kernel_clone()`, of the exec or of `do_exit()`, with its state on the
stack. gdb and strace hold a program there only for a moment, unless the user sets
a catchpoint. Read in the source, not run.

## Approach

1. The events of fork and clone: the rest is `put_pid()` and the result, as in
   `vfork_resume()` of 0014. Give `kw_stop` the pid.
2. The exit event: resume in `do_exit()` behind the event, with the code in
   `current->exit_code`.
3. A FUSE request: park the daemon after the tasks that wait for it.
4. `kw_park_kick()`: when a pass has left out a stopped task and found no other one,
   look a second time before the phase ends. The tracer has parked by then.

## Prove

```sh
# In a guest: gdb -ex 'catch fork' -ex run on a shell, then a snapshot and a restore.
```

# T-186: unkernel: a save writes the code caches of each CPU

**Source:** `PodUtils/bunix`; the branch `bunix-kernel-trial` at `2fc1a70`
**Category:** feature
**Milestone:** M2
**Priority:** P2
**Effort:** M
**Status:** partial

## Problem

A snapshot has the caches of decoded and compiled guest code of each CPU. They are
large, and the kernel can make them again. So a save when the user closes the tab
takes longer than it must.

## Premise

bunix measured 503 ms with the caches and 325 ms without them for one CPU, 790 and
484 ms for four (its note, not measured by podos). Run 51547238739 built the kernel
of the trial. The system checks have not run on it. Three tests are open.

## Approach

1. In the branch: linux/0017 and unkernel/0022, from `PodUtils/bunix`.
2. In the branch: check 22 saves and returns five times with caches that have grown
   to 24 MiB, with both forms of the kernel. Check 16 makes 20 copies. Both passed in
   run 51656026367.
3. Measure the save and the first 10 s after the return, with and without, in a
   browser on a host with no other load.

## Prove

```sh
node images/web/system/run.mjs --only g4,g9,13,16 --copies 20    # with unkernel.wasm and unkernel64.wasm
```

# T-187: images: resume --new-link ends the connections made since the return too

**Source:** `PodUtils/bunix`
**Category:** feature
**Milestone:** M2
**Priority:** P3
**Effort:** S
**Status:** done

## Problem

`guest resume --new-link` ends each TCP connection through the host. A page calls it
some time after the machine goes on again, so it also ends a connection that a
program has made since then.

## Premise

bunix has a patch with `--new-link=MS`, where MS is the time since the return. Its
test was red because `awk` compared the age of a connection as text. With `+ 0` it is
a number (`dea917e` of `PodUtils/podos#70`).

## Approach

1. In the branch: `guest-links START`, the ability `new-link-ms`, and check 19, which
   makes a new connection and then ends the old ones.
2. A release with it.

## Prove

```sh
node images/web/system/run.mjs --only 19    # the old connections end, a new one stays
```

## Done

2026-12-25. Steps 1 and 2. `podos-20261225-013ed82` (run
51774233266, commit `013ed82e`): `web-set.json` names the ability
`new-link-ms`. Check 19 is `pass` in `web-checks-node.json` and `web-checks-chromium.json`,
with the row `with the time since the return the old connection ends, and the new one stays`.

# T-188: unkernel: the cost of the wheel, of touch and of linux/0013 is not measured

**Source:** `PodUtils/bunix`
**Category:** measurement
**Milestone:** M1
**Priority:** P3
**Effort:** S
**Status:** partial

## Problem

`kernels/unkernel/OPTIONS.md` has the size, the boot time and the memory of each
option group. The small steps of the wheel (linux/0012), the drivers for several
fingers and linux/0013 (the choice of a CPU) have no row, and nor have the park
patches 0014 to 0016.

## Premise

`measure.sh` builds groups of `fragments/podos.config`. A patch has no group, so its
cost is the difference of two bundles.

## Approach

1. Put the touch options into a group `#@ touch` and run `measure.sh` for it.
2. Build the bundle with and without the patches, and compare the size.
3. Measure 200 starts of `/bin/true` with 1, 2 and 4 CPUs for linux/0013 on a host
   with no other load.

## Prove

```sh
kernels/unkernel/measure.sh build touch && kernels/unkernel/measure.sh boot 11 touch && kernels/unkernel/measure.sh table
```

## Done

2026-12-25, steps 2 and 3. Run 51686821752 built the bundle, one with no linux/0013, and
one with no linux/0012 and no `HID_MULTITOUCH`, and ran them in turns for 14 rounds with the
first bundle twice. `OPTIONS.md` has the numbers. linux/0013 stays: 200 starts take 16 % less
time with 2 CPUs and 25 % less with 4. The other two cost 24 kB and no time.
Left: the park patches 0014 to 0016, and the wheel apart from the fingers.

# T-189: unkernel: a desktop gets a key before an earlier click with XInput 2

**Source:** `PodUtils/bunix`, desktop
**Category:** defect
**Milestone:** M2
**Priority:** P3
**Effort:** M
**Status:** open

## Problem

bunix turns XInput 2 off for GTK (`GDK_CORE_DEVICE_EVENTS=1`), because a program got
a letter before the click that came first. So its desktop has no smooth scroll, no
touch and no pen pressure in GTK programs.

## Premise

kwinput has one event device for the keys and one for the pointer. The X server reads
each when it is ready, so the order between the two can get lost. Whether the cause
is in kwinput, in the X server or in GTK is not known. Not run by podos.

## Approach

1. In a guest with Xorg, send a click and a key 0, 1 and 5 ms apart, and compare the
   times of the evdev events with those of `xinput test-xi2 --root`.
2. If the kernel times are in order and the X events are not, the fix is in the image.

## Prove

```sh
# 1000 pairs of a click and a key: xinput test-xi2 prints each click first.
```

# T-200: No UML kernel starts in a machine of uml-inproc

**Source:** The boot test of `vm/` on a test machine with `uml-inproc`, 2026-12-24
**Category:** defect
**Milestone:** M2
**Priority:** P3
**Effort:** M
**Status:** open

## Problem

In a machine of `uml-inproc`, each static program with a fixed address near
`0x60000000` ends at its start: `execve()` gives `ENOMEM`, and the program gets a
SIGSEGV. The UML kernels `uml`, `uml-smp` and `uml-inproc` are such programs. So
there is no UML in UML, and the user gets no reason.

## Premise

Measured on 2026-12-24 in a guest of `uml-inproc` 7.3.7 (commit `e426d0d6`), with
one static program of 1 KB, linked at different addresses (`-Ttext-segment=`):

| Address | Result |
| --- | --- |
| `0x400000`, `0x10000000`, `0x50000000`, `0x5f000000` | it runs, exit 0 |
| `0x60000000`, `0x61000000` | `execve(...) = -1 ENOMEM`, exit 139 |
| `0x64000000`, `0x70000000`, `0x100000000` | it runs, exit 0 |

`uml-inproc-linux` is linked at `0x60000000` and has 47 MB, and it shares the address
space with the programs of the guest. The range that is not free is that of the
guest kernel. A program that the linker can move (PIE) does not have the fault.

## Approach

1. Link the guest kernel of `uml-inproc` where no usual program is, for example
   above the user addresses of the guest or at an address that only this kernel
   takes. The small code model (patch 0031) needs it below 2 GB: then take a
   range that the other UML kernels do not have.
2. Until then `execve()` prints one line to the kernel log: the address, and that
   the kernel of the machine is there.
3. A row in `kernels/README.md` for `uml-inproc`.

## Prove

```sh
# in a guest of uml-inproc
gcc -static -nostdlib -fno-pie -no-pie -Wl,-Ttext-segment=0x60000000 -o p a.c && ./p; echo $?   # 0
uml-smp-linux --version; echo $?                                                                # 0
```

# T-201: Words that each launcher gives and that the UML kernels can know

**Source:** The command lines of the launchers (GitHub #76), 2026-12-24
**Category:** feature
**Milestone:** M2
**Priority:** P2
**Effort:** M
**Status:** open

## Problem

`vm/README.md`, "The words of the command line", has words with one right value
for a kernel. A launcher that does not know them gets a slower machine or none.

## Premise

Measured on 2026-12-24 with `uml` and `uml-smp` of run 51596361011 and with
`uml-inproc` of run 51521705248, each with a static `/init` that prints what it sees:

* `uml-smp ncpus=2` with no `seccomp=on` ends with the code 1: `SMP is not
  supported with PTRACE userspace`. `uml` takes `seccomp=on` and must not (T-160).
* Without `mem=` a machine has 64 MB. `uml-inproc` then panics at once.
* `page_reporting_order` is 9 (2 MiB) in each kernel. The launchers give 4.
* `uml-inproc` makes 13 unused interfaces (T-146).
* `kernel.threads-max` comes from `mem=` only, not from the limits of the host
  (T-099).

## Approach

1. Answered by T-160: one kernel has both modes, and with no word it starts in ptrace
   mode, the safe one.
2. `CONFIG_BOOT_CONFIG`, `CONFIG_BOOT_CONFIG_FORCE` and `CONFIG_BOOT_CONFIG_EMBED`
   with one file for each target: `kernel.page_reporting.page_reporting_order = 4`
   and the four words of T-146. Read in the source, not
   run: no patch is needed, and a word of the user wins, because it comes later.
3. `mem=auto`: the formula of `vm/README.md`, from `MemAvailable` and the limit of the
   cgroup.
4. At boot, `threads-max` gets at most 4/5 of the smaller one of `RLIMIT_NPROC` and
   `pids.max`, divided by `ncpus`.
5. Take each word that is a default out of `vm/README.md`.

## Prove

```sh
# in the guest: cat /sys/module/page_reporting/parameters/page_reporting_order   # 4
```

# T-202: A sync in a UML guest waits for the page cache of the host, up to a minute

**Source:** `vm/boot/latency.sh`, 2026-12-24 (GitHub #76; launchers see logins that take 10 to 60 s)
**Category:** defect
**Milestone:** M2
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

While a program in the machine writes 4 GB to a slow disk of the host, a `sync`
in the machine takes up to 57 s, and one login of some hundred takes 10 s.
`vm.dirty_bytes` of the guest is 200 MB, which is 5 s of that disk.

## Premise

Measured on 2026-12-24, run 51630254153, `uml-smp` on GitHub runners. "40 MB/s":
the host limits the disk by `io.max`, 3 rounds in alternation on each of 2
runners. "No limit": 5 rounds on a third runner.

| | `ubd0=` | `ubd0s=` (`O_SYNC`) |
| --- | --- | --- |
| longest `sync` of each round, 40 MB/s | 30 to 57 s | 11 to 40 s |
| longest `sync` of each round, no limit | 5 to 10 s | 16 to 30 s |
| longest login while 4 GB are written, 40 MB/s | 2.4 to 10.5 s | 0.3 to 0.6 s |
| 4 GB and a `sync`, 40 MB/s | 110 to 115 s | 134 to 329 s |
| 4 GB and a `sync`, no limit | 19 to 23 s | 230 to 241 s |

`O_SYNC` shows the cause and is no cure: it takes ten times as long on a fast disk.

In run 51653445326 one login took 55 s: the machine had no answer for it until a
`sync` of 57 s was over (`/proc/pressure/io`: `full avg10=96.52`).

A write of `ubd` is done when it is in the page cache of the host. So the guest
sees a fast disk, and its limit of dirty pages holds nothing back. The host
collects up to its own limit, some GB. A flush of the guest is an `fdatasync()`
of the disk file (patch 0050): it waits for all of that, and the one I/O thread
of the disk does nothing else in that time.

## Approach

1. In the I/O thread of `ubd`, for a disk that is not `s`: after each 16 MB of
   writes, `sync_file_range(SYNC_FILE_RANGE_WRITE)` for these, and
   `SYNC_FILE_RANGE_WAIT_BEFORE` for the 16 MB before. The host then holds at most
   some 32 MB that are not on the disk, and the writes are still large.
2. Compare it with both columns above, and on a fast disk with no limit.
3. Take the larger limits out of `vm.yml`.

## Prove

```sh
VM_DISK_MBS=40 vm/boot/latency.sh KERNEL PASST IMAGE.ext4.zst WORKDIR   # passes with the limits of the script itself
```

## Done

2026-12-25. Patch `0122` (`kernels/README.md`): host threads of their own for the writes,
the reads and the flushes of a disk, and no more writes in the host than its disk takes
in 1.5 s. Measured on GitHub runners, disk of 40 MB/s, `uml-smp` with and without it:

| | without | with |
| --- | --- | --- |
| longest login while 4 GB are written, 4 boots each (run 51692152550) | 0.7 to 24.4 s | 0.3 to 1.5 s |
| longest `sync` in these boots | 53 to 55 s | 13 to 15 s |
| longest `sync` beside a program that appends for 100 s, 2 boots | 67 and 77 s | 15 and 18 s |

A native kernel under KVM on a disk that QEMU limits to 40 MB/s took 24 and 39 s for
the last line. No loss over 3 % that is separate from the noise in writes, reads, sqlite
and 4 KiB with a flush, on a tmpfs and on the disk of the runner.

Beside 20 busy services a login waits for the CPU, not for the disk. The limits of
`latency.sh` say how they were chosen. `uml-inproc` has disk threads of its own
(`inproc/0101`).

A kernel with the first form of `0122` stood still on gVisor in some boots: T-198.

Known, not explained: on 2026-12-24 one login took 17.5 s (run 51680913727, `uml-smp` with
`0122`, the disk at 40 MB/s, beside a write of 4 GB and 20 busy services, with the passt that
sends a lost ACK again). The other 620 logins in 26 such boots took up to 9.7 s.

# T-203: A UML kernel does not tell its guest what is built into it

**Source:** The first machine that got `uml-inproc` 7.4 in place of 7.3.7, 2026-12-24
**Category:** feature
**Milestone:** M2
**Priority:** P2
**Effort:** S
**Status:** open

## Problem

`modprobe NAME` succeeds for a built-in driver only when
`/lib/modules/RELEASE/modules.builtin` has its name. The host gives this file by the
seed (`modules/`), and it belongs to one kernel file. An operator who changed the
kernel only had to copy the files by hand. The machine cannot see that a list is of
another kernel.

## Premise

Each UML target releases `TARGET-modules.builtin` and
`TARGET-modules.builtin.modinfo` (`EXTRA_DIST`; before 2026-12-25 only
`uml-inproc`), so a launcher can renew them with the kernel file. This is for the
time until the guest needs no file from outside.

Read and measured on 2026-12-24: `modules.builtin.modinfo` of `uml-inproc` has the
section `.modinfo` of the kernel, and 739 of its entries are `NAME.file=PATH`, from
which Kbuild makes `modules.builtin` (733 lines) too. So one block of data in the
kernel is enough for both files. Today the link leaves this section out of the
program.

Read in Linux 7.4: the linker script gives `.modinfo` the type `INFO`
(`MODINFO` in `vmlinux.lds.h`), so it is in the file `vmlinux.unstripped` and not in
the memory of the kernel. `Makefile.vmlinux` of the kernel tree makes `modules.builtin.modinfo`
from that section, makes `modules.builtin` from this file with `tr` and `sed`, and
then takes the section out of `vmlinux` (`remove-section-y := .modinfo`). A UML
kernel can read its own program at each time: `/proc/self/exe` of the host.

## Approach

The owner of the UML patches takes steps 1 to 3, in this order. Nothing in `vm/`
must change before step 4.

1. `Makefile.vmlinux`: for `ARCH=um`, `remove-section-y` keeps `.modinfo`. The
   program gets 175 kB longer, and the kernel takes no more memory. Look that no
   later step of `kernels/linux/build.sh` strips it, and that two builds still give
   the same bytes.
2. A small driver in `arch/um/`: at the start it opens `/proc/self/exe` with
   `os_open_file()`, finds the section by the ELF section headers, and keeps the
   descriptor, the offset and the size. A program with no such section gives one
   line in the kernel log, and no file.
3. The driver shows the section as `/sys/kernel/modules.builtin.modinfo` (mode 0444, a
   binary attribute with its size, `os_pread_file()` for each read). `uml-inproc`
   closes descriptors that it does not know in its host processes: read it in the
   first process only, or copy it to `vmalloc()` memory at the first open.
4. `vm-seed boot`: when that file is there, write it to
   `/lib/modules/RELEASE/modules.builtin.modinfo`, make `modules.builtin` with the `tr` and
   `sed` of the Makefile, and call `depmod`, only when they differ. The seed is then
   not asked.
5. `modules/` goes out of the seed and of `machine.sh`, `EXTRA_DIST` out of the UML
   targets, and the line on `modules/` out of `vm/README.md`.

If step 2 is refused on a host with no `/proc`, the second way is a loaded section:
`.modinfo` in `RO_DATA` between two symbols. It costs 175 kB of memory, and
`remove-section-y` must then not touch it.

## Prove

```sh
# in a machine with no modules/ in its seed, with each of the three kernels
modprobe overlay && modprobe br_netfilter; echo $?   # 0
cmp /sys/kernel/modules.builtin.modinfo TARGET-modules.builtin.modinfo   # the same as in the release
modinfo -k "$(uname -r)" overlay                     # name, file, licence
```

# T-207: uml-inproc stands still while the host holds back a write to its disk

**Source:** Two hosted notebooks with a test kernel, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** L
**Status:** done

## Problem

A machine with the test kernel `e426d0d6` (7.3.7) stood still after 71 minutes with
a small load of containers, until its launcher ended it after 120 s with no sign of life.
A second one stood still for 62 s and went on. The console of the first:

```text
rcu: 	1-...0: (1 GPs behind) idle=ff34/1/0x4000000000000000 softirq=88137/88137 fqs=2348
rcu: 	(detected by 2, t=13168 jiffies, g=160913, q=2913 ncpus=8)
```

## Premise

1. The host threads of the second machine were in `balance_dirty_pages()` and
   `ovl_write_iter()`: the six disk threads, and guest CPUs in `ubd_submit_inproc()`,
   in the console and in hostfs. A guest CPU did each write of up to 64 KiB itself.
2. That wait takes no signal. The CPU hears no interrupt, and the others soon wait
   for it.
3. Shown on `e426d0d6` with no change: a host process held the lock of the file of the
   disk with writes of 2 GiB. After 21 s the console had
   `1-...0: (1 GPs behind) idle=5eac/1/0x4000000000000000`. No login and no clock for
   229 s, then the machine went on.
4. The first machine has no record of its threads. The same cause is likely and not
   proven. The second one stood still under a small load: a job of Spark and PostgreSQL
   below 1 GB in all, with many small `fsync()` writes, and then containers that were
   removed and created. So a host can hold a writer back long before its own limit for
   dirty pages, for example by the limit of a cgroup or a slow share of the disk. On another host of the same kind the longest wait of 4 KiB was 2.7 s
   with 120 GiB written at 350 MB/s.

What did not stop `e426d0d6`: 164 rounds of the same containers, and 16,789 short lives
of a container (cgroup with a CPU quota and a memory limit, namespaces, veth,
overlay, kill, removal). What did not stop 7.4 either: five windows held open in the hand-over
of guest CPUs, 288,000 times in all.

## Approach

1. `inproc/0132`: a guest CPU writes to the disk only with `RWF_NOWAIT`, else a host
   thread does it. `kernels/README.md` has the cost.
2. `0140`: the console, when it is a file, and `write()` and `fsync()` on hostfs go to host
   threads, for each UML target.
3. `inproc/0141`: reads have a queue and tags of their own. With 80 writers and the file
   held, the longest read took 2,351 ms before and 151 ms after.
4. Left: open, close, read, stat, readdir and changes of names on hostfs still run on the
   guest CPU, and a small read of the disk starts the readahead of the host there (T-222).
5. The disk threads hold the guest back before the host does: T-251.
6. The old speed with no wait: T-221. The largest loss is `write()` of 4 KiB on hostfs:
   T-230.
7. A ring of the host that gets lost heals. `0140` and `inproc/0132` rang for finished work
   only when the list was empty. Shown with kernels that lose rings on purpose: with each
   7th one of `0140` lost, `hostjob.sh` hung, and with each 500th one of `inproc/0132` lost a
   loop of `fdatasync()` never ended (2 of 2). Now both go on.

## Prove

```sh
kernels/linux/build.sh uml-inproc boot   # helddisk: the clock of each CPU goes on while a write waits
                                         # diskerror: a refused write fails in the program that made it
                                         # batch: no read of a batch waits until somebody reads again
                                         # diskfull: a discard does not wait for writes that wait for room
```

2026-12-24, 7.4, the host holds one file for about 100 s, the old kernel and the new one
side by side:

| The file | Logins, old | Longest gap, old | Logins, new | Longest gap, new |
| --- | --- | --- | --- | --- |
| the disk | 3 of 18 | 98 s | 42 of 42 | 0.27 s |
| the console | 3 of 20 | 98 s | 45 of 45 | 0.09 s |
| a file on hostfs | 2 of 20 | 93 s | 39 of 39 | 0.10 s |

## Done

2026-12-25. Steps 1 to 3 and 7 are in `vm-20261225-dac5838`. The checks `helddisk`, `diskerror`, `batch`, `diskfull` and
`hostjob` pass. What is left has entries of its own: T-221 (speed), T-222 (other calls of hostfs), T-230 (small
writes on hostfs) and T-251.

# T-208: uml-inproc says nothing when a guest CPU stands still

**Source:** T-207, and the machine that stood still in GitHub #69
**Category:** feature
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** partial

## Problem

When a guest CPU spins with interrupts off or its host thread is gone, the
machine stands still. RCU says that a CPU stalls and not where. An idle machine
says it late or never (T-207). A launcher then ends the machine, and all state
is lost.

## Premise

The timer thread asks each CPU that runs for a tick 100 times a second. A CPU that has a
request and takes none in 200 rounds of the reaper (10 s or more) does not run
the kernel any more.

## Approach

1. `inproc/0126`: the reaper writes the task, the host thread, its process, what the
   host says about the thread and the calls that it is in, for this CPU and all others
   that run. After `um.stuck_end=60` seconds the guest ends with exit code 13.
2. A host that holds the thread up does not end the guest: the thread is stopped or
   traced, gets no CPU, or waits in a call of the host that is no futex. The rounds
   count and not the time, so a stop of all processes does not count. A host that does
   not name the call (gVisor): only the marks of the kernel for its own futexes count.
3. `vm/README.md`: the exit code.
4. The boot check `standstill`: a CPU that never comes back (`um.stand_still`).
5. The boot check `stophandoff`: the host stops the process that a guest CPU leaves, in
   the middle of the hand-over (`um.stop_handoff`). The watcher ended a healthy guest
   before the leaving thread had woken the next one (3 of 3 with a script that searches this
   moment), and before it had given back its claim (one run of the boot check).
6. The watcher asks the host about each process of the guest before it blames the guest. A
   guest CPU waits for a thread that is no guest CPU in the hand-over, in `um_claim()`,
   `um_gs_begin()`, a fork, for the zygote, and for `um_list_lock`.
7. Nothing comes after the line `um: host: ...` when the guest ends with 15 (`inproc/0126`
   and `0147`). A thread that is asked for its stack now says so after it has printed it, and
   `os_out_last()` drops what other threads print from then on.

## Prove

```sh
kernels/linux/build.sh uml-inproc boot   # standstill: exit 13, and the kernel names the function
                                         # stophandoff: a CPU that the host holds up does not end the guest
```

2026-12-24, 7.4, 4 host CPUs. The boot check passes. With `um.stuck_end=15` the exit code
was 13 after 29 s of life, and no process was left. With `um.stuck_end=0` the same
machine stood still until it was killed.

A healthy guest with four busy loops, `um.stuck_end=60`:

| What the host does | Time | Guest | Lines |
| --- | --- | --- | --- |
| SIGSTOP to all processes | 300 s | goes on | none |
| all processes run 5 ms of 100 ms (SIGSTOP and SIGCONT) | 150 s | goes on | none |
| SIGSTOP to one process | 170 s | goes on | the host holds up guest CPU 1, state T |
| gdb on one process | 150 s | goes on | the host holds up guest CPU 0, state t |
| gdb on the first process | 150 s | goes on | none |
| 4 busy loops on each CPU of the guest, whose class is `SCHED_IDLE` | 150 s | goes on | the host holds up guest CPU 0, state R |
| 40 lists of all tasks on the console (SysRq T) | 20 s | goes on | none |
| nobody reads the pipe of the console, and 9 such lists | 150 s | goes on | none |

The first form ended the guest with gdb on one process: CPU 0 spun for a lock that
the CPU in that process had. So no guest ends while the host holds up any of its CPUs.

2026-12-25, the last line, on a hosted machine with an AMD EPYC 7B12: the check "few
processes" with kernels whose printer of a stack takes 20.1 to 21.0 ms before its first
line. The watcher looks each 20 ms, so the stack comes just after the host line then. With
no delay, or 1 ms, the fault does not show in 14 rounds.

| Kernel | Rounds | With one or two lines after the host line |
| --- | --- | --- |
| before the repair | 16 | 7 |
| with the repair | 20 | 0 |
| only `os_out_last()`, and no wait for the stack | 20 | 0 |

2026-12-25, `vm-state save` of a guest with 4 CPUs that writes and syncs all the time, `um.stuck_end=15`,
on a leased machine with other load: 20 saves in 48 s, the guest ended with 0, and the watcher
wrote no line. The restored disk is clean (`e2fsck -fn`).

Left: a quota in `cpu.max` of 5 %. The leased machines let nobody set one.

# T-209: uml-inproc: two faults of requests between threads, found by reading

**Source:** T-207, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

1. SIGUSR1 can arrive while the thread handles a fault of vmalloc memory. The
   handler finds the thread on its signal stack and leaves the request in
   `pending`. The fault handler returns to code that can have interrupts on and does
   not look. A later request of the same kind sends no signal. The CPU takes
   none until it switches interrupts on the next time.
2. `um_spawn_thread()` puts the block back into `hp->spare` when the host refuses
   `clone()`. When another CPU has put a block there meanwhile, that one is lost, and
   `hp->coming` stays one too high. That process then gets one thread
   less than it needs, and a CPU that waits for the last one waits for ever. The host
   must refuse a thread first (T-099).

## Premise

The first one is measured: a counter in a test kernel of 7.4 had 98 lost
requests half a minute after the boot, and about 7,700 with the window held open for
30 ms. The machine did not stand still. The kernel switches interrupts on all the
time, and then the CPU takes the request. A CPU that computes in the kernel takes
it late. It would stay only when the CPU waits for another one with interrupts on,
and that one waits for this CPU. The second one is by reading.

## Approach

1. `inproc/0127`: the handler holds up the kicks while it maps the memory, and sends
   one to itself for what is pending.
2. `inproc/0150`: `hp->spare` is a list. A block that got no thread goes back into it and
   still counts in `coming`, and the next signal makes a thread for each block.

## Prove

```sh
cat /sys/module/um/parameters/d_lost   # a test kernel with the window held open: above 0 before, 0 after
kernels/linux/build.sh uml-inproc boot   # turns (blink): the limit of the host goes and comes back each 20 ms
```

## Done

2026-12-25. The first fault: `inproc/0127`, in `vm-20261225-dac5838`. The second one is shown now, and not only
read. One program of 8 threads on 4 guest CPUs, and a limit of processes that goes and comes back each
20 ms: without `inproc/0150` 3 of 12 guests ended with 13, long after the host had room again. The watcher
said `users 5 threads 2 coming 2 asked 0`: a CPU waited for a block that was lost. With the patch 5 of 5 pass.

# T-210: No check of podos runs a UML kernel on a host that refuses things

**Source:** GitHub `PodUtils/podvm#801`, and the tests that two launchers make before each start, 2026-12-24
**Category:** defect
**Milestone:** M3
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

The boot checks run on hosts that allow everything. The users run the UML kernels
in notebooks, containers with no root and sandboxes, and find the faults first.
A kernel that cannot run there ended in another way each time, so each launcher
has tests of its own.

## Premise

`kernels/linux/boot/hostrows.sh` on the kernels of runs 51640988184 and
51637018433 (one host with a rootless Docker, no cgroups):

| Host | What the kernels did |
| --- | --- |
| root read-only, or no `/dev/shm` | exit code 1 and no line |
| each tmpfs with `noexec` | exit code 1, `Operation not permitted` |
| no memory that is writable and executable (`PR_SET_MDWE`) | SIGSEGV and no line |
| no `seccomp()`, `close_range()` (`uml`), `execveat()` | a panic of init, and a process that did not end in 60 s |
| 20 processes | `uml-smp`, `uml-inproc`: no end in 60 s |

A Docker with its defaults, the refusals of a Colab runtime, a first process that
collects nothing, and refused `memfd_create()`, `sched_setaffinity()` or
`personality()` were no fault.

## Approach

1. `boot/hostrows.txt`: one line for each host, with what must come out. The guest
   works, or the kernel ends with one line and a fixed exit code.
2. The job `hosts` of `kernels.yml`.
3. The fixes: T-211, T-212, T-213.
4. `kernels/HOSTS.md`: the limits with their sources.

## Prove

```sh
kernels/linux/boot/hostrows.sh uml-smp .work/linux/out/uml-smp/linux .work/hosts ZIG
```

## Done

2026-12-24. The table has 31 lines. Before (run 51656366170, kernels of runs
51640988184 and 51637018433) 16 lines of 28 were red with `uml`, 29 of 58 with
`uml-smp`, 14 of 30 with `uml-inproc`. After: `uml` 28 of 28 and `uml-smp` 58 of 58
(run 51666003622), `uml-inproc` 30 of 30 (run 51667675836). The job takes 2 to 4
minutes for each target.

The table then found one more fault: a stub that the host refuses left its MM on
`mm_list` (Linux 7.4 has the fault, T-150). A guest at a limit of processes that the kernel
does not know stood still (`seccomp=on`) or ended with 11 after its power-off
(`seccomp=off`): the line `hidden-limit`, run 51674042776. With the fix (patch `0060`)
`uml` passes 29 of 29 and `uml-smp` 60 of 60 (run 51674053522); `uml-inproc` passes the
line without it.

# T-211: A UML kernel does not say what the host refuses

**Source:** T-210, T-158 and the launchers of GitHub #76, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

There was no list of exit codes for all UML kernels: a panic gave 134 with `uml`
and `uml-smp` and 11 with `uml-inproc`, and `noreboot` gave 0 for a reboot. A
refusal of the host had no code and mostly no line.

## Premise

Read in `arch/um/os-Linux/start_up.c`, `mem.c` and `util.c`, and seen in the table
of T-210.

## Approach

1. Patch `linux-7.4/0130`: `exit_codes.h`, 10 for a reboot with `noreboot`, 11 for a
   panic.
2. Patch `linux-7.4/0131`: `os_host_check()` tries each need of the mode. 14: the
   host refuses it, 15: the host has too little of it, with the line
   `um: host: NEED: ...`. `KERNEL --check-host` prints the tests for all modes.
3. The memory file is a memfd where no tmpfs has room for it (patch `0065`).
4. `uml-inproc`: the patches `inproc/0109` and `0110` without their own tests
   (they replace step 1 and 2 of T-158).

## Prove

```sh
kernels/linux/boot/hostrows.sh uml .work/linux/out/uml/linux .work/hosts ZIG
```

## Done

2026-12-24. Patches `0130`, `0131` and `0133` (the program had one segment with the
rights RWE, so a host with `PR_SET_MDWE` ended it in `execve()`). The CPU test of
`--check-host` names FSGSBASE in a QEMU guest with `-cpu max,-fsgsbase` (`mode inproc
refused: cpu`). XSAVE was not run: a guest with `-xsave` did not come up in 100 s.

# T-212: The CPUs of a UML guest do not follow the host

**Source:** GitHub #67, #76, and T-210, 2026-12-24
**Category:** feature
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

With no `ncpus=` a guest had one CPU. `nproc` of a container shows the CPUs of the
machine, not its quota, so a launcher that uses it gives too many. 
## Premise

`uml_ncpus` starts with 1.

## Approach

Patch `linux-7.4/0131`: the affinity mask and `cpu.max` (or `cpu.cfs_quota_us`) give
the CPUs, and `mem=` limits them. The words of the command line win. A default never
makes a guest worse: with fewer than 256 processes left it has one CPU, as before.

## Prove

```sh
kernels/linux/boot/hostrows.sh uml-smp KERNEL .work/hosts ZIG cpus-1.5 cpus-64 mem-96
```

## Done

2026-12-24. A first form also set `kernel.threads-max` below the limit of the host.
An independent review found it worse than before: threads that sleep need no process
of the host, the kernel threads did not fit (panics with limits of 50 to 70), and a
user that is not root got half. It is gone. More than 32 CPUs never booted
(`uml-inproc`): the per-CPU memory needed 8 MB in one piece (`inproc/0138`).

# T-213: uml-inproc uses one host CPU when it has more guest CPUs than the host

**Source:** The check of T-212 (T-121 saw the warning only), 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

With 8 guest CPUs on 4 host CPUs, 8 busy programs ran on CPU 0 of the guest and did
the work of 1.0 to 1.1 CPUs. With 4 guest CPUs they did 2.5 on the same busy host,
and `uml-smp` with 8 did 2.2 to 2.4.

## Premise

`um_host_cpu()` in `arch/um/inproc/user.c` calls `sched_getaffinity()` with no C
library, and the host writes 8 bytes of a set of 128. The rest is what the stack held:
CPUs that do not exist. So two guest CPUs on one host CPU are not seen, the masks do
not nest, `build_sched_domains()` warns and gives up, and nothing balances.

## Approach

Patch `linux-7.4/inproc/0136`: an empty set before the call, and guest CPUs on one
host CPU are threads of one core.

## Prove

```sh
kernels/linux/boot/hostrows.sh uml-inproc KERNEL .work/hosts ZIG cpus-8 cpus-8-quota
```

## Done

2026-12-24. 8 busy programs on 8 guest CPUs and 4 host CPUs do 99 % of the work that
they do with no guest, and 99 % with a CPU quota of 2 (run 51667675836). `uml-smp`:
98 % and 96 % (run 51666003622). A host with 8 CPUs and a quota of 2 was not at hand.

# T-214: A UML guest with no mem= gets 64 MB, and each launcher has a formula

**Source:** The formula for `mem=` in `vm/README.md` (GitHub #76), after T-212, 2026-12-24
**Category:** feature
**Milestone:** M2
**Priority:** P3
**Effort:** S
**Status:** open

## Problem

CPUs and threads of a UML guest follow the host (T-212). The memory does not: with
no `mem=` a guest gets 64 MB, and a launcher computes the size from what is free, the
limit of its cgroup, the CPUs and the kernel.

A second limit stays with the launcher: a limit of processes that the host does not
show. `fork()` in the guest then gives `ENOMEM`, not `EAGAIN`, because `copy_mm()`
knows no other error of `init_new_context()`.

## Premise

Read: `physmem_size` in `arch/um/kernel/um_arch.c` starts with 64 MB. `--check-host`
prints the memory that is left (`host memory`), which the formula needs.

## Approach

1. Measure the formula of `vm/README.md` again, for each kernel.
2. `mem=auto`: the kernel computes it from the numbers of `hostcheck.c`.

## Prove

```sh
kernels/linux/boot/hostrows.sh uml-inproc KERNEL .work/hosts ZIG   # a line with docker --memory
```

# T-215: A program under memory.max is killed while the swap has room

**Source:** The check `swapthp` on `uml` and `uml-smp`, 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

A program in a cgroup with `memory.max` gets the OOM killer although its memory could
go to a free swap device. Seen on guests with one CPU, in ptrace and in seccomp mode.

## Premise

`khugepaged` locks the `anon_vma` of a whole mapping while it makes a huge page.
Reclaim leaves each page alone whose `anon_vma` is locked, so it frees nothing, and
`try_charge_memcg()` calls the OOM killer after 16 rounds with no sleep. `khugepaged`
has nice 19 and does not run before that when there is one CPU.

`linux-7.4/0165` lets the task sleep for 10 ms before it tries again after a round
that freed nothing, but not for a huge page: its first form did, and the first touch
of each huge page at the limit took 0.3 s. Measured on 2026-12-25 with `swapthp` (192 MiB of huge pages,
`memory.max` 64 MiB, `khugepaged` busy), one CPU, two kernels that differ in this patch
only, runs that ended with an OOM kill:

| Mode | Without 0165 | With 0165 |
| --- | --- | --- |
| ptrace | 30 of 48 | 0 of 48 |
| seccomp | 26 of 48 | 0 of 48 |

With 2 CPUs and `khugepaged` as it is by default: 0 of 60 without the patch.

By reading, a busy program could keep `khugepaged` (nice 19) from running in the 16 waits when
there is one CPU. It did not happen in 8 runs beside three busy programs ("Done").

## Approach

1. Measure a build under a memory limit, and `swapthp` under QEMU with one CPU. Done.
2. Linux has this fault on each target. Drop the patch when a release of Linux passes
   the check.

## Prove

```sh
kernels/linux/boot/check.sh uml linux /tmp/w zig | grep 'swapthp:'    # oom_kill 0
```

## Done

2026-12-26, one CPU, kernels with `0165`, no OOM kill in any run:

| Load | Runs |
| --- | --- |
| `swapthp` (192 MiB, limit 64 MiB), `tcg-arm64` under QEMU | 12 |
| the same load, `uml-smp` | 12 |
| the same load beside three busy programs, `uml-smp` | 8 |
| three `g++` at once, limit 160 MiB, up to 512 MiB in the swap, `uml-smp` | 3 |

These runs have no counterpart without the patch; the table above has one.

# T-216: 0164 in uml-inproc: measure it again on a kernel with inproc/0134

**Source:** The measurement of `linux-7.4/0164` on `uml-inproc`, 2026-12-25
**Category:** measurement
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

`uml-inproc` does not have `linux-7.4/0164`, the barriers of native x86. With it most
operations gain, but fork+exec of the bench gets slower, and no cause is shown.

## Premise

Measured on GitHub runners (two AMD EPYC, one Intel Xeon), old and new in turns; the
two kernels differ in 0164 and 0165 only:

* Root on ext4, 3 runs: fork+exec 1.4 to 1.9 ms. With 0164 it took 10 to 13 % longer
  with 1 CPU in each run. With 4 CPUs: 22 % and 12 % longer, and on the Intel CPU no
  sure difference (-3 % [-11..+20]). 200 times `/bin/true` in a shell, 0.35 ms each: 6
  to 9 % shorter. `make` of Lua: up to 2 %
  shorter.
* The initramfs as root, 3 boots each (run 51712074942): no difference, 1.47 ms with
  both. So the effect needs something of the first case.
* Longer waits in `um_handoff()` and `um_claim()` do not help: 2.5 times the rounds (run
  51706427520), or waits in time, 150 and 60 us (run 51708904405).
* `um.trace=1` in the second case: each step of a start takes the same time in both
  kernels. 2.1 of 3.55 million cycles lie between `child:map` and `child:ready`: the
  new process fills the busy kernel memory, 2 blocks of 2 MiB (`um_map_hot()`,
  `MADV_POPULATE_WRITE`), and the guest CPU waits for it.

`inproc/0134` takes `um_map_hot()` out. The number of blocks came from samples of the
host, so it can have been another one in each kernel. Then the difference came with
`um_map_hot()` and not with 0164. That is not shown.

Another candidate, from the review of 0164 (a model with two processes on an EPYC, not
the kernel): `um_park_loop()` sets `parked` before the thread sleeps. A pin
(`sched_setaffinity()`) right after that takes 59 us on average, and 7 us when it
comes 2 us later. With 0164 the other CPU could see `parked` sooner.

## Approach

Compare `uml-inproc` with and without 0164, both with `inproc/0134`, the root on ext4.
When fork+exec is level, put 0164 into `uml-inproc.env`. When not, look for what
fork+exec waits for with `um.trace=1` in that case, and try a pin that comes later.

## Prove

```sh
kernels/linux/build.sh uml-inproc all && grep fork_exec "$PODOS_WORK/boot/uml-inproc/bench.txt"
```

## Done

2026-12-25. Two kernels with `inproc/0134`, with and without 0164 (run 51713620941):
fork+exec -2.5 % and -1.2 %. So the slower fork+exec came with `um_map_hot()`.
`uml-inproc.env` has 0164.

# T-217: uml-smp: an mfence in each barrier between the CPUs of the guest

**Source:** The comparison of `uml-smp` in ptrace mode with `uml` (T-160), 2026-12-24
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

`uml-smp` was slower than `uml` in most operations, also with one CPU.

## Premise

`arch/x86/um/asm/barrier.h` defines `mb()`, `rmb()` and `wmb()` only, so asm-generic
makes an `mfence` of each `smp_mb()`, `smp_load_acquire()` and `smp_store_release()`:
9048 in `uml-smp`, 16069 in `uml-inproc`.

## Approach

1. Give `smp_mb()`, `smp_rmb()`, `smp_wmb()`, `smp_store_mb()`, `smp_load_acquire()` and
   `smp_store_release()` the definitions of native x86. `mb()`, `rmb()` and `wmb()` stay.
2. Look at each place of `arch/um` that needs a store before a load, also between two
   host processes, and name them in the header of the patch.

## Prove

```sh
kernels/linux/build.sh uml-smp all && objdump -d "$PODOS_WORK/out/uml-smp/linux" | grep -cw mfence   # 7
```

## Done

2026-12-25. `linux-7.4/0164` takes the definitions of native x86 for `uml-smp` and
`uml-smp-bbr3`; 7 `mfence` are left. The header of the patch has the gains and names
each place that needs a full barrier. A second reader found no place without one.
`uml-inproc` has it since T-216.

# T-221: uml-inproc: a guest CPU writes to the disk itself, and another host thread takes it over when that lasts

**Source:** T-207, 2026-12-25
**Category:** feature
**Milestone:** M1
**Priority:** P2
**Effort:** L
**Status:** open

## Problem

Since `inproc/0132` each write to the disk goes to a host thread, because a guest CPU
that waits in the host hears no interrupt. Small commits pay for that: SQLite makes 0.70
to 0.75 of the commits that it made before, `pg_test_fsync` 0.63 (`kernels/README.md`).

## Premise

A guest CPU is no host thread: it moves between them. For a CPU in idle
`um_checkpointed()` already stores where it goes on, and `um_rescue()` lets its home
thread go on there when the host has ended the first one.

2026-12-26, what the thread costs. The same kernel of 7.4, one time with the write of the guest CPU itself as before
`inproc/0132` ("ceiling"). A leased machine with a quota of 4 CPUs, 4 guest CPUs, overlay, `barrier=0`, medians
of 5 rounds in turns:

| Load | `vm-20261218-b1258e1` | `vm-20261225-dac5838` | ceiling | ceiling to `vm-20261225` |
| --- | --- | --- | --- | --- |
| SQLite, 1 process | 2013/s | 1408/s | 2913/s | 2.07 |
| SQLite, 4 processes | 5571/s | 2871/s | 7308/s | 2.55 |
| 4 KiB and `fdatasync()`, 1 process | 29,453/s | 23,863/s | 33,038/s | 1.38 |
| the same, 4 processes | 113,833/s | 51,746/s | 133,036/s | 2.57 |
| 4 KiB with `O_DIRECT`, 1 process | 134,654/s | 198,903/s | 195,793/s | 0.98 |
| the same, 4 processes | 168,224/s | 125,030/s | 225,375/s | 1.80 |

The rounds differ by up to a factor of 2, and the order is the same in most of them. One write of 4 KiB with
`fdatasync()` has the same median with and without the thread (11 us). The loss is in the slow tenth, and where
the guest needs all CPUs of the host.

What does not help:

1. The guest CPU waits for the thread, first in a loop and then asleep, 1 ms at most: SQLite 1.24 and
   0.93 of `vm-20261225`, 4 KiB and `fdatasync()` 0.78 and 0.66, `O_DIRECT` with 4 processes 0.46. A wait
   takes the CPU from the thread or from the other programs.
2. `RWF_NOWAIT`. The kernel asks for it with each small write already, until the host says one time that it
   cannot. By the sources of Linux 5.10, 5.15, 6.1, 6.6, 6.12, 6.18 and 7.4, for writes into the page cache:

   | The host file system | |
   | --- | --- |
   | XFS, btrfs | yes in 6.1 and later, not in 5.10 and 5.15 |
   | ext4 | EOPNOTSUPP in all of them |
   | overlay, tmpfs | EOPNOTSUPP: they do not say that they can (`FOP_BUFFER_WASYNC`) |

   Asked on Linux 6.18: overlay and tmpfs refuse it. So containers and hosted notebooks have nothing of it.
3. `io_uring` was not run. The host tries the same without a wait first, and then uses a thread of its own.

## Approach

A take-over, with a hard limit of 5 ms for the wait (decision C8). It needs a time of its own.

1. Before the write the guest CPU claims a second thread of the process that it is in. Without one the write
   goes to a disk thread as now. A process gets its second thread after some small writes of its
   own, and a kernel thread uses the home thread of the CPU. A CPU that is at home has no other
   thread: disk thread.
2. The CPU saves the vector registers and its context, as `um_checkpointed()` does, with interrupts off. The write
   runs on the stack where the host thread parks, not on that of the task: the task goes on while the
   write still runs. `running` of the thread is 0 meanwhile, so that a kick only leaves its request.
3. The timer thread looks at each CPU at its tick. One that is in the host for more than 1 ms goes
   on with the second thread, after the call, with "the request is on its way". One atomic exchange decides
   who was first.
4. The first thread comes back from the write, sees that it has lost the CPU, ends the request as a disk thread
   does, and leaves the process with `um_park()`, which can be the last one in it.
5. After a take-over no CPU writes by itself for a time that doubles, 1 s at first.
6. The reaper must know the state "in the host": a process that the host ends there ends the guest, as now for
   a CPU in the kernel.
7. Open: a process with two threads is not used again for the next program (`um_hp_reusable()`), so an
   `exec` after it costs more. Measure `fork_exec`.

What can go wrong: two host threads for one guest CPU, a stack that both use, a claim that nobody gives
back. Each needs a window that a test holds open, as in T-207.

## Prove

```sh
kernels/linux/build.sh uml-inproc boot   # helddisk stays green
```

`pgbench`, SQLite and `pg_test_fsync` in turns against the ceiling: not more than 15 % slower. And the windows of T-207 held open again, with one more between the
write and the exchange.

---

# T-222: UML: calls of the host that can wait and that a guest CPU still makes

**Source:** T-207, 2026-12-25
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** open

## Problem

A guest CPU that waits in the host without a signal holds up all others (T-207).
Patches `0140`, `inproc/0132` and `inproc/0141` moved the writes to host threads.
These calls are left:

1. hostfs: open, close, read, stat, readdir, and the changes of names and modes. A
   read waits for the disk of the host, and a create or a rename for its journal.
2. The disk of `uml-inproc`: `preadv2()` with `RWF_NOWAIT` starts the readahead of the
   host when the page is not in its cache. That can sleep for a request of the
   disk or for a block of the file system.

## Premise

Both are from reading the code. No standstill of this kind is recorded.
`um_host_run()` of `0140` lets a host thread make a call while the task sleeps.
These calls of hostfs come from a task that may sleep.

## Approach

A change of the test `hostjob` that was not finished is `drafts/T-222-hostjob-test.diff` on the branch `wip/drafts-20261226`.

1. Give `read_folio` of hostfs a readahead of up to 1 MiB in one call, and let a host
   thread make it. A page for each call would cost as much as for the writes.
2. Then open, stat, readdir and the changes of names. Measure `find` and `tar` on a share.
3. For the disk: no flag of `preadv2()` forbids the readahead. Measure what it costs when
   a thread makes each read that misses, with `cachestat()` before it.

## Prove

```sh
kernels/linux/build.sh uml-inproc boot   # hostjob, with a host whose reads are slow
```

---

# T-223: uml-inproc: 64 writes that wait for room on the host keep each discard out

**Source:** T-207, 2026-12-25
**Category:** defect
**Milestone:** M1
**Priority:** P3
**Effort:** M
**Status:** open

## Problem

When the file system of the host is full, a write of the guest waits until there
is room. A discard gives room. Patch `inproc/0132` lets a discard go before the
writes, on a thread of its own. But each request needs a tag of the block layer
first, and writes and discards share 64 tags. When 64 writes wait, they have all
tags. The discard waits for a tag, so it does not get to the threads, and the
guest cannot make the room itself.

## Premise

The check `diskfull` with other sizes, the host without room for 8 s:

| writes in flight | the discard |
| --- | --- |
| 8 x 256 KiB (32 requests) | 25 ms |
| 8 x 1 MiB (128 requests) | 7207 ms: as long as the writes |

## Approach

1. Keep tags free for discards. The block layer gives a queue of its own only to
   reads and to polled requests (`HCTX_TYPE_READ`, `HCTX_TYPE_POLL`).
2. Or give back the tag of a write that waits for room: end the request in the
   driver, and submit its data again when there is room.

## Prove

```sh
kernels/linux/build.sh uml-inproc boot   # diskfull, with writes of 1 MiB
```

# T-224: No check says that upstream has a patch of podos (GitHub #80)

**Source:** GitHub #80
**Category:** feature
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

Linux 7.4 had four fixes of the series of `uml-smp`, and QEMU 11.2.0 had one
of `qemu-pcache`. A patch of a commit that the new version has can still apply
forward, so the build does not tell. Ask 2 of GitHub #80 wants a step that
tries each patch in reverse on a new upstream version.

## Premise

Read on 2026-12-25: `kernels/linux/check-patches.sh` checks the patch lists of
the targets, not upstream. `scripts/check-pins.sh` fetches no file of a tree.

## Approach

A script of its own, `scripts/check-patches.sh`, a step of the job `pins` of
`.github/workflows/ci.yml`. It tries each patch in reverse on the pinned and
on the newest upstream version of each tree with patches. It fails for a patch
that the pinned version has, and it has another exit code for a version that it
could not fetch.

## Prove

```sh
scripts/check-patches.sh   # exit 0, "0 in upstream" for each pinned version
```

## Done

2026-12-25. Runs on a Linux 6.18 test machine, of all names:

* Exit 0 in 160 s. 0 patches in a pinned version: qemu 11.2.0 (5, and with the
  variants 18 and 6), linux 7.4 (181), lkl (2), passt (9), unkernel (22),
  the Linux patches of the unkernel bundle (17), pahole 1.32 (2). 0 patches in
  the head of lkl, passt, unkernel and Linux. No newer tag than the pin for
  qemu, Linux and pahole.
* With the upstream commit `ecd11d50eec4` of Linux 7.4 added to the list of
  `uml`, and the commit `6b5c644ccbed` of `lkl/linux` added to the patches of
  lkl: each is reported, exit 1. Without them: exit 0.
* With git.kernel.org set to a host that does not exist: `NOT CHECKED`, exit 2.
* Two added patches that pahole 1.32 has, the second on the lines of the first:
  both are reported (the first does not go off alone).

A patch that upstream has with another text is not found: read upstream for it.

# T-225: um x86: arch_fixup() reads the exception table in an old form (GitHub #79)

**Source:** GitHub #79
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

`arch/x86/um/fault.c` had its own entry of two longs. The entries of x86 are
three `int`, each relative to its own field. A fault of the kernel at an
instruction with an entry went on at a wrong address. The issue asks for
`asm/extable.h` with the relative fixup address, a check that the include
works there, and a test that faults at an entry in `uml` and `uml-smp`.

## Premise

Read on 2026-12-25: `linux-7.4/0051` is in the lists of `uml`, `uml-smp`,
`uml-smp-bbr3` and `uml-inproc`, and `kernels/linux/boot/check.sh` requires
the line of its self test for the first three.

## Approach

`linux-7.4/0051` (in main before this entry). Each ask:

* The private structure is gone. `fault.c` includes `asm/extable.h`, and it is
  a file of the kernel side now (no longer in `USER_OBJS`).
* The fixup address is `&fixup->fixup + fixup->fixup`. It goes to the mcontext
  that the host resumes: the registers that the issue writes to had no effect.
* `segv()` asks the table before each panic.
* `arch_fixup_test()` faults at entries at each boot and panics on a wrong
  result. `uml-inproc` calls the same `arch_fixup()` from its own handler.

The field reports of the issue are of GitHub #69: their author withdrew them.

## Prove

```sh
kernels/linux/build.sh uml all       # boot check: the line of the self test
kernels/linux/build.sh uml-smp all
```

## Done

2026-12-25. Commit: `linux-7.4/0051`, in main before this entry.

* Green: run 51697497414 of `kernels.yml` (commit `d80c36bd`): the boot checks
  of `uml`, `uml-smp`, `uml-smp-bbr3` and `uml-inproc` pass; the first three
  require the line of the self test.
* Green and red on a test machine: a `uml` kernel prints
  `UML exception table: self test passed`. With the call of `arch_fixup()` in
  `segv()` turned off, the same kernel stops with
  `Kernel panic - not syncing: Segfault with no mm`.

---

# T-236: um_free_irq() frees an entry that the handler of SIGIO can still have

**Source:** the review of `linux-7.4/0127`, 2026-12-25
**Category:** defect
**Milestone:** M1
**Priority:** P3
**Effort:** S
**Status:** done

## Problem

`um_free_irq()` frees the `irq_entry` of a file. CPU 0 can be in `irq_io_loop()` at that
moment, in the softirqs of `irq_exit()`, and writes to the entry after that. Each time that the
network connects again (`0127`) it goes this way.

## Premise

By reading, on Linux 7.4 as it is. It never showed: 0 of about 530 connections in the review,
and none in 1000 times down and up with the window widened to 5 ms, so something on the CPU
that frees may wait for the handler. A repair with `kfree_rcu()` was written, and in one early
build with it 488 of 965 `ip link set up` failed, with no cause found.

## Approach

1. Find what makes the freeing CPU wait, or show that nothing does.
2. Keep the entries and use them again for the next file, or free them after a grace period in
   which the handler counts as a reader.

## Prove

```sh
# udelay(5000) after do_IRQ() in irq_io_loop(), slab_debug=FZPU, ncpus=2: a peer floods the
# bess socket, and a program on CPU 1 sets vec0 down and up: no "Poison overwritten"
```

## Done

2026-12-25. `linux-7.4/0170`: an entry is never freed; the next file takes it. With the
window `uml-smp` without it wrote to freed entries in 2 of 2 runs ("First byte 0x1
instead of 0x6b"), and with it there was no report in 391 times down and up.

Step 1: when the network connects again by itself, the work that closes the device runs on
CPU 0, after the handler. A `down` on another CPU, while packets come, has no such order.
`kfree_rcu()` cannot help: the handler reads its events before `irq_enter()`, where RCU
does not watch an idle CPU.

# T-241: uml, uml-smp: an event of the host gets lost when the handler of SIGIO runs inside itself

**Source:** the review of `linux-7.4/0170`, 2026-12-25
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

The handler takes up to 64 events of the host into one static array. The softirqs after an
interrupt run with the interrupts on, so a second SIGIO can run the handler inside itself,
and it writes over the events of the first run. The host reports each event one time.

What a user sees: a reply of the network that has arrived is not seen until the next frame
comes. A guest that waits for that reply alone stands still until somebody sends again.
A disk request can wait for 2 s and a call for the host for 0.1 s, until the look of
`0122` and `0140`. The lost event can also be that of the console or of a power-off by
SIGTERM; nobody looks again there.

## Premise

Linux 7.4 as it is, and 4.17: each podos release of `uml`, `uml-smp` and `uml-smp-bbr3`.
`uml-inproc` does not have it: its I/O thread waits for the end of the handler.

## Approach

Each run of the handler has its own events, on its stack.

## Prove

```sh
kernels/linux/boot/lostio.sh uml-smp linux /tmp/w zig ncpus=2 seccomp=on
```

## Done

2026-12-25. `linux-7.4/0175`. A kernel that counts lost 13 of 384,345 events in 2 minutes with
150 frames in a second, and 521 of 1,703,660 under a flood, with nothing slowed down. With
3 ms more in each poll: 25 of 15,477 without the patch, 0 of 20,544 with it. The check
`lostio` of the boot check: 5 of 613 replies were seen with the next frame only on the
released `uml`, 2 of 824 on `uml-smp`, and 0 of 12,995 with the patch.

It can be the cause of stand-stills that nobody could explain. That is not shown for one of them.

# T-242: uml-smp: a write to a hostfs share was still open after 5 s, on a kernel that waits in each poll

**Source:** the runs with a window for T-241, 2026-12-25
**Category:** measurement
**Milestone:** M1
**Priority:** P3
**Effort:** S
**Status:** open

## Problem

A program writes 4 KiB to a hostfs share and calls `fsync()`, again and again. In some runs one
such round had not ended after 5 s, while the rest of the guest went on.

## Premise

Seen only on kernels with `udelay(3000)` at the start of `vector_poll()`, with `ncpus=2
seccomp=on`, on a host with 5 CPUs and a load of 9 to 13: 3 of 6 runs of 25 to 30 s. One of
the 3 was a kernel with `linux-7.4/0175`, so the lost events of T-241 are not the cause there.
Not seen with one CPU, nor in 12 runs of 40 to 60 s without the wait.

Likely, not shown: the softirqs keep CPU 0 for most of the time, and the writer or the thread
that ends its call is on that CPU. `0140` looks at the call each 100 ms, but from the task
that waits, so it needs that CPU too.

## Approach

1. Make the kernel with the wait, run the case, and print the stack and the CPU of the
   writer when a round takes 5 s (`/proc/PID/stack`, `sysrq-t`).
2. When it is starvation: close this entry. When the call has ended on the host and the
   waiter does not see it: repair `hostjob.c`.

## Prove

```sh
# udelay(3000) at the start of vector_poll(); a peer that sends 3 frames each 20 ms to each of
# two interfaces, and lostio-init.c with a print when a round of writer() takes 5 s
kernels/linux/boot/lostio.sh uml-smp linux /tmp/w zig ncpus=2 seccomp=on
```

# T-238: The checks of the hostfs shares never ran on gVisor

**Source:** T-141 (GitHub #77), 2026-12-25
**Category:** chore
**Milestone:** M1
**Priority:** P3
**Effort:** S
**Status:** open

## Problem

`boot/hostfs.sh` shows that nothing leaves a share, on plain Linux only. The host calls that
hold a share together (`openat2()` with `RESOLVE_*`, or what the kernel does without it) go
to gVisor in a sandbox, and nobody has looked at their answers there.

## Premise

Not measured. `gvisor-check.sh` boots the disk with a share for the seed, and that works.

## Approach

Run `hostfs.sh` for `uml-smp` in the job `gvisor` of `kernels.yml`. Where a rule fails, the
kernel must refuse the share there.

## Prove

```sh
kernels/linux/boot/gvisor-check.sh uml-smp KERNEL WORKDIR ZIG    # hostfs: pass
```

# T-239: A machine state never moved between two hosted notebooks

**Source:** T-088 (GitHub #46), 2026-12-25
**Category:** measurement
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

`vm-state` saves the disk of a machine at one host and restores it at another. The test
(`vm/state/check.sh`) plays both hosts on one GitHub runner. The case of GitHub #46 is two
runtimes of Google Colab, one after the other, with a store between them.

## Premise

Not measured. On one host the restored disk has 0 blocks of difference, with `uml-smp`, `uml`
and `uml-inproc`.

## Approach

1. Save a machine that runs on one runtime (`--still`), copy the state to a store, restore it
   on a second runtime, and boot it there: Docker containers, a database, a login.
2. The same with a COW on two hosts, each with its own prepared base (`images/uml-base.py`).
3. Write down the time and the size of the first save and of a later one.

## Prove

```sh
vm/state/check.sh KERNEL PASST IMAGE.ext4.zst VM-STATE WORKDIR    # one part on each host
```

## Done

2026-12-29: One state moved between two vendors with `vm/state/check.sh` (release `vm-20261226-54e6f35`, kernel
`uml-inproc`). Host A (Intel Xeon, `save`): 10 saves with a stop of 45 to 637 ms, the first read all (25.5 s in all, 175 MiB),
the next ones by the map; the disk grew to 13 GiB during 8 more saves; 227 MiB held at generation 19. The state (76603076 bytes
as `tar.gz`, SHA-256 `39f158f1d8fa3fb5ce6dd1f2d60da528e82a2046010f0f53393a2e9d9bf8b9c1`) went through a PC by `ssh cat`,
4 min 48 s (about 0.27 MB/s). Host B (AMD EPYC 7B12, `restore`): generation 19 restored in 1569 ms, login after 6 s,
322 transfers and 192 files right, a save of the changed machine and a save while it was off: the state of 235M restores to the
same bytes. Result: pass, rc 0. The way back, Xeon from EPYC: host A (EPYC 7B12) made 13 saves with a stop of 13 to 20 ms (generation 24, 275 MiB held); the state (87056152 bytes, SHA-256 `63f3f97958ae308df2afc3c83b30225628a8dba959e2d195fdc6f04d1c4a6915`) went by `ssh cat` in 13 min 22 s. Host B (Intel Xeon 2.20GHz) restored generation 24 in 5415 ms, login after 17 s, 1790 transfers and 201 files right; the state of 282M restores to the same bytes. Result: pass, both directions. Not run: a COW with two prepared bases (step 2).

# T-232: No image of podos has a browser, or Docker for a box of its own

**Source:** PodUtils/podinit#6 (requirement 4), 2026-12-06, and GitHub #3
**Category:** feature
**Milestone:** M2
**Priority:** P2
**Effort:** M
**Status:** partial

## Problem

podinit asks for two variants of `agent-box`: `+browser` (Chromium and what it needs, for
tests with a page) and `+dind` (Docker with compose and buildx, in the box). podos has
answered neither.

## Premise

podinit#6 names the packages of `+dind`: `docker.io`, `docker-cli`, `docker-compose`,
`docker-buildx`, `iptables`, `kmod`. All but compose and buildx are in `agent-box` already. It
names no package of `+browser`.

A box that is itself a container without root has only the ids below 65536, and parts
of its `/sys` are covered. Debian gives a user the ids from 100000, and `runc` cannot
mount `/sys` there. So Docker without root needs another range and `crun`.

## Approach

1. `agent-box-browser` and `agent-box-dind`: one layer each on `agent-box`. `podos-docker` starts
   Docker in a box with no systemd, and says why when it cannot.
2. A smoke test in the build (`images/boot/browsersmoke.sh`, `dindsmoke.sh`), in a booted guest
   (`smoke-uml.sh`), and in a container with no `--privileged` (`dind-container.sh`).
3. Both in `images.yml`, `release.yml`, the image manifests and the set descriptors.
4. What an answer of podinit can change: the name of a tag, a package more in a list
   (`images/layers/browser.list`, `dind.list`), or `xvfb` for a browser with a window.

## Prove

```sh
gh workflow run images.yml -f images="agent-box-browser agent-box-dind"
```

## Done

2026-12-25, on x86_64 with Linux 6.18, in a container of a Docker without root. Sizes for amd64:

| | OCI archive | erofs | ext4.zst | The layer |
| --- | --- | --- | --- | --- |
| `agent-box`, before and after | 608 MB | 908 MB | 511 MB | |
| `agent-box-browser` | 913 MB | 1339 MB | 769 MB | 304 MB |
| `agent-box-dind` | 661 MB | 984 MB | 556 MB | 52 MB |

The OCI archive of `agent-box` has the SHA-256 of the release `podos-20261225-013ed82`. Half
of the browser layer is Chromium; `libgbm1` brings Mesa and LLVM.

In a guest of `uml-smp`: Chromium with its sandbox prints a page whose script ran and makes a
picture; Docker builds, runs and composes as root, without root with `runc`, and
without root with a covered `/sys` with `crun`.

Two builds of each root have the same SHA-256. Run 51827686706 (amd64 and arm64, green) also shows
Docker as root in the build container, and Docker without root in a container with no
`--privileged`, on both. Its OCI archive of `agent-box-browser-amd64` is the one of the other host,
byte for byte. That container test failed first: the setuid `newuidmap` of Debian needs
`CAP_SYS_ADMIN` there, so the image gives it the file capability `cap_setuid`.

Open: a release with both, and the answer of podinit. Not run: the rungs `tcg` and `kvm`.

# T-230: UML: a write-back for hostfs, so that small writes on a share are fast again

**Source:** T-207, 2026-12-25
**Category:** feature
**Milestone:** M1
**Priority:** P2
**Effort:** L
**Status:** open

## Problem

`write()` of 4 KiB on hostfs of `uml-inproc` gives 492 MB/s on ext4, and gave 917 before
`0140`. `cp`, compilers and programs that write a log into a shared folder feel that. Each
`write()` goes to a host thread, and the program waits until the host has the bytes.

## Premise

1. A guest CPU must not write itself: the host can hold it up for a minute (T-207).
2. The copy into the page cache of the host takes 3 to 5 us. To hand the write over and to
   hear of its end takes longer than that.
3. Larger pieces cost less: 1 MiB in one call gives 1579 MB/s, and gave 930 before.
4. Both sides look up to 50 us before they sleep. That gave 492 MB/s in place of 40, but
   single rounds go from 178 to 880, and with a quota of 1.5 CPUs or a busy host it is less. A look of the
   thread alone made `uml-inproc` slower (40 to 25 MB/s).

## Approach

1. `write()` copies into the pages of the guest, marks them as dirty and returns.
   `hostfs_writepages()` already gives up to 1 MiB to the host in one call.
2. Write only the bytes that the guest has written, and not whole pages: the host can use
   the same file. So keep the range of each dirty page, or read the page before the first
   write into it.
3. Flush at `close()`, `fsync()`, `sync()`, a truncate and a rename, before an `mmap()`
   and a lock of the file, and after some milliseconds without a write.
4. Say what the host sees when: today it has the bytes when `write()` returns. Then it
   has them at `close()`, or after that time. A program of the host that follows a log sees it
   that much later.
5. An error of the host (no room, a quota) comes at the next `write()`, `fsync()` or
   `close()`, and not at the `write()` that made it.
6. The way of today, each write at once, stays the default. A word of the share (`writeback`) turns the write-back on, for
   a share that only the guest writes.

A first write-back was written and measured on 2026-12-25 (patch `0183`, commit `655e7d6e`: 234 MB/s on
`uml-inproc`, 291 on `uml-smp`) and taken out again before a release. Two readers found what a next one must do:

* An append of a guest program (`O_APPEND`) takes its place at the `write()` and reached the host up to a
  second later: bytes that the host appended meanwhile were lost. The host must place it.
* The host cuts the file while bytes wait: they came back behind the cut. Two mounts of one directory wrote
  in another order than the programs.
* After an error only the error is kept, not the bytes; a rename over the good file goes on when the flush
  of the new one has failed.
* A writer that has chosen to wait can make a page dirty after the last pass of a shutdown.
* An earlier page of a file that grows can go out after a later one.

So the present way stays the default for each share, and a write-back is a word of the share
(`writeback`), for one that only the guest writes.

## Prove

```sh
kernels/linux/build.sh uml-inproc boot   # hostjob: files, held
```

And 4 KiB with at least half of the speed without `0140`, on ext4, in turns.

# T-231: uml-smp: a program that forks and gets signals can end with SIGSEGV, and init with it

**Source:** Run 51687237931 of `kernels.yml`, 2026-12-25
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

The boot of `uml-smp` with 4 CPUs died one time at the start of the check `threads`:
"Attempted to kill init! exitcode=0x0000000b". A loop of that boot met it again in 1 of
248 boots without `uml_threads=` and in 0 of 248 with it.

## Premise

`maybe_map()` in `arch/um/kernel/skas/uaccess.c` handles a page fault, and then looks at the
page tables one time more. When another thread forks between the two, the page is
read-only again, for the copy on write. The copy to the program then failed. A system
call gave `EFAULT` for good memory. For the frame of a signal the program got SIGSEGV with
no message. The second look asks for a writable page since patch `0030`, so each release
with that has the fault: the released `uml-smp` ended a test program in 1 of 12 and 1 of 3
rounds. A load on the host makes it more frequent.

`uml-inproc` does not have it. The futex functions run with page faults switched off, and
their callers try again.

## Approach

`linux-7.4/0151`: fault again until the access works, the fault is a real one, or the task
is killed. `um.test_fault_us=` waits after each fault, for the check. `linux-7.4/0152` is the
same for `uml`, whose file differs; there the check sleeps.

## Prove

```sh
kernels/linux/build.sh uml-smp boot   # forkframe
```

2026-12-25, a leased machine, `um.test_fault_us=1000`, 2 and 4 CPUs. A kernel that gives up
after the second look: the program died after 7 to 18 forks in 4 of 4 runs, and reads
failed. With `0151`: 6,000 to 14,000 forks in each of 4 runs, no error. A second worker
had the same with a delay of its own. `uml` with one CPU, where the check sleeps: the twin
that gives up died after 5 and 49 forks; with `0152` 2,792 and 2,917 forks, no error.

## Done

2026-12-25. `linux-7.4/0151` (`uml-smp`, `uml-smp-bbr3`) and `linux-7.4/0152` (`uml`),
released in `podos-20261225-013ed82` (run
51774233266, commit `013ed82e`). The check `forkframe` of the three boot checks: `0 reads
failed or were short, the program ended with 0`. The red and green runs are under `## Prove`.

# T-233: UML: the program at the other end of the network socket can be updated under a running guest

**Source:** A consumer, 2026-12-25
**Category:** feature
**Milestone:** M2
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

When passt ended and started again, the guest had no network until somebody set its interface
down and up. The kernel log said `sendmmsg err=-32`.

## Premise

After an error of a call of the host the vector driver stops the interrupts of its FDs and gives
`NETDEV_TX_BUSY` for each packet. Nothing connects again. The end of the file of a
`SOCK_SEQPACKET` socket looked like empty packets. A guest with one CPU stood still in the check,
until its time limit.

## Approach

`linux-7.4/0127`, for the `bess` transport: a work item takes the carrier away, closes the FDs
and tries to connect one time in a second. The kernel log has one line when the peer goes and one
when it is back. The other transports stay as they were. `ip link set up` still fails when no
peer listens. passt patch `0008` is about a connection from the same process while the old one is
still there; a passt that starts new does not need it.

## Prove

```sh
kernels/linux/build.sh uml-smp boot      # vecnet (vecpeer.c)
kernels/linux/build.sh uml-inproc boot
```

## Done

2026-12-25, two leased machines, `uml-smp` and `uml-inproc` with 2 CPUs. passt ended 3 times and
started at once, with a new inode each time. Without `0127` no new TCP connection worked in the
16 s after the first end. With it the gaps were 1.0 to 1.3 s. passt away for 30 s: a gap of 30.7
to 31.1 s, in 6 of 6 boots with 1, 2 and 4 CPUs. passt killed while the send queue was full: 18 of
18 times the network came back, in at most 2.4 s, of which 1 s is the stop before the kill.

# T-234: UML: the guest panics when the network peer takes no packets for half a second

**Source:** The check of T-233, 2026-12-25
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

"BUG: failure at lib/dynamic_queue_limits.c:99/dql_completed()!" and a panic, when passt was
stopped for 2 s while the guest sent UDP at full speed. The released `uml-smp` (podos-20261216)
and `uml-inproc` (vm-20261218) did it in 8 of 8 boots with 2 CPUs. With TCP alone it did not show
in 10 boots.

## Premise

The driver counts the bytes in its send queue wrong in three places. The work after a TX timeout
(0.5 s) sets the count to 0 with packets in the queue: the panic. A packet that the full queue
drops is counted with another lock than the packets that go out: counts get lost, and 1.5 to
4.5 MB stayed in flight after a flood of 9 s on `uml-inproc`. And a device that goes down leaves
the packets of its queue in the count; this one was found by reading.

## Approach

`linux-7.4/0128`: the driver has no TX timeout any more, because nothing is lost and nothing is to
reset; a drop takes the lock of the completions; and the close sets the count to 0. The statistics
(`ethtool -S`) take no lock now: with the new lock of a drop their order stopped an SMP guest for
ever. For older kernels, `vec=0` in the options of the
network device goes round it: no panic in 10 of 10 boots.

A peer that takes nothing for more than a second gives one line in the kernel log for each such
time, not one each second.

## Prove

```sh
kernels/linux/build.sh uml-smp boot      # vecnet (vecpeer.c)
```

## Done

2026-12-25, two leased machines. Without `0128` the case "reads nothing for 2 s" panics on
`uml-smp` and `uml-inproc` (2 CPUs), and a stop of passt panics `uml` in 2 of 2 boots. With the
first part alone, "stay in flight after a flood" is red on `uml-smp` with 2 and 4 CPUs. With
`0128` both cases are green on the three targets. The statistics beside a full queue: the guest
stood still in 9 of 9 boots of a first version of `0128` with a load made for it, and in 0 of 4
now; `vecnet` finds it on `uml-smp` and `uml-inproc`. Without the third part 92288 bytes stayed
after a down and up. 54 boots of that first version of `uml-smp` and `uml-inproc` had no
panic, with 1, 2 and 4 CPUs, UDP to the small peer and to passt and TCP through passt, and stops
of 1, 10 and 70 s; after UDP nothing stayed in flight. After a stop of 70 s some TCP connections
still wait 80 s later, with and without the patch: the guest doubles the time between its tries,
up to 104 s (`tcpi_backoff` 9). After 30 s they go on.

# T-290: docker load takes no OCI archive of podos

**Source:** the work on T-232, 2026-12-25
**Category:** feature
**Milestone:** M2
**Priority:** P3
**Effort:** S
**Status:** done

## Problem

`docker load -i agent-box-amd64.oci.tar` ends with "invalid archive: does not contain a
manifest.json" on a Docker 29.9.2 with its own image store. A person without `skopeo` or `podman`
cannot use the archive of a release offline.

## Premise

`docker load` wants the file `manifest.json` of the older format. It can name the blobs of
the OCI layout, so the archive grows by some hundred bytes. `images/boot/dind-container.sh`
adds it to a copy. The digest of the image does not change; the SHA-256 of the
archive does. `docker save` writes both forms into one archive.

## Approach

1. `images/tools/oci.py` writes `manifest.json` too, and `ocicheck.py` checks that both name the
   same blobs.

## Prove

```sh
docker load -i agent-box-amd64.oci.tar && podman load -i agent-box-amd64.oci.tar
```

## Done

2026-12-26: `oci.py` writes `manifest.json`, and `ocicheck.py` refuses an archive where the two do not
name the same blobs. A small archive loads and runs with Docker 29.9.2, and `skopeo` 1.18.0 reads the
same digest from it. Open: `podman load`, not run, and a release.

2026-12-29: The archive `agent-box-amd64.oci.tar` of release `podos-20261226-54e6f35` (608450560 bytes, with
`manifest.json`) loads on `podos-g1` with Docker 29.10.2 (`Loaded image: agent-box:debian13`) and with
Podman 4.9.3 (`Loaded image: localhost/agent-box:debian13`). Both exit with 0.

# T-218: Downloads of a build that have one source and no pin of podos

**Source:** The work on T-093, 2026-12-25
**Category:** feature
**Milestone:** M2
**Priority:** P3
**Effort:** M
**Status:** open

## Problem

`scripts/pins.py` knows the files and commits of the pin files. These downloads of a build
are not in it, and have no second source:

- the packages of Alpine that `hypervisors/qemu/container.sh` installs with `apk add`. They
  have no pin at all: the mirror gives the newest of the branch, so the same commit can
  give another QEMU a month later;
- the container images by digest (Alpine for QEMU, Debian for the image tools, three
  images of the web checks): docker.io only;
- the crates of Cloud Hypervisor, Firecracker and r64m: crates.io, by `Cargo.lock`;
- the Rust toolchains that `rustup` installs, and the files of `images/tools/rustdist.py`:
  static.rust-lang.org, by the checksums of a pinned manifest;
- the packages of the features of Ubuntu (`images/systems/features-in.sh`), in no release.

## Premise

Read in the logs of all 183 failed runs from 2026-12-02 to 2026-12-24 but those of
issue-sync: none of these hosts stopped a job. crates.io and static.rust-lang.org say
that they delete no version. The list of the apk packages of two builds was not compared.

## Approach

1. `apk add` from a lock with a SHA-256 for each file, as in `images/systems/alpine`, and the
   files in the set `hypervisors`.
2. The container images as OCI archives in a set of their own, and `docker load` when
   the registry does not answer.
3. `cargo vendor` tars only when crates.io has failed once.

## Prove

```sh
PODOS_KEPT_ONLY=1 hypervisors/qemu/build.sh amd64   # with docker.io and the Alpine mirror blocked
```

# T-219: Zig stopped one unkernel build with "No available targets"

**Source:** Run 51793748127 of `kernels.yml`, first attempt, 2026-12-25
**Category:** defect
**Milestone:** M2
**Priority:** P3
**Effort:** S
**Status:** done

## Problem

The job `unkernel` stopped after 27 minutes, after the kernels and before the guest
programs, in the pinned Zig 0.16.0:

```
error: sub-compilation of compiler_rt failed
    note: LLVM failed to parse 'aarch64-unknown-linux5.10.0-gnu2.36.0': No available targets are compatible with triple "aarch64-unknown-linux5.10.0-gnu2.36.0"
    note: failed to link with LLD: UnableToWriteArchive
```

## Premise

The second attempt of the same commit passed. No log of the 183 failed runs before has this
text. 60 compilations for `aarch64-linux-gnu.2.36` with an empty cache each, on another
host, had no fault. Not proved: that Zig fills its list of targets while a second thread
reads it.

## Approach

1. When it comes again: note the command and the number of threads.
2. Fill the cache of Zig with one small program for each target before the build, so
   that no compilation of `compiler_rt` runs beside another one.

## Prove

```sh
grep -L "No available targets" LOGS   # the logs of the job unkernel of 20 runs
```

## Done

2026-12-25. The cause is in the source of Zig 0.16.0. The threads of `prelink_group` call
`initializeLLVMTarget()` with no lock (`src/codegen/llvm.zig`, `src/link/Lld.zig`), and
`TargetRegistry::RegisterTarget()` of LLVM is not safe for threads. A thread that stops
before `FirstTarget = &T` for `arm64_32` takes `aarch64` out of the list when it goes on, and
its name stays set, so nobody adds it again. A copy of that function with a stop at that
place gives the same text each time. Not shown: the fault in the binary of Zig itself.

`kernels/unkernel/tools/zig-retry.c` runs each Zig of the build. After this text and no
other it runs the command again one time and prints a line. `zig-retry-test.sh` has eight
cases, and the smoke test runs them.

# T-220: The headers package of a native kernel can hold a temporary file of kbuild

**Source:** Run 51793748127 of `kernels.yml`, second attempt, 2026-12-25
**Category:** defect
**Milestone:** M2
**Priority:** P3
**Effort:** S
**Status:** done

## Problem

`linux-headers-7.4.0-podos_7.4.0-podos-1.8c04eb99_arm64.deb` is not the same in each
build. The one of this run has a file more than that of `podos-20261225-013ed82`:
`arch/arm64/include/generated/uapi/asm/.tmp_swab.h`. The other 7942 files, the image package
and `Image` are the same. `native-arm64-artifact.json` has the SHA-256 of the package, so it
differs too.

## Premise

`debian/rules` makes the packages side by side. `binary-libc-dev` runs
`headers_install`, and `filechk` writes each wrapper header of
`generated/uapi/asm` again: first `.tmp_NAME.h`, then a comparison, then it removes
the file. `binary-headers` copies that directory with `tar` at the same time. podos
built `linux-libc-dev` and deleted it.

## Approach

`linux-7.4/0004`: with `KDEB_NO_LIBC_DEV` set, `mkdebian` names no `linux-libc-dev`,
so nothing writes headers during the copy. `build.sh` sets it, and stops when a
headers package holds a `.tmp_*`.

## Prove

```sh
dpkg-deb -c linux-headers-*.deb | grep -c '/\.tmp_'    # 0
```

## Done

Measured on 2026-12-25 with a small x86_64 kernel, `make -j4 bindeb-pkg`, and a
`sleep 0.3` in `filechk` between the temporary file and its comparison:

* Without the variable, two builds gave packages with 2 and 3 files `.tmp_*.h`
  and two SHA-256.
* With it, 3 builds gave no such file and one SHA-256 (`7a610ec8ed7133e7...`).

Not run: a full build of `native-arm64` and `native-x86_64` with the patch.

# T-235: UML: TCP through passt loses packets, and an upload can fall below 1 MiB/s

**Source:** The check of T-234, 2026-12-25
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

TCP connections of a UML guest through passt sent 21,000 to 83,000 segments again in 100 s. With
an MTU of 1500 one upload ran at 0.1 to 14 MiB/s, where a download had 320 to 480.

## Premise

Counters of TCP, the qdisc, the driver and passt, for each direction by itself. A download loses
nothing. An upload loses packets in two places, and none in the qdisc:

- The driver drops a packet when its 64 places are full, and never stops the queue. With an MTU of
  1500 the byte limit of the network core is more than 64 packets, so it does not help. With 65520
  it does: no drop there.
- passt throws away what the send buffer of its socket does not take, with all that follows. It
  offered a server on the same host the window of that server, up to 15 MiB, and the buffer has
  4 MiB at most. For a far server its number went below zero now and then, with the same effect:
  about one upload of 5 s in eight, with an MTU of 65520 too.

passt has no selective ACK and sends one duplicate ACK for a gap. So the guest needs its timer
(200 ms and more) for most lost packets, and after a second gap one timer for each segment.

One upload to a far server with an MTU of 1500 stayed slow without any loss. The window of passt
stood at 1280 bytes: room for one segment of 1460, made smaller by the scale of the window. The
guest waited for its probe timer.

## Approach

`linux-7.4/0129`: stop the queue when it is full, and wake it when half is free. passt patch
`0010`: the window is never above the free send buffer, and a window below one segment is 0, so
that an update follows. A queue of 256 places gave nothing that is separate from the noise.

passt patch `0013`: the share of the send buffer that the kernel needs beside the data was taken from
the queue as it was. passt offered up to 97 % of the free space, and then lost data in two cases. Data
that goes out at once needs 832 bytes more for each packet, for as many packets as the congestion
window allows. And when the line to a far server drops packets, the kernel splits its buffers to send
parts again. Now the window leaves room for both. `0011`: a window below one segment gets an update.

Uploads that lost data, of a guest in Python with segments of 1460 bytes, to a server of the same host
that stops to read: 7 of 120 without `0013`, 0 of 120 with it. Uploads of `uml-smp` (2 CPUs, MTU 1500)
to a server at 20 ms whose line drops packets, 4 rounds of 2 s in turns on a busy machine:

| passt | 1 upload: MiB/s, segments sent again | 4 uploads |
| --- | --- | --- |
| `0010` | 71 (52 to 82), 0 | 91 (64 to 122), 1305 |
| `0011` and `0013` | 73 (62 to 94), 0 | 85 (59 to 105), 22 |

In a series of 5 rounds before that, one upload with `0010` sent 1751 segments again in 2 of 5 rounds.

The cost: with a maximum of `tcp_wmem` of 200 to 400 KB and an MTU of 65520 uploads were about 20 %
slower. With the default of 4 MB there is none.

passt patch `0015` (T-330) keeps what a full socket refuses and what comes after a gap, and `0014` sends
lost data to the guest again while a server reads nothing. `check.py` has the cases for data with IPv6 too
(`guest6.py`).

Selective ACK was looked at. passt had nothing to tell in one, because it kept nothing after a gap. The
newest upstream (4f22a85, 2026-12-23) has none either. With `0015` it could have one. It is not worth it
now: a guest behind passt loses almost nothing on the way to it, and what gets lost between passt and a far
server is repaired by the kernel of the host.

## Prove

```sh
kernels/linux/build.sh uml-smp boot      # vecnet: "0 packets dropped"
vm/passt/check.py PASST                  # window, remote (remote.py)
```

2026-12-25, two leased machines, medians in MiB/s, before and after both patches, no segment sent
again after them:

| Server, MTU, `uml-smp` with 2 CPUs | 1 upload | 4 uploads | 1 download | 4 downloads |
| --- | --- | --- | --- | --- |
| far (20 ms, 1 Gbit/s), 1500 | 3.0, 104 | 13, 109 | 108, 109 | 114, 114 |
| far, 65520 | 102, 108 | 109, 111 | 101, 103 | 104, 106 |
| same host, 1500 | 1.4, 578 | 36, 744 | 394, 393 | 441, 396 |
| same host, 65520 | 628, 933 | 1232, 1264 | 835, 1036 | 1113, 916 |

A program of the host gets 100 to 107 from the far server. The uploads of `uml-inproc` to the same
host: 10 to 765 with an MTU of 1500, 797 to 1094 with 65520; its downloads with 65520 are the same
(1191 and 1178, 7 rounds). With 1 and 4 CPUs the picture is the same. The packets for the far
server wait in a small program with a tun, and the downloads were measured before the last part of
`0010`. Four downloads from the same host, `uml-smp`, with it: 763 and 755 (8 rounds).

## Done

2026-12-25, a quiet leased machine with 5 CPUs, `uml-smp` with 2 CPUs, medians of 6 rounds in turns, in
MiB/s: passt with `0011` and `0013` (`vm-20261225-8e8451e`), then with `0012`, `0014` and `0015` too. The
machine is slower than the one of the table above.

| Server, MTU | 1 upload | 4 uploads | 1 download | 4 downloads |
| --- | --- | --- | --- | --- |
| far (20 ms, 1 Gbit/s), 1500 | 103, 90 | 105, 104 | 103, 102 | 112, 111 |
| far, 65520 | 95, 93 | 109, 107 | 100, 96 | 107, 109 |
| same host, 1500 | 247, 244 | 297, 320 | 264, 216 | 335, 268 |
| same host, 65520 | 341, 397 | 554, 541 | 462, 448 | 614, 625 |

Three of these looked slower, so they were measured again. One far upload with 1500: 93 and 93 (7 rounds).
One download from the same host: 228 and 282 (7 rounds). Four downloads: 327 and 189 (7 rounds), then 366 and
347 with the last form of `0015` (11 rounds). Single rounds of this row go from 150 to 570, so a
difference below about a third does not show. The CPU time of passt for each GiB is the same within the
noise, and lower for one far upload.

Segments sent again in the 6 rounds: none to the same host. Far: 3 and 1 (4 uploads, 1500), 0 and 2 (one,
65520), 2 and 9 (4, 65520; three timers ran out). That is 9 of about 33,000. The table was measured with
the build b73ec08b; the last form of `0015` differs only for a connection with a gap.

A far line that loses 0.1 or 1 % of the packets, one measurement of 2 rounds on a busy machine: no clear
difference (one upload with 1 %: 33 and 35).

# T-237: UML: a guest with one CPU stands still while the network peer takes no packets

**Source:** The review of T-234, 2026-12-25
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

A peer that takes no packets costs one CPU of the guest at 100 %. With one CPU no program of the
guest runs, and its clock does not go on.

## Premise

`vector_poll()` schedules itself again at once when packets are left, also when the host has just
refused them. `vector_net_start_xmit()` does the same.

## Approach

`linux-7.4/0129`: wait for the interrupt that says that the host takes packets again, and look one
time in a tick for a host that loses it.

## Prove

```sh
kernels/linux/build.sh uml-smp boot      # vecnet: "a process stood still for"
```

## Done

2026-12-25, a leased machine, `uml-smp`, passt stopped for 2 s. Without the patch a process stood
still for 1.43 s with one CPU, with it 0.07 s. passt stopped for 12 s, one CPU, UDP: without it the
guest sent no more in the last 2 s of the test in 5 of 9 boots of two older versions, with it it did in
4 of 4. `uml` with one CPU, `vecnet`: 0.04 s and no packet
dropped with the patch, 1.94 s and 1536 dropped without it.

# T-250: uml-inproc: two old findings under memory pressure that nobody has shown again

**Source:** T-095, step 5, 2026-12-18
**Category:** research
**Milestone:** M2
**Priority:** P3
**Effort:** S
**Status:** open

## Problem

1. A program under a limit of 64 MiB was ended too early with huge pages `always` (18 of 21 rounds).
2. A seal of a new memfd (`F_ADD_SEALS`) gave EBUSY one time in 10,415, with 2 guest CPUs and `HZ=100`.

## Premise

The record has no program for either. 2026-12-25: one program that writes 40, 50, 56 and 60 MiB four
times under `memory.max` of 64 MiB, gives half of it back in between, with `never` and `always`: 0 of 160
were ended on `vm-20261218-b1258e1`, and 0 of 160 on the kernel of this day. So one program alone does not show it.

## Approach

1. Several programs in the group, files beside the private memory, and a limit that is lowered later.
2. Seals under reclaim: `memfd_wait_for_pins()` of Linux gives up when a page has one more user for too long.
   Compare with `uml-smp` and a native kernel.

## Prove

```sh
kernels/linux/build.sh uml-inproc boot   # a check with the program that shows it
```

# T-251: uml-inproc: the disk threads hold the guest back before the host does

**Source:** T-207, step 5, 2026-12-25
**Category:** feature
**Milestone:** M2
**Priority:** P3
**Effort:** M
**Status:** open

## Problem

A guest writes to its disk faster than the disk of the host. The host then holds a writer back for
seconds, and all writes behind it. `0122` starts the write-out early and bounds it, but only for the one
disk thread of `uml` and `uml-smp`. `uml-inproc` has six threads and starts it for large writes only.

## Premise

By reading, 2026-12-25. No standstill of the guest comes from it since `inproc/0132`: only programs wait.

## Approach

The rule of `0122` for six threads:

1. The counters of the rule are shared by all threads: `__atomic` functions.
2. A write that waits must not keep one of the two threads that are free for reads and discards. Four
   writes at most are at a thread now, so the wait belongs into these four.
3. Give the request back before the long wait, and after the short sleep. Else 64 writes that wait hold
   all tags.
4. Fall back from `sync_file_range()` to `fdatasync()` only on ENOSYS, EPERM, EINVAL and ESPIPE. Each
   other error belongs to the next flush of the guest: the host reports it one time.
5. `0122` hung on gVisor, and the suspect is a ring that gets lost. `ubd_heal()` covers that here.

## Prove

```sh
kernels/linux/build.sh uml-inproc boot   # helddisk: the longest write while another program writes 4 GiB
```

# T-252: uml-inproc: a guest CPU whose process the host has ended waits for a new one with interrupts off

**Source:** T-099 and its review, 2026-12-26
**Category:** defect
**Milestone:** M2
**Priority:** P3
**Effort:** S
**Status:** open

## Problem

The host ends a process of the guest, for example in its OOM killer, and makes no new one. The guest
stands still and ends with exit code 15 after `um.stuck_end`.

## Premise

`um_mm_lost()` takes an empty process with `um_hp_new()`, which waits for the zygote with interrupts off. It
runs from `um_switch_mm()`, `um_run_held()` and `um_lost_user()`. The program ends anyway, but the kernel needs a
process for it until then. Both have to come together: a host that has just ended a process has
room for one, unless its limit is lower than what runs already. The check `no process left` does just that.

## Approach

1. `um_lost_user()` can sleep: ask for the process as `um_hp_promise()` does, with interrupts on.
2. In the other two places the task is at home already. Leave it there without a process, marked as lost, and
   let it end in `um_exit_work()` with no access to its memory.

## Prove

```sh
kernels/linux/build.sh uml-inproc boot   # no process left: the guest goes on, and only the program is gone
```

# T-260: A program under a small memory limit is ended for huge pages that it does not use

**Source:** T-175, point 5, 2026-12-25
**Category:** defect
**Milestone:** M2
**Priority:** P2
**Effort:** S
**Status:** open

## Problem

With `transparent_hugepage/enabled` at `always`, a program that writes a little in many
places gets 2 MiB for each. Under `memory.max` it is ended for memory that it does
not use. `uml` and `uml-smp` have `always` as their default
(`kernels/linux/fragments/uml.config`). Heaps with many arenas (a JVM, Go, Node) in a
container with a small limit do this.

## Premise

Shown on 2026-12-25: one byte in each 2 MiB of a GiB under a limit of 64 MiB, no swap.

| Kernel | `enabled` | `max_ptes_none` | Result |
| --- | --- | --- | --- |
| `uml-smp` | as it starts | 511 (default) | ended at 64 MiB |
| `uml-inproc` | as it starts (64 KiB pages) | 511 | lives, 34 MiB at most |
| `uml-inproc` | `always` | 511 | ended at 64 MiB |
| `uml-smp`, `uml-inproc` | `always` | 409 | lives, 64 MiB at most |

Linux splits huge pages that are mostly zero when a cgroup needs memory, but only when
`khugepaged/max_ptes_none` is below 511.

Tried on 2026-12-25, not merged: a change of `thp_underused()` for UML only, which takes 409
in place of the default of `max_ptes_none` where a page is split under pressure.
`khugepaged` keeps its default. The program was ended in 3 of 3 runs without it and in 0
of 3 with it (4 s for 512 places, on a busy machine). A build of zstd under 100 MiB took
39.8 s without and 39.2 s with it (medians of 5), but it split no page
(`thp_underused_split_page` 0), so that says nothing about the cost of a split.

By reading: with 409 as the default `khugepaged` makes no huge pages below 2 MiB any more
and prints a warning.

## Approach

The patch is `drafts/T-260-0144.patch` on the branch `wip/drafts-20261226`.

1. Change only the step that splits, as above. Measure it with a program that has huge
   pages in use at its limit, and count the splits.
2. Measure first what it costs a build and a database without a limit: `khugepaged` then
   makes fewer huge pages.
3. Look at the targets with `madvise`: a program can ask for huge pages there too.

## Prove

```sh
# the lines "sparse sparse 1024 64" of guard.c in a uml-smp guest: the program is not ended
kernels/linux/boot/check-guard.sh IMAGE .work ZIG sparse   # uml-inproc
```

# T-261: uml-inproc: who fills pipes is not found after a walk that was cut off

**Source:** The reading of `inproc/0161`, 2026-12-25
**Category:** defect
**Milestone:** M2
**Priority:** P3
**Effort:** S
**Status:** open

## Problem

The guard walks through the open files of all programs to mark what each has in pipes
and sockets. A walk ends after 200 ms. Who was not reached has no mark, and counts for
nothing until the next one. When the host gets short in that time, nobody is ended, and
the host stays short until the program goes by itself. That is late, not wrong.

## Premise

Seen on a slow machine in 1 of 8 runs of `rreader`: the writer had 1900 MiB in pipes, and
the host stayed at 218 of 750 MiB for 40 s. That the walk was cut off is a guess.

## Approach

1. A line in `/proc/inproc_memory`: the mark of the kernel memory, its growth, the sum and
   the best of the last choice, and how far the last walk came.
2. After a walk that did not reach all, walk again in the next round.

## Prove

```sh
for i in $(seq 20); do kernels/linux/boot/check-guard.sh IMAGE .work ZIG rreader; done   # the writer is ended each time
```

# T-262: A guest that is full of pipes ends its largest programs, not the one that fills them

**Source:** The reading of `inproc/0161`, 2026-12-25
**Category:** defect
**Milestone:** M2
**Priority:** P3
**Effort:** S
**Status:** open

## Problem

A program fills pipes until the guest has used its `mem=`, and the host has room. The OOM
killer of Linux goes by the size of the programs, and a pipe is in no size. An idle program
of 900 MiB and one of 40 MiB were ended before the one with 1500 MiB in pipes.

## Premise

Shown on 2026-12-25 on `uml-inproc`, before and after `inproc/0161`: the test
`rpipesfull` with 3150 MiB free on the host. By reading, each Linux does this.

## Approach

1. In `uml-inproc`: when the guest is full and the kernel memory has grown by most of
   what is new, take the choice of `um_held_pick()`.
2. For the other kernels: look what Linux master does. A limit for each user exists
   (`fs.pipe-user-pages-soft`), but not for root.

## Prove

```sh
kernels/linux/boot/check-guard.sh IMAGE .work ZIG rpipesfull   # with FREE 3150: only "hog" is ended
```

# T-270: UML: a file on a share loses data when its other hard link is looked up

**Source:** the work on T-230, 2026-12-25
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** partial

## Problem

A program of the guest writes to the end of a file on hostfs. Another one looks at a second
hard link of that file (`stat`, `ls -l`, `find`) at the same moment. The file gets its old
length back in the guest, and the next `write()` with `O_APPEND` goes over bytes that are
there. Those bytes are lost, also on the host, and no call gives an error.

## Premise

`hostfs_iget()` asks the host for the length, finds the inode in use, and sets its length to
that answer. A `write()` on another CPU has made the file longer since then.

How often the file was cut in 3 s, with a program that writes 10 bytes at a time and one that
calls `stat()` on the other name (`hostwrite`, mode `names`):

| Kernel | Release | Cuts |
| --- | --- | --- |
| `uml-smp` | `podos-20261202-3faa81e`, the first | 72 |
| `uml-smp` | `podos-20261216-ad0aa94` | 439 |
| `uml-smp` | `podos-20261225-013ed82` | 26 |
| `uml-inproc` | `podos-20261225-013ed82`, the first | 138 |
| `uml` | `podos-20261216-ad0aa94`, `podos-20261225-013ed82` | 0 |

`uml` has one CPU, and nothing between the answer and its use lets another task run. A file
with one name is safe while it is open: its name is not looked up again. `uml-smp-bbr3` has the
code of `uml-smp` and was not run.

## Approach

`linux-7.4/0180`: `hostfs_refresh()` takes the answer of the host only when no `write()` and no
truncate came since the question. When the length has changed on the host, the clean pages
from the smaller end on go away: the page at the old end has zeros where the host has bytes.

## Prove

```sh
kernels/linux/build.sh uml-smp boot   # hostwrite: names
```

2026-12-26, a leased machine: 955 and 93 cuts on the kernels of `086f5142` for `uml-smp` and
`uml-inproc`, 0 with `0180`. Open: a release with it.

# T-271: UML: a limit for the size of a file on the host ends the guest

**Source:** the work on T-230, 2026-12-25
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** partial

## Problem

On a host with `ulimit -f`, a write behind the limit ends the UML kernel with SIGXFSZ (exit
153). The guest has no message and no chance to write its other data.

## Premise

The kernel neither took the signal nor ignored it. It lives when its parent ignores the
signal, as Python and some shells of hosted machines do. So the check `diskerror` passed, and
`hostwrite` passed or failed by the machine that started it.

## Approach

`linux-7.4/0181`: ignore SIGXFSZ. The write fails with `EFBIG`, and the program of the guest
gets an error.

## Prove

```sh
kernels/linux/build.sh uml-smp boot   # hostwrite: error, started with the usual action of the signal
```

2026-12-25: without `0181` the kernels of `uml-smp` and `uml-inproc` ended in 1 of 1 run each.
With it the check passes. Open: a release with it.

# T-272: uml-inproc: a write() from memory that ends at a page with no access never returns

**Source:** the work on T-230, 2026-12-25
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** done

## Problem

A program calls `write()` with a buffer of which the first bytes can be read and the rest is
in a page with `PROT_NONE`. Linux writes the good bytes and returns their number. On
`uml-inproc` the call never returns, and no signal ends it.

## Premise

Seen on a tmpfs of the guest and on hostfs, with the kernel of `086f5142` and with one of
2026-12-24 from before `0140`, in 1 of 1 run each. A buffer with no good byte gives `EFAULT` at
once. `uml-smp` returns 10 for 10 good bytes.

The cause: `um_copy_user()` copies fewer than 128 bytes in steps of 8. When a step reached into the
bad page, the copy ended there with up to 7 good bytes left. `fault_in_iov_iter_readable()` looks at
the first byte, which is there. So the write asked again for ever, with nothing copied each time.
`write(fd, p, 8)` with one good byte is enough. No signal ends init, which was the program of the first
report. SIGKILL ends any other one, after 10 ms, and other programs go on meanwhile.

## Approach

1. Done: `inproc/0154`. A step of 8 bytes that fails goes on byte by byte, up to the first bad byte.
2. Done: the check `badbuf` (`boot/badbuf.c`) for the whole class: 17 calls, each with 0 to 17 good bytes at the
   border and 14 sizes. The same program runs on Linux itself (`-DALONE`), as the reference.

## Prove

```sh
kernels/linux/build.sh uml-inproc boot   # badbuf: 0 of 17 calls failed
```

```c
m = mmap(0, 8192, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
memset(m, 'g', 4096);
mprotect(m + 4096, 4096, PROT_NONE);
pwrite(fd, m + 4086, 100, 0);   /* must be 10 */
```

And `boot/hostwrite.sh` runs its short write on `uml-inproc` too (`noshort`).

## Done

2026-12-26, a leased machine, 1 and 2 guest CPUs. Without the patch 4 of 17 calls did not return: `write()`, a
write into a page that is there, `writev()` and a write of `io_uring`. 39 of the reads each of `read()` and `io_uring` took
less than they could. With it 0 of 17 fail and none takes less, as on Linux 6.18 on the same machine
(which has no `io_uring` there).

# T-273: UML: a program that opens a name on a share gets the file that had this name before

**Source:** the review of the write-back of hostfs (T-230), 2026-12-25
**Category:** defect
**Milestone:** M2
**Priority:** P3
**Effort:** S
**Status:** open

## Problem

A program of the guest has a file of a share open. The host renames it and makes a new one with
that name, as for a log. Another program of the guest opens the name and gets the old file, as
long as the first one has it open.

## Premise

Read in the code. The guest keeps a name while the file is in use, and hostfs has no
`d_revalidate()`. Bytes do not go into the wrong file any more (`linux-7.4/0182`).

## Approach

`d_revalidate()` for a file, not for a directory: ask the host for the inode of the name. It
costs one call for each open of a file that is in use.

## Prove

`boot/hostwrite.sh`, `edges`: a reader of `/h/w` after the rename gets `new`.

# T-274: UML: a program writes into another file of the host after a rename there

**Source:** the review of the write-back of hostfs (T-230), 2026-12-26
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** S
**Status:** partial

## Problem

A program of the guest has a file on a share open to write only. The host renames it and
makes a new one with the old name, as for a log. Another program of the guest opens that name
to read. From then on, the first program writes into the new file, over its bytes, and the
renamed file misses them. No call gives an error.

## Premise

The second open needs more rights than the FD of the inode has. `hostfs_open()` opened the name
again and put the result under the inode with `dup3()`, and did not look which file it was.

Run on `uml-smp` and `uml-inproc` of `086f5142`: the renamed file had "old" and not "oldmore", the
new one "newmore" and not "new". A program that had the old file open to read got the bytes
of the new one. The function is that of upstream Linux. The check is red on `uml-smp` of
`podos-20261202-3faa81e` (the first release), `podos-20261216-ad0aa94` and
`podos-20261225-013ed82`, on `uml` of the last two, and on `uml-inproc` of the last one.

A file that is mounted by itself (`docker run -v FILE:FILE`) has the same fault, with no second
program: read it, let the host replace it, and append to it. When nobody has read it before, the
bytes go into the middle of the new file: "a l+nger one" for "a longer one" and a "+".

## Approach

`linux-7.4/0182`: compare the two files. When they differ, look the name up again. Who has no
name to look up gets the file that is open.

## Prove

```sh
kernels/linux/build.sh uml-smp boot   # hostwrite: edges
```

2026-12-26: red on both kernels before, green with `0182`. Open: a release with it.

# T-280: kvm_pvm: no run on a CPU with INVLPGB, on bare metal or on an 8370C

**Source:** The review of the whole module for T-116, 2026-12-25
**Category:** measurement
**Milestone:** M3
**Priority:** P2
**Effort:** S
**Status:** open

## Problem

Three facts of `pvm-host` are read in the source or measured on another CPU only:

* `pvm-74/0044` keeps the PCIDs of guests away from the global ASIDs of the host.
  Only an AMD CPU with `INVLPGB` (Zen 3 and later) on bare metal has global ASIDs.
* Each run of the nested check has a hypervisor below `pvm-host`.
* The 5-level hang was seen on a Xeon Platinum 8370C. The repair (`0025`, `0037`)
  passed on a Xeon Platinum 8573C, on a Xeon 6973P-C, which hung too, and under TCG.

## Premise

No machine of the fleet of podos has KVM or bare metal. The runners of GitHub give
one of at least seven CPU models by chance, and KVM shows no `INVLPGB` to a guest.

## Approach

1. Boot the `pvm-host` package on an AMD server with `invlpgb` in `/proc/cpuinfo`.
   Run `boot/pvm-outer.c` there with all tests, beside a program of the host with
   threads on each CPU that checks its own memory.
2. Read the CPU model in the log of each run of `pvm-nested`. Record the first pass
   on an 8370C here.

## Prove

```sh
grep -c invlpgb /proc/cpuinfo   # on the host: not 0
kernels/linux/boot/pvm-nested.sh HOST-IMAGE HOST-MODULES GUEST-IMAGE WORKDIR ZIG   # pass
```

# T-300: The check of a full disk raced with the repair of the system and with journald

**Source:** Run 51814539400 of `release.yml`, job `web / checks (node-debian, node)`, 2026-12-25
**Category:** defect
**Milestone:** M2
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

Check 15 was red in two points: `E: Could not get lock /var/lib/dpkg/lock-frontend. It is
held by process 669 (dpkg)`, and "journald writes again". The bundle and the image had the
bytes of `podos-20261225-013ed82`, where it was green.

## Premise

Measured on a rootless host with those files. `guest-repair.timer` fires 8 s after the
boot, and the unit waits until no package tool runs. Then it runs `dpkg --configure -a`,
for 1 to 5 s after the room is back, while the check does the same by hand. journald reads
the free space every 30 s. A rotation before that deletes the files that it has just
archived ("max 16M, 0B free"), and the check found none: 2 of 8 rounds with no apt.

## Approach

1. The check stops the timer and starts the unit itself. The unit must leave whole packages.
2. The error of dpkg must name the missing room. The exit code 2 of a held lock is not enough.
3. The check of journald waits until journald sees the room.
4. `DPkg::Lock::Timeout "60"` in the images `web` and `ubuntu`: apt waits for that repair.

## Prove

```sh
node images/web/system/run.mjs --src SRC --bundle unkernel.wasm --image web-arm64.kwroot.erofs --packages webpkgs.ext4 --only 15
```

## Done

2026-12-25. With the image of the release, the new line "apt waits for another package
tool" is red (exit 100, the lock). With the setting in the same machine, the whole check is
green (9 lines). Not run yet: an image that is built with the setting, and Chrome.

# T-330: UML: TCP connections of the guest hang for minutes after passt stood still under full load

**Source:** The load test of the release candidate, 2026-12-25
**Category:** defect
**Milestone:** M1
**Priority:** P1
**Effort:** M
**Status:** done

## Problem

passt gets no CPU for 3 to 13 s (SIGSTOP) while the guest sends TCP and floods UDP. Afterwards some
of the TCP connections on which the guest sends hang for a minute or more: 10 of 36 with a stop
of 5 s.

## Premise

Captures in the guest and at passt show the same segments: the driver loses none. The trace
`skb:kfree_skb` names the queue of the guest (`QDISC_DROP`).

- `fq_codel` drops a packet by its age. After the stop all packets that wait are old. The
  kernels have `CONFIG_DEFAULT_NET_SCH="fq"`, but `/etc/sysctl.d/10-bufferbloat.conf` of Ubuntu
  sets `fq_codel`.
- passt keeps nothing that comes after a gap. It sends two repeated ACKs, and Linux wants three.
  It remembers the last one by 8 bits of the sequence number: with segments of 61440 bytes these
  never change, so a later gap gets none. Only the timer of the guest is left, which doubles.

`tc -s qdisc` does not count these drops: it showed 1 of 5.

| Queue, passt | hanging connections, stop of 5 s | 13 s |
| --- | --- | --- |
| `fq_codel`, 0010 | 10 of 36 | |
| `pfifo`, 0010 | 0 of 12 | |
| `fq`, 0010 | 0 of 32 | 0 of 12 |
| `fq_codel`, more repeated ACKs (a test) | 1 of 16 | |

`uml-inproc` with 4 CPUs, one series after the other, `fq` set by hand in the running guest.

## Approach

1. The disk of the VM: `net.core.default_qdisc = fq` in `/usr/lib/sysctl.d/60-podos-vm.conf`,
   which sorts after the file of Ubuntu.
   `fq` holds 100 packets of one flow by default. `[FairQueueing]` of systemd-networkd sets 10000
   for `eth0`, and 20000 for all flows, so that one flow does not fill the queue.
2. passt: three repeated ACKs for each gap, remembered by the whole number. Alone, it did not
   end the hangs, and it was never released.

For the programs of the machine itself the hangs are gone with step 1: 0 of 32 with passt `0011` and
`0013` and the limits below. Connections of a container still hung, with each queue, and nothing is
dropped there. Captures in the container, at `eth0` and at passt show why. A container sends through a
veth pair, and that work runs on the CPU of the sender. When the program changes the CPU, a block of
13 to 46 KiB overtakes the one before it, by 1 to 11 ms. After a timeout Linux also gives a connection
a new hash (`net.core.txrehash`), and then new packets overtake old ones in the queue of `eth0`. passt
threw away all that came after such a gap. When the late block came, the gap was closed, and nothing
told the guest to send the rest again.

3. passt patch `0015`: keep what comes after a gap. It has these ACKs too.

Hangs with 8 connections in each round, `uml-inproc` with 3 CPUs, stops of 5 and 13 s, the flood from the
guest and from the container:

| Connections of | passt, queue | hung |
| --- | --- | --- |
| a container | `0011`, `0013`, `fq` | 56 of 72 |
| a container | the same, `net.core.txrehash=0` in it | 19 of 32 |
| a container | the same, `pfifo` | 6 of 8 |
| a container | with step 2 alone | 23 of 32 |
| a container | with `0015`, `fq` | 0 of 64 |
| a container | with `0015`, `fq_codel` | 3 of 64 |
| the machine | `0011`, `0013`, `fq` | 0 of 32 |
| the machine | with `0015`, `fq_codel` | 0 of 64 |

UDP with packets of 1400 bytes, 3 rounds, packets lost (median), in the VM with 3 CPUs:

| From, what | `fq_codel` | `fq` | `fq`, 1000 | `fq`, 10000 |
| --- | --- | --- | --- | --- |
| container, 1000 at once | 0 | 494 | 0 | 0 |
| container, 5000 at once | 0 | 2379 | 541 | 0 |
| container, 200 Mbit/s for 2 s (about 35000) | 1 | 6049 | 0 | 0 |
| container, 800 Mbit/s for 2 s (about 125000) | 11850 | 57742 | 26866 | 6184 |
| guest, 1000 at once | 0 | 394 | 0 | 0 |
| guest, 5000 at once | 0 | 3768 | 3251 | 0 |
| guest, 200 Mbit/s for 2 s | 1 | 4409 | 0 | 0 |
| guest, 800 Mbit/s for 2 s | 165 | 40971 | 39472 | 0 |

A burst of 200 packets lost nothing with any of them.

## Prove

```sh
vm/boot/check.sh KERNEL PASST IMAGE WORKDIR   # "eth0 has the queue fq, which drops nothing by age, with room for a burst"
vm/passt/check.py PASST                       # gap (gap.py)
```

## Done

2026-12-25, a leased machine, the disk of `vm-20261225-dac5838` with `uml-inproc`: step 1 is red as the disk
is, and green after a cold boot with the new files. The whole `vm/boot/check.sh` passes with them, with no
internet; its last step, `e2fsck`, ran in a container.

`0015`, the official build with all patches: `check.py` 3 of 3, 115 passes, and 0 of 64 connections hung in
one more series (32 of a container, 32 of the machine). The store ran against a model with ASan and UBSan
for 1.3 million segments, with 4 GiB of numbers and more, and passt as a whole against a guest that sends
nonsense. A second reader found that a slot kept data that the guest had sent again; after 4 GiB passt gave
these old bytes to the server. Repaired before a release had it, and `gap.py` has the case `both`: red in
3 of 3 runs without the repair, green in 3 of 3 with it. Not run: arm64.

# T-331: passt resets a connection when a program of the guest reads nothing for four minutes

**Source:** the work on T-235, 2026-12-25
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

A program of the guest stops to read: a paused download, a pager, a process in SIGSTOP. Its kernel
shuts the window and answers each probe. After 246 s passt resets the connection.

## Premise

passt sends one byte to a shut window after 2, 6, 14, 30, 62 and 126 s, as shown with a guest in
Python. `tcp_timer_handler()` counts each one as a try with no ACK, and `tcp_update_seqack_from_tap()`
sets the count back only when the number of the ACK grows. RFC 9293, 3.8.6.1: a connection stays open
as long as the other side answers the probes.

## Approach

passt patch `0012`: an ACK with a window of 0 takes one try back at the end of the count, and the time
between two probes stays at 64 s. With a guest in Python the connection was open after 600 s, and was
reset after 246 s without the patch. `check.py` has no case, because it needs more than four
minutes.

## Prove

```sh
vm/passt/check.py PASST   # a guest that shuts its window for longer than all tries together
```

## Done

2026-12-25, a leased machine: the connection was open after 600 s with a test build, and after 400 s with
the official build. It was reset after 246 s without the patch.

# T-332: passt resets a new connection to the guest when the guest still has an old one with the same port

**Source:** the load test of passt `0015`, 2026-12-26
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** S
**Status:** done

## Problem

After passt ends and starts again, a new connection of the host to a port of the guest (`-t`) can end
at once with "connection reset". A load test with 36 restarts had 7 such resets in 8017 transfers.

## Premise

The guest keeps the connections of the old passt. One on which it only reads stays until its keepalive,
two hours. When the host uses the same source port again, the guest answers the SYN with an ACK of the old
connection (RFC 5961), and `tcp_tap_handler()` resets the new one: with `SOCK_ACCEPTED` it takes a SYN-ACK
only. Shown with a UML guest and the same source port before and after a restart: a reset in 4 of 4, and
`TcpExtTCPSYNChallenge` grows by one each time; another port works. passt `0013` and `0015` do the same.
Not shown for the 7 of the load test: that guest was gone.

## Approach

RFC 9293, 3.10.7.3: answer such an ACK with a reset that has its number, keep the new connection, and send
the SYN again. The reset ends the old connection in the guest.

## Prove

```sh
vm/passt/check.py PASST   # forward: the guest answers the SYN with an old ACK first, and then takes the connection
```

## Done

2026-12-26, patch `0017` of passt: an ACK of an old connection gets a reset with its own number, and the SYN goes out
again at once. The new connection stays. Each round counts as one try of the SYN. `vm/passt/forward.py` is the
test, with IPv4 and IPv6: red with the passt of `0016`, green with `0017`.

The test with IPv6 found one more: on a host with no IPv6 route passt sent each new connection from the host to
the address `::`, because `-a` was not taken in local mode. Patch `0018`. podos starts passt with `-4`, so no machine
of podos had it.

# T-333: uml-inproc: /proc/PID/smaps does not count private memory

**Source:** a consumer, 2026-12-26
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** open

## Problem

A program that has written 50 MB has 54,660 kB in `VmRSS` and 54,224 kB in `RssAnon` of `/proc/PID/status`,
and 436 kB as the sum of `Rss` in `smaps` and in `smaps_rollup`. Programs that measure with `smaps`
(`ps_mem`, `smem`, test suites) draw a wrong conclusion.

## Premise

Seen by the consumer and by the operator on kernels of 2026-12-24 and 2026-12-25 (`uml-inproc`). The cause: `smaps`
walks the page tables of the guest, and private memory has no entry there. `uml-smp` does not have the fault: its
pages are pages of the guest.

## Approach

1. Take the patch and the check `smaps` back from commit `984a87f8`. It asks the host for these ranges
   (`/proc/self/pagemap` in the process of the program).
2. Repair what a reader found in it on 2026-12-31. It was in no release:
   * It waits for the lock of a page table with interrupts off. A CPU that has this lock and asks the program for a
     flush, on a host that makes no more threads, then waits for ever.
   * It looks at each 2 MiB of an area, also where nothing is mapped, and no signal ends it. By its own numbers 1 TiB
     takes 12 s, and the shadow of a sanitizer some minutes. The host can name the parts that are there
     (`PAGEMAP_SCAN`).
   * It counts the page of zeros of the host as memory of the program.
3. Let a reader look at it again.

## Prove

```sh
kernels/linux/build.sh uml-inproc boot   # a program with 50 MB: smaps and status agree to 5 %
```

# T-334: uml-inproc: the watcher does not see each wait for a claim of a stopped process

**Source:** the boot check `stophandoff 2`, 2026-12-26
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** open

## Problem

The host stops the process that a guest CPU leaves, for 30 s. The kernel said nothing in 3 of 32 boots; the
kernel before `inproc/0151` said "the host holds up guest CPU" in 24 of 24. The guest goes on each time.

## Premise

Since `0151` the next task waits in `um_wait_turn()` with interrupts on, so no guest CPU stands still, and
`um_check_stuck()` has nothing to count (`um_vcpus` of stopped guests: 7 of 112 boots, 0 of 55 before). By
reading: if the kernel itself loses a claim, that program waits for ever, `kill -9` does not end it, and
`um.stuck_end` does not see it. No run has shown such a loss.

## Approach

The first patch and its test are in `drafts/T-334/` on the branch `wip/drafts-20261226`. Do not merge them as they are.

A first patch gave the line in 72 of 72 boots. A reader stopped it: it can count a healthy long visit
toward `um.stuck_end`, it reads a process that can belong to another owner by then, and its `SIGKILL` can
hit a thread that runs the guest kernel. So: a waiter names the hand-over that it waits for, the watcher
holds a reference on that process, and a killed waiter leaves from its home process.

## Prove

```sh
kernels/linux/build.sh uml-inproc boot   # stophandoff: the line in each boot; a lost claim: kill -9 ends the waiter
```

# T-335: passt: what a reader found beside the repair 0016

**Source:** a reader of the patches 0011 to 0015, 2026-12-26
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** open

## Problem

Four places in the way of the data from the guest are not strict. None has shown itself in a test:

* A segment behind the window that passt has advertised is kept (`0015`), and upstream takes one too. An old copy
  from the last round of the sequence numbers, 4 GiB before, could be sent to the server. No link of a guest
  keeps a segment for so long.
* A FIN that comes behind a gap is forgotten. The guest sends it again after its own time, 200 ms or more.
* A segment whose number cannot be compared with the next one goes on to a subtraction.
* A slot of `tcp_ooo.c` gives its memory back by the bytes that were written, not by the pages: up to 64 MiB in all
  can stay after small writes that are far apart.

## Premise

By reading. `tcp_data_from_tap()`, `tcp_keep_from_tap()` and `tcp_ooo_drop()`.

## Approach

A draft of a repair is `drafts/T-335-passt.diff` on the branch `wip/drafts-20261226`. It was not built.

Keep the right edge of the largest window that was advertised, from the handshake on (the SYN has no window
scaling), and cut each segment to it before it is kept. Keep the number of the FIN until the data before it has gone,
also on `EPOLLOUT`. Drop what cannot be compared. Count the pages that a slot has touched. A window never gets
smaller, so a correct guest loses nothing; and the migration state needs the edge too.

## Prove

```sh
vm/passt/check.py PASST   # a segment behind the window; a FIN behind a gap; both with the numbers near 2^32
```

# T-336: UML: small findings of the readers of 2026-12-26

**Source:** five readers of the patches of this release and of their repairs, 2026-12-26
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** open

## Problem

The readers found what `0176` to `0179`, `0184`, `0188`, `inproc/0157`, `0158` and `0167` repair. These are left, each
by reading only:

* hostdev=, `0170`: an entry of an interrupt that is free is used again at once. A SIGIO batch that is still on its way,
  or the event of time travel, can say "ready" to the next file. No data goes wrong.
* hostfs: the first open to write of a file on an overlay of the host gives it another birth time. `0184` answers
  with ESTALE, and the VFS looks again. An overlay of the guest above the share does not: such an open fails once.
* hostfs: `open(O_CREAT | O_EXCL)` of a name that the host makes at the same moment takes the file of the host.
* hostfs: a second look at a file can throw pages out of the cache for an answer that comes too late.
* uml-inproc: after some execs that were slow and then failed, the pool can have up to as many empty processes
  more than its limit. The next execs take them.
* uml-inproc: at the limit of mappings of the host, the page of a guest that moves with `mremap()` can stay mapped
  at the new address when the host refuses the unmap too (`um_unmap_moved()`).
* uml-inproc: a kernel thread that works in the memory of a program (`io_uring`, `kthread_use_mm()`) gives its host
  thread back at the end of its work only, not when another CPU asks for it (`0151`).
* uml-inproc: with more than 512 sessions two of them can have one sum in the guard.
* `--check-host` tries the processes with one mode only, and says "seccomp" where only ptrace mode has room.

## Premise

The places are in the code. Which of them a program can meet is not measured.

## Approach

One at a time, each with a test that shows it. For the first: the batch counts, and an entry waits for the batches that
were there when it was freed.

## Prove

Each line needs its own test in `kernels/linux/boot/`; the entry is done when all have one or are shown to be
impossible. Run each new test on the kernel of the release (red) and on the new one (green), then:

```sh
kernels/linux/build.sh uml-inproc boot && kernels/linux/build.sh uml-smp boot
```

# T-337: uml-inproc: with a fork bomb at a real memory limit the host can still end one process

**Source:** the release build of 2026-12-26 (run 51893120512, `kernels / guard`)
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** open

## Problem

The test `v2bomb` with `GUARD_REAL=cgroup` (a limit of 3000 MiB, `mem=4096M`) failed one time: the OOM killer of the
host ended one process. The guest lived and came to its end.

## Premise

Measured on GitHub on 2026-12-26 (runs 51903899306 and 51905207097), the kernels in turn. `vm-20261225-8e8451e` failed 16
of 16 rounds, with a median stop of 69 s. `main` before the repairs of the readers failed 3 of 62, and
`vm-20261226-54e6f35` failed 3 of 62, each time with one process that the host ended; both have a median stop of 7.6 s. In
one round of ten the host has less than 60 MiB left. So about one round of 20 fails, and the last changes have no part in it.

## Approach

Look at the rounds in which the host has less than 60 MiB left: how much the bomb takes between the count and the
stop, and how long the host needs to free the memory of ended processes. Perhaps the reserve of a small limit
(375 MiB here) has to be larger while a crowd grows.

## Prove

```sh
# one round; 50 rounds, one after the other on a machine with no other work: no process ended by the host
GUARD_REAL=cgroup kernels/linux/boot/check-guard.sh IMAGE WORKDIR ZIG v2bomb
```

# T-338: uml-inproc: a fork in the guest costs 1.6 to 1.8 times one of the host

**Source:** a consumer, 2026-12-26
**Category:** measurement
**Milestone:** M2
**Priority:** P3
**Effort:** M
**Status:** open

## Problem

300 times `fork()`, `_exit()` and `waitpid()` from a small Python program, best of three, on idle machines with
`vm-20261226-54e6f35`, in the guest and on the machine below it: AMD EPYC 9V74 0.30 and 0.19 s; Intel Platinum 8573C 0.90 and
0.52 s; another 8573C 1.28 and 0.70 s.

## Premise

The large difference between AMD and Intel comes from below the guest: a loop of `getppid()` there takes 0.27 s on
the AMD machine, and 0.58 and 0.72 s on the Intel ones, with the same kernel (6.18.64). The protections of the
CPUs are mostly off on both. podos cannot change that part. The factor of 1.6 to 1.8 between the guest and the machine
below is the same on both kinds, and it is the part of `uml-inproc`.

## Approach

Count the system calls of the host for one fork and exit in the guest (`strace -c`), and look for those that can go
together or wait: the copy of the mappings, the new host process from the pool, the end of the old one.

## Prove

```sh
kernels/linux/build.sh uml-inproc boot   # uml-inproc-bench.txt: forks in a second, before and after
```

# T-339: passt: one connection of 268 timed out after passt had stood still for 19 s

**Source:** the load test of `vm-20261226-54e6f35`, 2026-12-26
**Category:** defect
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** open

## Problem

In 2.5 hours of load, passt was stopped 67 times for 2 to 30 s with 4 connections open each time. 267 connections
went on, none hung, and one ended with "timed out" after a stop of 19 s. No byte was wrong. The network came back after
0.3 s and a login after 1.2 s, and the three connections beside it lived.

## Premise

The same test, stops of passt with 4 connections each:

| Kernel, passt | Stops | Went on | Hung | Lost |
| --- | --- | --- | --- | --- |
| candidate 10: `06b4c241`, `40bc6631` | 78 | 309 | 3 | 0 |
| candidate 11: `124ca0a7`, `0bf0bb96` | 44 | 176 | 0 | 0 |
| the release: `e50f96ed`, `4d979dfe` | 67 | 267 | 0 | 1 |

"Hung" is a connection that did not end while the test waited. The three came at stops of 11 and 30 s within three
minutes. The error of the release comes from the socket of the program (`ETIMEDOUT`), so one of the two TCP
stacks gave up. T-335 has open points in the same code: a FIN behind a gap, and the edge of the window. It is not
known whether one of them is the cause.

## Approach

Run only stops of passt (`ser.py` of the load test, T-340) with a capture of the packets on both sides, until it comes
again. Then look which side sent last, and what passt kept (patch `0015`).

## Prove

```sh
vm/passt/check.py
python3 ser.py NAME 500 20   # in the folder of the load test (T-340), with a VM that runs: stops of 20 s, none is lost
```

# T-340: The load test of a VM is only on a branch

**Source:** podos, 2026-12-26
**Category:** chore
**Milestone:** M1
**Priority:** P2
**Effort:** M
**Status:** open

## Problem

The test that found most faults of the VM in December 2026 is only on the branch `wip/drafts-20261226`, in
`drafts/soak/`. It runs a VM for hours with containers, databases and transfers with SHA-256, and stops the
disk, a process of the guest and passt at random. A session on another machine does not know it.

## Premise

Its programs are small (40 KB) and use Docker, ssh, Python and zstd. No root and no KVM is necessary. It needs 5 CPUs,
32 GB of memory and 40 GB of disk, so a runner of GitHub cannot take it as it is. It ran for the candidates 9 to 11
and for the release. It counts one lost connection as a fault, also a reset at 0 s that comes
from a new passt.

## Approach

Move it to `vm/soak/`, with names and texts by the rules of the repository and `shellcheck`. Pin the images that it
pulls. Add a small size for a runner with 4 CPUs and 16 GB, and a job of `vm.yml` that runs it for 20 minutes on a
candidate.

Until then, start it so, on a machine with Docker (`drafts/soak/README.md` has the rest):

```sh
git fetch origin wip/drafts-20261226 && git archive FETCH_HEAD drafts/soak | tar -x && cd drafts/soak
./soak.sh KERNEL PASST DISK.zst 20   # the three files of a vm-* release or of a candidate; troubles after 20 minutes
./result.sh                          # at any time: "RESULT: no fault", or the faults
./stop.sh                            # the end: powers the guest off, checks its disk
```

## Prove

```sh
vm/soak/soak.sh KERNEL PASST DISK.zst 20 && sleep 1200 && vm/soak/result.sh   # RESULT: no fault
```

# T-341: uml-inproc: at vm.max_map_count a refused munmap() is dropped, and a mapped file shows old private memory (GitHub #84)

**Source:** GitHub #84, 2026-12-26
**Category:** defect
**Milestone:** M1
**Priority:** P0
**Effort:** M
**Status:** done

## Problem

A program in a `uml-inproc` guest can read its own old private memory in place of a file that it has mapped.
There is no error. The wrong pages stay until the file is unmapped. The file on the disk is right.

## Premise

The host process of a program can have `vm.max_map_count` mappings (65,530). At that number the host answers
ENOMEM to an `munmap()` in the middle of a mapping, and `um_seg_unmap()` dropped the answer. The guest believed that
the memory was gone. A file that is mapped there next comes in by faults, and where the old memory lay there was no fault.

`mprotect()` had the same fault: 198 of 198 calls at the limit reported success and changed nothing.

## Approach

1. Look at each host call that changes a mapping. No answer is dropped.
2. When the host refuses, the mappings of guest pages make room (`um_evict()`), and the call comes again.
3. A program with more areas of private memory than the host process can have mappings hears ENOMEM, as on any machine
   (`um_maps_full()`). `rustc` is one. The limit of the guest cannot do that: Ubuntu sets it to a million.
4. When nothing can make room, the call of the program fails, or the program ends with a line in the log.
5. The check `stale5` shows the fault on the old kernel.

## Prove

```sh
kernels/linux/build.sh uml-inproc all   # the check stale5: no wrong page, in seven cases
```

## Done

2027-01-01, patch `inproc/0170`, release `vm-20270101-08e22e9`. The patch was read by two readers, and what they found is
in it.

| Test | `vm-20261226-54e6f35` | this release |
| --- | --- | --- |
| the example of the issue, 1 and 4 processors | 32,768 of 96,000 pages wrong | 0 |
| the same in a guest made by ToolKit 0.2.4 | 32,747 | 0 |
| 198 calls of `mprotect()` at the limit | 198 report success and change nothing | 198 report `ENOMEM` |
| the last step of `rustc` 1.100.1 (podssh, fat LTO) | fails, 5 mappings with wrong pages | passes in 19 min 57 s, 0 |

The first repair (2a28ddde) ended `rustc`: it holds more than 61,000 areas of private memory. `um_maps_full()` came
after that. Speed, 25 boots of each kernel in turns: 0.96 to 1.01 of the time for each call that changed. With `MemoryHigh=1T`,
the way around, the same step of `rustc` took 86 min.

Load test, 2027-01-01, 03:19Z to 09:45Z (6.4 hours). Each round of the example compares 96,000 mapped pages with a normal read.
No page was wrong, and no part failed:

| Kernel | Load | Rounds of the example |
| --- | --- | --- |
| `uml-inproc` of this release, guest made by ToolKit 0.2.4 | beside it 383 builds, 129 transfers of 431 MB through the router, 16,436 passes over 21.8 GB of memory | 3,807 |
| `uml-smp` of `podos-20261226-54e6f35`, 1 processor | the example only | 5,724 |
| `uml-smp` of `podos-20261226-54e6f35`, 4 processors | the example only | 4,526 |

What stays: a program can still end when the kernel has taken over very many single pages of its private memory (`O_DIRECT`,
shared futexes), for each splits a mapping at the host and is not counted. It ends with a line, and sees no wrong data.

An earlier repair is on the branch `wip/integrate-20261229` (patches 0170 and 0171). It was not taken: it calls
`um_evict()` without the lock of `um_tlb_sync()`, it can loop for ever for a program that is being loaded,
`mprotect()` over a hole fails in it, and a failed `mprotect()` can leave the area with the new flags. These four
were read in the code. It also turned on huge pages for programs under a memory limit, which makes T-260 worse.

# T-342: passt: what a reader found in the patches 0017 and 0018

**Source:** a reader of the release after `vm-20261226-54e6f35`, 2026-12-31
**Category:** defect
**Milestone:** M1
**Priority:** P3
**Effort:** S
**Status:** open

## Problem

1. `0017`: each old segment of a guest that comes in one batch uses one try of the SYN. With the usual limit of 7, the
   eighth resets the new connection. Without the patch the first one did.
2. `0017`: the second SYN counts as one that a timer has sent. So the first time to wait for an answer after the
   handshake is 3 s and not 1 s.
3. `0018`: with a link-local address in `-a`, or with no `-g`, passt does not know the link-local address of the
   guest before the guest has sent something. A connection from `::1` of the host then goes to `::`.

4. Not from these patches: a new connection from the host is reset about once in 2,200, right after a transfer of 1.5 GB. Seen on
   2027-01-01 two times with the passt of `vm-20261226-54e6f35` and one time with the new one. The cause is not known.

## Premise

Points 1 to 3 are read in the code, not shown by a test. None of them is worse than passt without the two patches.

## Approach

1. At most one SYN and one try for a batch. The other old segments get the reset only.
2. Do not mark the immediate SYN as a repeated one.
3. For a link-local `-a`, set the address and the link-local address of the guest.
4. A case of `vm/passt/check.py` for each of the three.
5. Find who sends the reset of point 4: a capture on both sides of passt, 2,000 connections after such a transfer.

## Prove

```sh
vm/passt/check.py   # the three cases: red without the repair, green with it
```
