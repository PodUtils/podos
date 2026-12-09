# Handoff

This page gives a fresh session everything it needs to start work on `podos`
immediately.

## Current state (2026-12-09)

* `kernels/` builds the kernel targets: the unkernel bundle, `pvm-guest`,
  five `tcg-*` guests, `pvm-host`, `native-x86_64`, `native-arm64`, `uml`,
  `uml-smp` and `uml-smp-bbr3`, and the LKL library (`kernels/lkl/`).
  `kernels/README.md` describes the targets, the checks and
  the patch series. Every guest kernel builds netfilter in.
* `images/` builds the `agent-box`, `agent-box-dev` (T-043) and `host`
  images (Debian 13 from a pinned snapshot) as OCI, erofs and ext4 (`ext4.zst`), with a trust check,
  a smoke test, and the cross-rung check (`images/boot/check.sh`,
  `compare.py`). `images/README.md` describes them. Two builds give the
  same bytes, also between CI and another Ubuntu 24.04 host. The opt-in
  Incus profile (`images/incus/`, T-048) is a release bundle per image and
  arch, not a part of the default image.
* `docs/design.md` holds the design of GitHub #1. Ruling Q3 (2026-12-05): the
  kernels carry BTF (`kernels/linux/fragments/btf.config`, T-035).
* Branches `wip/t033-bpf` and `wip/t035-btf` are stale: `main` holds their
  changes (commits `ae5726b` and `ecb93b3`). The session account cannot
  delete a branch (HTTP 403).
* Branches `wip/t039-t040` and `wip/t040-static-hostprogs` are stale too:
  `main` holds their changes.
* Releases (`release.yml`):
  * `podos-20261208-766fa28`: T-040 static headers (`native-x86_64`),
    T-041, T-042, T-043 (`agent-box-dev`), T-045, T-047 and T-050.
  * `podos-20261208-22f8048`: adds T-044 part 1 (set descriptors and
    image manifests), the T-048 `incus` job, T-051 and T-052 (QEMU
    `host-loopback` of `-netdev user`).
  * Run 48211170396 (at `ab843ee`) is in progress: the T-040 libelf path
    fix, T-053 (UML tap fix, packet check), T-054 (`libpam-systemd`, the
    seed), T-055 (patch 0012, user time), T-056 (patch 0011, vector
    driver) and unkernel patch 0012 (a download tries again after an
    empty body).
* Workflows: `ci.yml` (the gate, on each push), `kernels.yml`,
  `images.yml` (each also callable), and `release.yml` (everything, the
  cross-rung check, one signed release, the images on
  `ghcr.io/podutils/podos`). The right to dispatch depends on the
  account of the session (`docs/maintenance.md`, "A run of a workflow").
  When the probe fails, a push also starts no run: open a
  `[gh action] requested` issue (as #9) for each run.
  Push no change of `.github/workflows` while a release runs: the tag of
  the release then fails with HTTP 403 (`docs/maintenance.md`, "A release").
* `scripts/verify-release.sh TAG` checks a published release.
* The boot checks use the static QEMU of a podos release
  (`kernels/linux/boot/qemu.sh`, pins in `kernels/linux/boot/qemu.env`),
  not the QEMU of the host.
* `scripts/test-machine.sh` asks the fleet for a test machine (KVM, a
  container build with network); `docs/maintenance.md` gives the steps.
  On a fleet container, mmdebstrap needs `PODOS_MMDEBSTRAP_MODE=unshare`
  (no `mknod`). `release` may not close the issue: close it with
  `gh api -X PATCH .../issues/N -f state=closed`.
* Hosted sessions cannot fetch GitHub archive tarballs; the local unkernel
  proof runs with `KW_VK=0 KW_VA=0` (`docs/hosted-sessions.md`). The image
  build needs root; arm64 images build on GitHub's arm64 runner.
* `hypervisors/` builds static QEMU 11.1.3 (with the variants
  `qemu-pcache` and `qemu-pcid`), Cloud Hypervisor 55.0, Firecracker
  1.18.0, r64m (arm64 hosts) and arm64emu-user (`hypervisors/README.md`,
  `hypervisors.yml`). `hypervisors/artifact.py` writes a manifest
  `NAME-ARCH-artifact.json` for each build. Release `podos-20261205-1ba8863` holds them with every kernel and
  image; `scripts/verify-release.sh TAG --all --hypervisors` passed on it.
* The unkernel build carries patches 0009 (a failed download tries again,
  also after HTTP 404) and 0010 (xwayland-satellite from the Fedora 43
  updates repository: Koji removed the pinned copy). An upstream pin that
  goes away stops the release: probe the pins of the upstream tree before
  a release request (`kernels/unkernel/patches/README.md`).
* Pinned `PodUtils/podcrates` release for watchers and `issue-sync.yml`:
  `v0.91.0` (commit `f688116c71154f00d832db298d0c1f5c3ef68dba`).

## Open GitHub issues

GitHub #25 (a tracker) lists each open issue of podos and each sibling
issue addressed to podos, with its state and who owes what.

| Issue | Subject | Entries |
| --- | --- | --- |
| #2 | COORD-001: kernels and the unkernel bundle for podvm's rungs (to podvm) | T-007 to T-012, T-015, T-016 (done) |
| #3 | COORD-002: the podos images for podinit (to podinit) | T-005, T-038 |
| #5 | COORD-004: every kernel, image and hypervisor of PodUtils is built by podos (to all) | T-021, T-023, T-024 |
| #7 | COORD-006: qemu-pcache, qemu-pcid and the kernel of a podvm guest (to podvm) | T-022, T-025 |
| #14 | COORD-009: static r64m and arm64emu-user (to podvm) | T-029, T-030 |
| #22 | Set digests, a release index, a latest pointer, kernel built-ins | T-044 to T-047 |
| #23 | An opt-in Incus container profile | T-048 |
| #24 | The UML kernel cannot mount the unkernel Zstd EROFS image | T-041, T-044 |
| #25 | Meta: the open issues of podos and of the siblings | tracker |
| #26 | COORD-012: podos signs at main; the set schema of `podcrates#308` (to podcrates) | T-044, T-045, T-046 |
| #31 | COORD-014: CONFIG_DUMMY in the guest kernels, the answer to `podvm#790` (to podvm) | T-050 |
| #32 | The UML kernels panic in `vector_net_open` on the tap transport | T-053 |
| #33 | agent-box under UML: `user@0.service` and a seed | T-054 |
| #34 | The requirements of the UML kernels on a locked-down host | T-055 |

## Next steps (in this order)

1. Answer each new ask of podvm (#2, #7, #14), podinit (#3) and podcrates
   first. Close #14 when `PodUtils/podvm#750` closes, #2 when
   `PodUtils/podvm#717` closes, #7 when `PodUtils/podvm#739` closes and
   #31 when `PodUtils/podvm#790` closes; amend #5 for each sibling answer.
2. When run 48211170396 ends: run
   `scripts/verify-release.sh TAG --all --hypervisors` on the new release.
3. Close T-053, T-054 and T-055 when the release proves them. Items 7 and
   8 of T-055 (the numbers) need a fleet machine. Close #32, #33 and #34
   with them.
4. Close T-040: compare the headers packages of the release with local
   builds. `native-x86_64` must show headers `b227c542...`.
5. Close T-052: send the COORD answer to `PodUtils/podvm#795`.
6. T-044 and T-046 wait for `PodUtils/podcrates#308`. T-048 needs an arm64
   KVM host. T-020, T-026, T-032, T-036, T-038 and T-049 wait for their
   start conditions (`TODO/PROGRESS.md`).
7. Keep a watch on `.work/watch.log` for `COORD-NNN ... (to podos)` and
   `(to all)` issues of every sibling, and answer each ask first.
8. Operational facts: `gh release` is refused (use `gh api` REST and
   asset URLs). The git.kernel.org snapshot can answer 200 with an empty
   body (unkernel patch 0012 retries). The scratchpad is shared between
   workers: each worker uses its own subdirectory.

Local build trees (`.work/linux`, `.work/lkl` and `.work/hypervisors`) use
about 40 GB. When the disk is low, remove `.work/lkl` and
`.work/hypervisors` before a local kernel build.

## Talk with podvm on GitHub #2

* Amend the body of #2: one `state:` line per item. Do not add status
  comments. Start from the live body (`gh api repos/PodUtils/podos/issues/2
  --jq .body`) and keep its `pod-todo:state` block, which `issue-sync`
  writes (#2 has the label `confirmed`).
* Release `podos-20261205-1ba8863` (`release.yml`) holds every kernel
  target with its `artifact.json`, the unkernel bundle, the LKL library,
  both images, the hypervisors and their manifests;
  `scripts/verify-release.sh` passed on it. When the dispatch probe passes, dispatch a full release directly;
  else open a `[gh action] requested` issue. The
  Release step stops at once when `main` changed `.github/workflows` after
  the commit of the run (`docs/maintenance.md`, "A release"); for another
  fault it tries 6 times. After 6, publish the same artifacts with no new
  build: ask for `release.yml` with `from_run` set to the id of that run
  (each of its jobs but publish must have passed; the release names that
  run's commit).
* #4 (the answer to `PodUtils/podvm#728`) is closed. The owner ruled on
  2026-12-03 that podos builds every kernel, image and hypervisor; #5
  tells the siblings. Amend #5 like #2.
* podvm sends each kwemu (JIT) patch through `PodUtils/podvm#717` or a
  COORD issue of podvm. Add it to `kernels/unkernel/patches/unkernel/`
  with the next number and a row in `kernels/unkernel/patches/README.md`,
  then run `kernels/unkernel/build.sh all` (it runs the smoke test).

## First steps for the next session

1. Run `sh scripts/session-start.sh` (or `--no-watchers` plus the two
   `--run-watcher` daemon tasks on Gemini / Antigravity Cloud) and source
   `. ./scripts/cloud-env.sh`.
2. Read `TODO/PROGRESS.md` and follow its work order. Read GitHub #2 and
   #3 and podvm#717 for new asks first.
3. Coordinate with `PodUtils/podvm` (for `--podvm-tier host`, KVM, and UML
   contracts in `PodUtils/podvm#715`) and `PodUtils/podinit` (for `adopt`,
   `replace`, and `agent-box` layer split in `PodUtils/podinit#6` and `#7`)
   using `COORD-NNN: subject (to OTHER)` issues in `PodUtils/podos`.

## Relevant upstream crates and sibling references

* `PodUtils/podcrates` (`v0.91.0`): `pod-todo`, `pod-release` (Sigstore
  `SHA256SUMS.sigstore.json` verification), `pod-lab`.
* `PodUtils/podvm#715`: proposed `--podvm-tier host` and rung benchmarks.
* `PodUtils/podinit#4`, `#5`, `#6`, `#7`: host convergence, tuning formulas,
  `agent-box:debian13`, and `adopt`/`replace` modes.

## Open blockers and questions

None. Q3 closed on 2026-12-05: the kernels carry BTF (T-035). Q2 (the
HTTP 403 of the Release step) closed on 2026-12-04: the
owner set the Actions workflow permissions to write. The research limits
noted in `#1` (UML seccomp mode, Linux-on-WASM status, PVM out-of-tree
testing) are tracked inside `T-002` and `T-004`.
