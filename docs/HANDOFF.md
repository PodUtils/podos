# Handoff

This page gives a fresh session everything it needs to start work on `podos`
immediately.

## Work in progress (2026-12-24)

`main` has the VM image with seed version 2 and QEMU 11.2.0. No release has
them yet. The rulings of 2026-12-24 are in `docs/decisions.md`. Merge in this
order; run the record check after each merge:

1. `wip/bunix-ingest` at `32e70df` (#70, #81, round 1): merge when the Debian
   web checks are green. Round 2 is `wip/bunix-ingest-2`. The heads of the pull
   requests moved again: compare before a release.
2. `wip/linux74-b` (UML on Linux 7.4, 0051 to 0057): add `vdso` to the noperso
   boots, compare the target of 0057 with the stub pages, remove the workflow
   `stubmaps`, then one green `kernels.yml` on a runner. 0056 (a lost wake in the
   idle, up to 500 ms) comes behind it.
3. `wip/meta` (`podos-artifact-2`), then `wip/targets74` (squash; PVM waits for
   its review; LKL stays on its pin, `wip/lkl74`).
4. `wip/storage-3`: not ready. The review found `/dev/mem`, a shared run
   directory and `links`: named shares replace `links`.
5. `gpu` (0060 to 0073, the port of #71): tests and a review are open.
6. `inproc` (`d928287`, GitHub #69): the cause is proven, the review has no
   blocker. Points A to F, the boot check and the test as PID 1 are open. Then
   `inproc-patch` (podnet#1029, 11 points of its review), `inproc-mem` (#78),
   and the move of the series to 7.4.

A release waits for all of these, and for `qemu-pcache` (`qemu112-b`).

## Current state (2026-12-18)

* The parts of `PodUtils/bunix` (a Linux system in a browser tab) that belong
  to podos are new (T-105 to T-108, 2026-12-23, one pull request):
  the unkernel bundle at `0f20c071` with the options of a distribution with
  systemd (`kernels/unkernel/OPTIONS.md`), `unkernel64.wasm`, the image `web`
  (`images/web/README.md`), its golden snapshot and its system checks
  (`images/web/system/`), `web.yml`, and a container for the image build
  (`images/tools/container.sh`). `images/systems/` has Ubuntu, Arch Linux ARM
  and Alpine for the same contract, and features (programming tools, Podman,
  Docker, x86-64 programs, desktops) as read-only layers. To check a branch:
  `images.yml` with `images=web`, `kernels_run=RUN` and `web_run=this` builds
  the image and runs all checks in Node and in Chrome (about 65 minutes); with
  `images=none` and `web_run=RUN` it checks an image that is there. Its
  artifact `web-set` names the forms of a machine that passed (`profiles`).
  bunix holds the page, the disk, the memory,
  the network and the desktop, and pins a release of podos.
* `vm/` (T-094) is new: an Ubuntu 24.04 disk and a static passt, for a VM
  that is an ordinary process of a host with no KVM, no root and no
  namespace. `vm.yml` builds, boots and publishes them. The newest release is
  `vm-20261218-b1258e1` (run 50372038308 published the files of run
  50337094060, commit `b1258e1`): the kernel `uml-inproc`, version 10 of its
  series (T-095), and the disk, passt and `vm-state` of `vm-20261218-b15ffec`
  with the same bytes. The SHA-256 of its `SHA256SUMS` is
  `e038ad0a97a4169e4333bcbff8d148c5eebcb02390c18c3ab2e51d17723d8934`.
  `vm-20261218-b15ffec` (run 50268893847 published the files of run
  50199435141) has version 9. Runs 50027298477, 50068165703, 50099167645 and
  50160031051 are withdrawn: do not publish them. A tag `vm-*` is never the
  "latest" release.
* The target `uml-inproc` (T-095) has no `HOLD`: `patches/linux-7.3.7/inproc/`
  holds version 10, the author's 0001-0012 (`ee8373f5`). It has the fix of
  T-102 (0011) and a cure by reading of T-098 (0012). Version 9 (`6c05c6b5`,
  with the cure of T-100, GitHub #68) stays in `vm-20261218-b15ffec`. T-095
  gives the history of each version and what podos still owes.
* Run 49834046410 of `kernels.yml` passes for each target of `main` but
  `uml-inproc`, which had `HOLD` then.
* `kernels/` builds the kernel targets: the unkernel bundle, `pvm-guest`,
  five `tcg-*` guests, `pvm-host`, `native-x86_64`, `native-arm64`, `uml`,
  `uml-smp` and `uml-smp-bbr3`, and the LKL library (`kernels/lkl/`).
  `kernels/README.md` describes the targets, the checks and
  the patch series. Every guest kernel builds netfilter in.
* `images/` builds the `agent-box`, `agent-box-dev` (T-043), `host` and `web`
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
  `verify-release.sh TAG --hypervisors` passes, and each of the 262 assets
  has the sum of `SHA256SUMS`.
* Older releases: `gh api repos/PodUtils/podos/releases --jq '.[].tag_name'`.
  `scripts/verify-release.sh TAG --all --hypervisors` checks each of them.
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
* The unkernel build carries patch 0007 (a failed, empty or wrong download
  tries again). An upstream pin that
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
| #25 | Meta: the open issues of podos and of the siblings | tracker |
| #26 | COORD-012: the signer at main; ask 3: `pod_release::manifest` reads the image and set manifests (to podcrates) | T-044 to T-046 (done) |
| #31 | COORD-014: `CONFIG_DUMMY`, the answer to `podvm#790` (to podvm) | T-050 (done) |
| #40 | uml-smp: FD 3 in each seccomp stub | T-068, T-078 |
| #41 | The UML performance backlog | T-069, T-070, T-071 |
| #44 | COORD-016: boot_requirements and the PVM roles, the answer to COORD-182 (to podcrates) | T-085 |
| #46 | Persistent UML machines: a state that moves between hosts | T-088, the design in `vm/STATE.md` |
| #63 | COORD-017: the tag `vm-*` in the state blocks (to podcrates) | |
| #48 | Checked cold-start profiles | T-090 |

## Next steps (in this order)

1. Answer each new ask of a sibling first. Close #2 and #31
   when podvm closes `PodUtils/podvm#717` and `#790`;
   amend #5 for each sibling answer.
2. T-095: version 10 is released (`vm-20261218-b1258e1`). Do not publish run
   50027298477, 50068165703, 50099167645 or 50160031051. Next: T-088 step 7
   and #46, the state test on two runtimes; T-102 step 3, a proof on a
   wrapped value of lxcfs; then `HZ=250` and the other items of T-095 steps
   4 and 5. `vm.yml` and `kernels.yml` take the kernel, because the target
   has no `HOLD`. Keep patch `0049` in front of the series (the base of
   `inproc-split.py` has it): a save of a running machine (T-088) needs it.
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
