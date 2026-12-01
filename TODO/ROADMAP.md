# Roadmap

The milestones of `podos`, in order. Open work is recorded in `TODO/`. Every
entry listed under a milestone matches that milestone in `TODO/INDEX.md`.

## M0: Bootstrap, build pipeline, and design

T-001 sets up the build scripts, pin verification, CI gate, and record checks.
T-002 completes the user-space kernel research (UML seccomp mode,
Linux-on-WASM, browser emulators) and fixes the distribution design for
GitHub #1. Exit: CI gate is green on each push and the design specifies exact
kernel configs, image layers, and artifact formats.

## M1: Kernel targets and built-in tuning

T-003 builds native `x86_64` and `arm64` KVM kernels with built-in tuning
(`zstd`, `zsmalloc`, BBR, `sch_fq`, MGLRU, THP `madvise`). T-004 adds the PVM
host and guest targets (`virt-pvm/linux` `pvm-612`) and User-Mode Linux
(`ARCH=um`) with SMP and network fixes. Exit: each kernel target builds
reproducibly and boots with `zstd` active for zswap on first boot.

## M2: Shared-layer userland images and multi-format output

T-005 builds one userland into two images from shared base layers (trusted
host image and untrusted `agent-box`) and exports OCI, erofs, and ext4
artifacts from the same build. Exit: images keep strict trust-boundary
separation and match digests across rebuilds.

## M3: Cross-rung verification, release publishing, and QA

T-006 wires tagged multi-arch publishing to `ghcr.io/podutils/podos` with
`SHA256SUMS` and Sigstore attestations, and proves the same userland boots on
native, KVM, UML, and TCG rungs with identical `podinit verify --json`
results. Exit: first tagged beta release passes all gates and blind QA.
