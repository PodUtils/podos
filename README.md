# podos

`podos` is the PodUtils distribution: one kernel tree and one userland, built
once from one source for every way `PodUtils/podvm` can run a kernel. `podos`
produces kernel and image artifacts; it does not execute guests or mutate
hosts itself.

## Status

The latest release is `podos-20261226-54e6f35`. It
holds every kernel target but `pvm-host` (on hold, T-116), the images, the LKL library, the hypervisors, a
manifest for each build, `SHA256SUMS` and its keyless cosign signature
`SHA256SUMS.sigstore.json`. The images are on `ghcr.io/podutils/podos`.
`scripts/verify-release.sh TAG` checks a published release. The parts of the VM have a release of
their own: `vm-20261226-54e6f35` (`vm/README.md`). `docs/HANDOFF.md` has the state of the work,
and `TODO/PROGRESS.md` the open work.

## What podos builds

* Kernels (`kernels/`, one pinned toolchain; each Linux target has an
  `artifact.json` manifest):
  * `native-x86_64` and `native-arm64`: a host kernel package that also
    boots directly as a KVM guest of podvm's machine tier;
  * `pvm-guest` and `pvm-host`: Linux 7.4 with the PVM patches
    (`kernels/linux/PVM-SECURITY.md`);
  * `tcg-arm64`, `tcg-riscv64`, `tcg-loongarch64`, `tcg-ppc64le` and
    `tcg-s390x`: guests for QEMU under TCG;
  * `uml-smp` and `uml-smp-bbr3`: User-Mode Linux as a static host
    program;
  * `uml-inproc`: User-Mode Linux that runs guest programs in its own host
    processes, the kernel of the VM (`vm/`);
  * the unkernel bundle (`unkernel.wasm`, Linux on wasm64 with the kwemu
    CPU, `unkernel64.wasm` for a guest of more than 4 GiB, and two erofs
    distro images);
  * the LKL library (`liblkl.a` for musl).
* Built-in kernel tuning on every target that runs a userland (zswap with
  `zstd` and `zsmalloc`, BBR and `fq`, MGLRU, THP `madvise`). BTF in each
  Linux target, and sched_ext and BPF LSM in each but UML (ruling Q3).
* Userland images (`images/`): a trusted `host` image and the untrusted
  `agent-box` image, Debian 13 from a pinned snapshot, for amd64 and arm64,
  in OCI, erofs and ext4 formats. `web` is the image of a Linux system in a
  browser tab (`PodUtils/bunix`), with a golden snapshot for the unkernel
  bundle.
* Hypervisors and emulators (`hypervisors/`): static QEMU with the
  variants `qemu-pcache` and `qemu-pcid`, Cloud Hypervisor, Firecracker, and
  the user-mode emulators r64m and arm64emu-user.
* The parts of a VM that is an ordinary process (`vm/`): an Ubuntu 24.04
  disk and a static passt as its network, for hosts with no `/dev/kvm`, no
  root and no namespace.
* A release (`.github/workflows/release.yml`) builds all of the above but the
  VM from one commit, runs the cross-rung check of each image, and publishes one
  signed release. `vm.yml` does this for the VM, with a tag `vm-DATE-SHORT`.

## Relationship to PodUtils

* `PodUtils/podcrates`: shared tooling, installer core, release verification
  (`pod-release`), and the pinned watchers (`v0.91.0`).
* `PodUtils/podvm`: selects the execution rung (native host rung, KVM, UML,
  TCG, unkernel) to run `podos` artifacts. It pins the releases of podos.
* `PodUtils/podinit`: installs `podos` on root hosts via `podinit adopt` and
  `podinit replace` (`PodUtils/podinit#7`) and verifies converged state with
  `podinit verify --json`.
* `PodUtils/bunix`: runs the unkernel bundle and the image `web` in a browser
  tab. It pins the releases of podos.
* `PodUtils/podnode`: tracks distribution updates and coordinates fleet
  reboots.
* `PodUtils/static-pkgs`: builds pinned static third-party binaries, except
  the hypervisors and kernels, which podos builds.

## Documents

* [AGENTS.md](AGENTS.md)
* [docs/design.md](docs/design.md)
* [kernels/README.md](kernels/README.md)
* [images/README.md](images/README.md)
* [images/web/README.md](images/web/README.md)
* [hypervisors/README.md](hypervisors/README.md)
* [vm/README.md](vm/README.md)
* [kernels/unkernel/patches/README.md](kernels/unkernel/patches/README.md)
* [kernels/linux/PVM-SECURITY.md](kernels/linux/PVM-SECURITY.md)
* [docs/HANDOFF.md](docs/HANDOFF.md)
* [docs/decisions.md](docs/decisions.md)
* [docs/hosted-sessions.md](docs/hosted-sessions.md)
* [docs/maintenance.md](docs/maintenance.md)
* [TODO/PROGRESS.md](TODO/PROGRESS.md)
* [TODO/ROADMAP.md](TODO/ROADMAP.md)
* [SECURITY.md](SECURITY.md)

## License

`0BSD` ([LICENSE](LICENSE)).
