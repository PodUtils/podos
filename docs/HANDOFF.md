# Handoff

This page gives a fresh session everything it needs to start work on `podos`
immediately.

## Work stopped on 2026-12-24

The owner stopped all code work on 2026-12-24, 10:50 UTC. Start no code work
until the owner says so. No release has the work of that day: the newest are
still `podos-20261216-ad0aa94` and `vm-20261218-b1258e1`.

### What `main` has

Linux 7.4 for each target but LKL (`uml-inproc` stays on 7.3.7), the VM image
with seed version 2, QEMU 11.2.0 with a fix of a thread crash, named hostfs
shares, discards that are sent one time, a disk that grows while the guest runs,
and round 1 of #70 and #81. `pvm-host` has `HOLD`. GitHub #80 is the request for
these versions.

### Branches, in the order of the merge

After each merge build the rows and counts of `TODO/INDEX.md` and
`TODO/PROGRESS.md` again. "Local" is a branch on the PC of the owner only.

| Branch | State | Open |
| --- | --- | --- |
| `wip/linux74-e` `afa43c6` | The review has no blocker. Run 51557617841 is green for the three UML targets, without storage and without the split of `boot/check.sh`. | The last commit repairs two checks and did not run. Run the boot checks of `uml` and `uml-smp` on it, then merge. |
| `mapcount74` `107d4ee`, local | T-169, the release blocker. Patch `linux-7.4/0100`: the check `refill` had 0 stale rounds on all three targets (run 51556485737; its `uml-smp` job is red for `hostvdso`, which `linux74-e` fixes). A review found that 0100 is not complete. 0101 to 0103 close the rest: they apply with `-F0`. | 0101 to 0103 are not built. The checks "upper" and "low" are called, but `boot/refill_upper.c` does not exist, so `/init` does not link: write it, or drop the last commit. Then a red and a green run, and a second review. |
| `wip/targets74-fix` `36ffe96` | T-117 and T-118: BPF on riscv64 and in the PVM guest. Run 51549596301: 9 jobs green, 3 open at the stop. | Merge when it is green. |
| `wip/meta` `01cbe02` | `podos-artifact-2` and `boot_requirements` (T-085). `uml` and `uml-smp` are green (run 51562583443). | Add the index rows of T-157 to T-161. Then `gpu` conflicts in nine files. |
| `wip/storage-fix` `49898a3` | A repair of `vm/boot/machine.sh`. Its text of `SECURITY.md` is on `main`. | `boot-smp` of run 51564878300 was open at the stop. |
| `wip/bunix-ingest-2` `14ebee1` | Round 2 of #70 and #81. `ci.yml` is green. | `images.yml` 51568322335 waited. The release `packages-20261224-23e83c9` failed with HTTP 403 (`docs/maintenance.md`, "A release"). Merge with no squash: the tag of the packages points to its commit. Compare the heads of the pull requests again. |
| `gpu` `f64e9ef`, local, one commit more than its state in `wip/gpu` | The port of #71 (0060 to 0075). `wip/gpu` also has commits "lab": do not merge those. | The checks of the reserve of host memory, of nbd and of gVisor (run 51564814065), then a review, then a test on a real GPU. |
| `wip/inproc` `ce4fca7` | `uml-inproc` on 7.4 with the fixes of #69, podnet#1029, T-168 and the shares of hostfs. See "The crash of uml-inproc". | A whole boot check, the 50 power-offs, a clean build in CI. 0115 comes from the next row. |
| `wip/inproc-mem` `1583d8c` | The memory guard (#78, T-162, T-163). With a real limit the old guard lost the guest 6 of 6 times, the new one 0 of 6. 15 of 16 tests of the new table pass. | `v2swapfull` had one panic on a base without the fix of the signal stack: run it 20 times on the new base. Then a review. |
| `wip/pvm-74` `9f5c363` | 0003 to 0043. The second review is done; 0038 to 0043 are its fixes. | Run 51566426370 (not started at the stop). `pvm-host` keeps `HOLD`: T-116 on the branch lists the open points. |
| `wip/check-patches` `0941745` | GitHub #80, ask 2: a check that finds a patch that upstream has. | The gate did not run on it. |
| `wip/records` `e0ccc28` | Records of #67 and others. | Merge after `inproc` and `gpu`. |

### The crash of `uml-inproc` (#69)

Two causes are proven and fixed: a flush of the TLB entered a host process that
ended, and signals filled the small signal stack of a new process. The test
kernel `e426d0d6` (7.3.7, all fixes but 0124) passes the boot check, podnet#1029
and 20 minutes of node, Java, Go, Rust, LuaJIT, gdb and strace with no fault.

| Kernel, the same full load | Time | Ends |
| --- | --- | --- |
| released | about 80 min | 4 |
| `a7ed49f7` (before the fixes of T-168) | 80 min | 0 |
| `e426d0d6` | 24 min, then stopped | 0 |

The plan was 3 to 4 hours of load before a release.

### What blocks a release

1. T-169 on `uml` and `uml-smp`: `mapcount74`.
2. `pvm-guest`: `targets74-fix`, and `pvm-74/0041` to `0043`. Outside of PVM the
   released kernel and that of 7.4 had a wrong `VmallocTotal` in 18 of 18 boots.
   0043 is the fix; no run shows it yet.
3. `uml-inproc` on 7.4, with hours of load.
4. `vm.yml` with a green `boot-smp`.
5. The speed of 7.4 against the released kernels on a quiet machine. In a first
   comparison under load the new `uml-smp` made 28 rounds of `unmap2` and the
   old one 32. That is no proof.
6. T-161: one of 50 power-offs of `uml-smp` by SIGTERM did not end.

Then: the rehearsal (`release.yml` with `publish=false`), the release, the
advisories for T-169 and for hostfs (#77), and the answers on the issues.

### Warnings on the released files

The pages of `podos-20261216-ad0aa94`, `vm-20261218-b1258e1` and
`vm-20261218-b15ffec` have warnings since 2026-12-24. `SECURITY.md` has the same
facts. Remove or change them only with a fixed release.

## State before 2026-12-24

This part describes the releases and the parts of the repository. Where it
differs from the section above, that section is right.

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
* The UML patch series is in `kernels/linux/patches/linux-7.4/`; the released
  kernels and `uml-inproc` have that of `linux-7.3.7/`. `kernels/README.md` has
  a row for each patch (`0045` is on `wip/t081-zswap-pool`). Two `wip/` branches hold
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
* `hypervisors/` builds static QEMU 11.2.0 (with the variants
  `qemu-pcache` and `qemu-pcid`; the releases have 11.1.3), Cloud Hypervisor
  55.0, Firecracker 1.19.0 (the releases have 1.18.0), r64m (arm64 hosts) and arm64emu-user (`hypervisors/README.md`,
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

## Next steps before 2026-12-24 (after the merges above)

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

0. Ask the owner if the work may go on ("Work stopped on 2026-12-24").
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

The questions for the owner are in `TODO/PROGRESS.md`. Call C6 (2026-12-09, `docs/decisions.md`): each release is the
latest release of GitHub, not a prerelease; the owner can reverse it. Q3
closed on 2026-12-05: the kernels carry BTF (T-035). Q2 (the
HTTP 403 of the Release step) closed on 2026-12-04: the
owner set the Actions workflow permissions to write. The research limits
noted in `#1` (UML seccomp mode, Linux-on-WASM status, PVM out-of-tree
testing) are tracked inside `T-002` and `T-004`.
