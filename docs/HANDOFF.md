# Handoff

This page gives a fresh session everything it needs to start work on `podos`
immediately.

## Current state (2026-12-16)

* `vm/` (T-094) is new: an Ubuntu 24.04 disk and a static passt, for a VM
  that is an ordinary process of a host with no KVM, no root and no
  namespace. `vm.yml` builds, boots and publishes them. The first release is
  `vm-20261216-b1afa09` (run 49861353494): each asset was downloaded, its
  signature checked, and the machine booted from it. A tag `vm-*` is never
  the "latest" release.
* The target `uml-inproc` (T-095) is new and on hold: `HOLD` in
  `kernels/linux/targets/uml-inproc.env`. No release carries it, and no one
  may use a build of it. The series of its author is in
  `patches/linux-7.3.7/inproc/`. Its author releases it after one hour of
  load under memory pressure ("rel4").
* The target list and the series of 2026-12-16 are on `main`: #49 and #51 to
  #62 are merged, #50 is closed. Run 49834046410 of `kernels.yml` passes for
  each target.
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
* The UML patch series is `kernels/linux/patches/linux-7.3.7/0001` to
  `0044` and `0046` to `0050` (`0045` is on `wip/t081-zswap-pool`);
  `kernels/README.md` has a row for each. Two `wip/` branches hold
  unfinished work (see "Next steps"): `wip/t081-zswap-pool` (0044 for every
  target, a swap check in the QEMU boot checks, patch 0045 of T-082 written
  and not built) and `wip/t083-userfaultfd` (`CONFIG_USERFAULTFD=y`, a
  `userfaultfd_check()` in `kcheck.c`). Merge each onto `main` when its
  proof passes.
* `podos-20261216-ad0aa94` (run 49869377304) is the latest release, the first
  with patches 0034 to 0048. It has no `0049` and no `0050`.
  `verify-release.sh TAG --hypervisors` passes. Left: the same with `--all`
  (it needs 20 GB of disk), then the rest of step 2 of "Next steps".
* Releases (`release.yml`), newest first:
  * `podos-20261209-20df62d` (run 48287292046): the latest release of
    GitHub. Patch 0026 (T-062) and patches 0027 to 0033 (T-064, T-065,
    T-066). `verify-release.sh TAG --all --hypervisors` passes.
  * `podos-20261209-fdc1262` (run 48261428796): The UML series of T-058, the SIGTERM fix of T-059 and patch
    0025 of T-061, with the bench assets `uml*-bench.txt`.
    `scripts/verify-release.sh TAG --all --hypervisors` passes (cosign
    v3.1.6 from the sigstore release, checked with its checksum file).
  * `podos-20261209-1fe6766`: the first release of GitHub (call C6)
    that is the latest release, the first with `release-index.json` (T-044, T-046).
    `pod-release verify --repo PodUtils/podos --branch main --commit SHA
    DIR release-index.json` of podcrates v0.91.0 passes on it.
  * `podos-20261209-ab843ee`: T-040 (the same headers bytes in CI and on
    a local host), T-053 (UML tap and packet check), T-054, T-055, T-056.
  * `podos-20261208-22f8048`: the set descriptors and image manifests,
    the Incus bundles (T-048), T-051, T-052.
  * `podos-20261208-766fa28`: T-041, T-042, T-043, T-045, T-047, T-050.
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
  `NAME-ARCH-artifact.json` for each build. Each release holds them with every kernel and image.
* The unkernel build carries patches 0009 (a failed download tries again,
  also after HTTP 404), 0010 (xwayland-satellite from the Fedora 43
  updates repository), 0011 (busybox-static r32) and 0012 (a download
  tries again after an empty or wrong file). An upstream pin that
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
| #25 | Meta: the open issues of podos and of the siblings | tracker |
| #26 | COORD-012: the signer at main; ask 3: `pod_release::manifest` reads the image and set manifests (to podcrates) | T-044 to T-046 (done) |
| #31 | COORD-014: `CONFIG_DUMMY`, the answer to `podvm#790` (to podvm) | T-050 (done) |
| #36 | uml-smp: the seccomp-mode series and its follow-ups | T-058, T-064, T-065 (done), T-066, T-074 |
| #39 | uml-smp: the TLB flush does not reach other UML CPUs | T-067 |
| #40 | uml-smp: FD 3 in each seccomp stub | T-068, T-078 |
| #41 | The UML performance backlog | T-069, T-070, T-071 |
| #42 | Incus in a uml-smp guest | T-072, T-073 |
| #44 | COORD-016: boot_requirements and the PVM roles, the answer to COORD-182 (to podcrates) | T-085 |
| #45 | uml, uml-smp: the ubd COW file loses bitmap bits | T-086, T-087 (done) |
| #46 | Persistent UML machines: a state that moves between hosts | T-088, the design in `vm/STATE.md` |
| #48 | Checked cold-start profiles | T-090 |

## Next steps (in this order)

1. Answer each new ask of a sibling first. Close #2, #7, #14 and #31
   when podvm closes `PodUtils/podvm#717`, `#739`, `#750` and `#790`;
   amend #5 for each sibling answer.
2. A run of `release.yml`: when it ends, run `scripts/verify-release.sh
   TAG --all --hypervisors` (install `cosign` first if it is missing:
   the sigstore release binary, checked with its checksum file). Then close
   the entries that the release proves (each is `partial` with "A release
   proves it" in `TODO/PROGRESS.md`), and #36, #39 and #45. Then put the new
   `uml-smp` into `vm/boot/kernel.env` and remove `UML_SMP_SKIP`. If the run
   failed, read the log of the failed job first; do not dispatch it blind.
   Then, when the author of `uml-inproc` releases the series: apply it to a
   kernel tree, cut it with `kernels/linux/inproc-split.py`, run
   `build.sh uml-inproc all` and `vm/boot/check.sh`, remove `HOLD`, and
   dispatch `vm.yml` with `release`. `vm.yml` and `kernels.yml` take the
   kernel as soon as `HOLD` is gone. Keep patches `0049` and, when the
   author has not taken it, `inproc/0118`: `vm-state` (T-088) needs both.
3. T-085 (P1, a sibling ask): `boot_requirements` in each kernel
   manifest (`kernels/linux/artifact.py`), then amend #44 with the exact
   shape and the first release tag. The proposed design: `cpu_isa_level`
   from the config (a closed list for each architecture; the default
   targets are the baseline of their architecture, call C4); `mode` (the
   default mode) and `modes` (a list of `{mode, isolation_grade}`) with
   the modes `host`, `kvm-guest`, `pvm-guest`, `tcg-guest`,
   `uml-ptrace`, `uml-seccomp` and the grades `untrusted`, `trusted`,
   `none`; `ncpus_verified` from a target value that `check.sh` also
   uses; `static_release_compliant`.
4. T-084 step 2: give `ci.yml` the pinned zig so that `scripts/check.sh
   boot` runs on each push (no release may run while `ci.yml` changes).
5. `wip/t081-zswap-pool` (T-081 step 4, T-082): run `build.sh
   native-x86_64 all` and the four other `tcg-*` with `all` (their swap
   disk is untested; `virtio-blk-ccw` on s390x), `uml-smp all`; then add
   0045 to `uml-smp.env` and `uml-smp-bbr3.env` and compare the
   `forkburst` mapping counts and the `fork_exec` bench before and after.
   The commit text and the entries give the state.
6. `wip/t083-userfaultfd` (T-083): run the config stage of the three UML
   targets and `build.sh uml all` (the `userfaultfd` check), then merge.
7. T-075: the "hang" of Docker under host CPU load can be lost console
   output (the entry, "Correction"): judge each boot by a guest marker on
   hostfs, then look at the UML console path. A fleet test machine
   (`scripts/test-machine.sh`) keeps the load off this host.
8. The rest of the work order of `TODO/PROGRESS.md`: T-066 steps 2 and
   3, T-070, T-071 items, T-078, T-073 (the root size or an Incus layer).
9. Keep a watch on `.work/watch.log` for `COORD-NNN ... (to podos)` and
   `(to all)` issues of every sibling.
10. Operational facts: `gh release` is refused (use `gh api` REST and
   asset URLs). Push no change of `.github/workflows` while a release
   runs. The scratchpad is shared between workers: each worker uses its
   own subdirectory. A container restart stops the background commands
   and monitors of the session: start them again. The gate needs
   `shellcheck` (`pip install shellcheck-py`); a kernel build needs the
   host packages of `kernels/README.md` (`debhelper` for a `.deb`
   target). `kernels/linux/boot/check.sh` runs under `set -euo pipefail`
   for each target: after an edit of it or of a boot C file, run
   `scripts/check.sh boot` and the boot check of one non-UML target too.
   Workers prove a change only on the targets they build: the lead runs
   one non-UML boot check before each release.

Local build trees (`.work/linux`, `.work/lkl` and `.work/hypervisors`) use
about 40 GB. When the disk is low, remove `.work/lkl` and
`.work/hypervisors` before a local kernel build.

## Talk with podvm on GitHub #2

* Amend the body of #2: one `state:` line per item. Do not add status
  comments. Start from the live body (`gh api repos/PodUtils/podos/issues/2
  --jq .body`) and keep its `pod-todo:state` block, which `issue-sync`
  writes (#2 has the label `confirmed`).
* Each release of `release.yml` holds every kernel target with its
  `artifact.json`, the unkernel bundle, the LKL library, the images, the
  hypervisors and their manifests. This session dispatches it directly
  (the dispatch probe passes); when the probe fails, open a
  `[gh action] requested` issue. The Release step stops at once when
  `main` changed `.github/workflows` after the commit of the run
  (`docs/maintenance.md`, "A release"); for another fault it tries 6
  times. A failed job can run again with `gh api -X POST
  repos/PodUtils/podos/actions/runs/ID/rerun-failed-jobs` after the run
  ends.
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

None. Call C6 (2026-12-09, `docs/decisions.md`): each release is the
latest release of GitHub, not a prerelease; the owner can reverse it. Q3
closed on 2026-12-05: the kernels carry BTF (T-035). Q2 (the
HTTP 403 of the Release step) closed on 2026-12-04: the
owner set the Actions workflow permissions to write. The research limits
noted in `#1` (UML seccomp mode, Linux-on-WASM status, PVM out-of-tree
testing) are tracked inside `T-002` and `T-004`.
