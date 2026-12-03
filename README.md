# podos

`podos` is the PodUtils distribution: one kernel tree and one userland, built
once from one source for every way `PodUtils/podvm` can run a kernel. `podos`
produces kernel and image artifacts; it does not execute guests or mutate
hosts itself.

## Status

Skeleton: design and work record only; no release exists on 2026-12-01 (T-001
to T-006 are open).

## Planned capabilities

* One kernel tree producing multiple release targets from one source:
  * `x86_64` and `arm64` native and KVM microVM guest kernels;
  * PVM host (`CONFIG_KVM_PVM=m`) and PVM guest (`CONFIG_X86_PIE`,
    `CONFIG_PVM_GUEST`) kernels based on `virt-pvm/linux` (`pvm-612`);
  * User-Mode Linux (`ARCH=um`) for rootless hosts, carrying SMP and network
    fixes;
  * Researched experimental user-space or WebAssembly kernel targets (T-002).
* Built-in kernel and sysctl tuning (`zstd` and `zsmalloc` built in for
  zswap, BBR and `sch_fq` built in, MGLRU enabled, THP `madvise`).
* One userland building two images from shared base layers: a trusted host
  image and the untrusted `agent-box` image, keeping strict separation across
  the trust boundary.
* Multiple image formats from one build: OCI for container rungs, and erofs
  or ext4 for VM, UML, and user-space rungs.
* Reproducible per-architecture releases published on `ghcr.io/podutils/podos`
  with `SHA256SUMS` and Sigstore provenance attestations.

## Relationship to PodUtils

* `PodUtils/podcrates`: shared tooling, installer core, release verification
  (`pod-release`), and watchers (`v0.88.0`).
* `PodUtils/podvm`: selects the execution rung (native host rung, KVM, UML,
  TCG) to run `podos` artifacts.
* `PodUtils/podinit`: installs `podos` on root hosts via `podinit adopt` and
  `podinit replace` (`PodUtils/podinit#7`) and verifies converged state with
  `podinit verify --json`.
* `PodUtils/podnode`: tracks distribution updates and coordinates fleet
  reboots.
* `PodUtils/static-pkgs`: supplies pinned static helper binaries when needed.

## Documents

* [AGENTS.md](AGENTS.md)
* [docs/HANDOFF.md](docs/HANDOFF.md)
* [docs/decisions.md](docs/decisions.md)
* [docs/hosted-sessions.md](docs/hosted-sessions.md)
* [docs/maintenance.md](docs/maintenance.md)
* [TODO/PROGRESS.md](TODO/PROGRESS.md)
* [TODO/ROADMAP.md](TODO/ROADMAP.md)
* [SECURITY.md](SECURITY.md)

## License

`0BSD` ([LICENSE](LICENSE)).
