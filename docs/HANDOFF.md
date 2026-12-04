# Handoff

This page gives a fresh session everything it needs to start work on `podos`
immediately.

## Current state (2026-12-04)

* `kernels/` builds the kernel targets: the unkernel bundle, `pvm-guest`,
  five `tcg-*` guests, `pvm-host`, `native-x86_64`, `native-arm64`, `uml`,
  `uml-smp` and `uml-smp-bbr3`, and the LKL library (`kernels/lkl/`).
  `kernels/README.md` describes the targets, the checks and
  the patch series. Every guest kernel builds netfilter in.
* `images/` builds the `agent-box` and `host` images (Debian 13 from a
  pinned snapshot) as OCI, erofs and ext4 (`ext4.zst`), with a trust check,
  a smoke test, and the cross-rung check (`images/boot/check.sh`,
  `compare.py`). `images/README.md` describes them. Two builds give the
  same bytes, also between CI and another Ubuntu 24.04 host.
* `docs/design.md` holds the design of GitHub #1.
* Workflows: `ci.yml` (the gate, on each push), `kernels.yml`,
  `images.yml` (each also callable), and `release.yml` (everything, the
  cross-rung check, one signed release, the images on
  `ghcr.io/podutils/podos`). The right to dispatch depends on the
  account of the session (`docs/maintenance.md`, "A run of a workflow").
  When the probe fails, a push also starts no run: open a
  `[gh action] requested` issue (as #9) for each run.
* `scripts/verify-release.sh TAG` checks a published release.
* `scripts/test-machine.sh` asks the fleet for a test machine (KVM, a
  container build with network); `docs/maintenance.md` gives the steps.
* Hosted sessions cannot fetch GitHub archive tarballs; the local unkernel
  proof runs with `KW_VK=0 KW_VA=0` (`docs/hosted-sessions.md`). The image
  build needs root; arm64 images build on GitHub's arm64 runner.
* `hypervisors/` builds static QEMU 11.1.3 (with the variants
  `qemu-pcache` and `qemu-pcid`), Cloud Hypervisor 55.0 and Firecracker
  1.18.0 (`hypervisors/README.md`, `hypervisors.yml`). Each build and
  check passed in CI (run 47143203967); no release holds them (T-021 to T-025).
* Pinned `PodUtils/podcrates` release for watchers and `issue-sync.yml`:
  `v0.88.0` (commit `ccfca29070521af2dfc9c9be78b740c8642e022d`).

## Open GitHub issues

| Issue | Subject | Entries |
| --- | --- | --- |
| #2 | COORD-001: kernels and the unkernel bundle for podvm's rungs (to podvm) | T-007, T-008, T-009, T-010, T-011, T-012, T-015, T-016 |
| #3 | COORD-002: the podos images for podinit: agent-box and host, layers and formats (to podinit) | T-005 |
| #5 | COORD-004: every kernel, image and hypervisor of PodUtils is built by podos (to all) | T-021, T-023, T-024 |
| #6 | COORD-005: podos took the test-machine client of COORD-161 (to podcrates) | none |
| #7 | COORD-006: qemu-pcache, qemu-pcid and the kernel of a podvm guest (to podvm) | T-022, T-025 |
| #8 | COORD-007: the podos manifest, the release notes and the hypervisor release (to podcrates) | T-026 |

## Next steps (in this order)

1. T-027 answers `PodUtils/podvm#747` (COORD-300 of podvm): add
   `CONFIG_PCI_HOST_GENERIC=y` to `tcg-loongarch64.config` and
   `# CONFIG_SERIAL_8250_DETECT_IRQ is not set` to `pvm-guest.config`,
   build and boot-check both, then open a COORD issue (to podvm) that
   answers both asks. Map it in `TODO/issues.md` and `TODO/github.txt`.
2. Publish a release (Q2 in `TODO/PROGRESS.md`). Run 47143203967 holds
   every build of T-021 to T-025, but not T-027. Prefer a new full release
   after T-027: dispatch `release.yml`. If its Release step still gets HTTP
   403, dispatch `release.yml` with `from_run` set to that run id.
3. After the release: verify it (`scripts/verify-release.sh TAG`), amend
   #5 (add the tag to the static-pkgs line: static-pkgs T-018 waits for
   it), #7 (podvm: variants, virtiofs, T-027) and #8 (podcrates), then
   close T-021 to T-025 and T-027. T-021 also moves the boot checks to the
   QEMU of podos.
4. Keep a watch on `.work/watch.log` for `COORD-NNN ... (to podos)` and
   `(to all)` issues of every sibling, and answer each ask first.

The local disk of the last session was full (`.work/linux`,
`.work/lkl` and `.work/hypervisors` hold about 40 GB of build trees).
Remove `.work/lkl` and `.work/hypervisors` before a local kernel build.

## Talk with podvm on GitHub #2

* Amend the body of #2: one `state:` line per item. Do not add status
  comments. Start from the live body (`gh api repos/PodUtils/podos/issues/2
  --jq .body`) and keep its `pod-todo:state` block, which `issue-sync`
  writes (#2 has the label `confirmed`).
* Release `podos-20261203-ac8389b` (`release.yml`) holds every kernel
  target with its `artifact.json`, the unkernel bundle, the LKL library and
  both images; `scripts/verify-release.sh`
  passed on it. Dispatch `release.yml` for the next full release; it
  publishes only when every build, check and rung passes. Its Release
  step tries 6 times when GitHub answers HTTP 403 "Resource not accessible
  by integration" (a transient fault, ruling Q1 of 2026-12-03); after 6,
  publish the same artifacts with no new build: dispatch `release.yml`
  with `from_run` set to the id of that run (each of its jobs but publish
  must have passed; the release names that run's commit).
  `kernels-20261202-656c3b3` was the first kernel-only release of #2.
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

* `PodUtils/podcrates` (`v0.88.0`): `pod-todo`, `pod-release` (Sigstore
  `SHA256SUMS.sigstore.json` verification), `pod-lab`.
* `PodUtils/podvm#715`: proposed `--podvm-tier host` and rung benchmarks.
* `PodUtils/podinit#4`, `#5`, `#6`, `#7`: host convergence, tuning formulas,
  `agent-box:debian13`, and `adopt`/`replace` modes.

## Open blockers and questions

Q2 in `TODO/PROGRESS.md` is open: the Release step gets HTTP 403
"Resource not accessible by integration" from `POST .../releases` since
2026-12-03 14:25 UTC. The owner said it is probably transient or a block of
the IP range. At the end of the last session, `runs.py` also got HTTP 403
from `GET .../actions/runs`: check the GitHub access of the session first.
The research limits noted in `#1` (UML seccomp
mode, Linux-on-WASM status, PVM out-of-tree testing) are tracked inside
`T-002` and `T-004`.
