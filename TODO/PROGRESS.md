# Progress

`TODO/INDEX.md` holds 26 entries: 2 open, 5 partial, 0 blocked, 19 done.

This page holds the counts, the current state, the work order, and the
questions for the owner. `docs/HANDOFF.md` holds onboarding details. Write
the current state only; git keeps the history.

## State

* `kernels/` builds the kernel targets (unkernel bundle, `pvm-guest`,
  `tcg-*`, `pvm-host`, `native-*`, `uml`, `uml-smp`). `ci.yml` runs the
  gate (`scripts/check.sh`) and the pin check on each push. `images/`
  builds the `agent-box` and `host` images (T-005). `release.yml`
  publishes one release of everything with the cross-rung check (T-006):
  `podos-20261203-ac8389b` (the latest), images on `ghcr.io/podutils/podos`.
* GitHub #1 (transferred from `PodUtils/podcrates#278`) is closed: T-002
  through T-006, T-013 and T-014 are done. `docs/design.md` holds the
  design (T-002). GitHub #3
  (COORD-002 to podinit) asks podinit to confirm the image layout (T-005).
* The owner ruled on 2026-12-03 that every kernel, image and hypervisor
  of PodUtils belongs to podos. GitHub #5 (COORD-004 to all) tells the
  siblings; T-021 to T-023 take over QEMU and Cloud Hypervisor.
* `PodUtils/podcrates` watcher and `issue-sync.yml` pins are at `v0.88.0`.
* GitHub #2 (COORD-001 to podvm, the answer to `PodUtils/podvm#717`) maps
  to T-007 through T-012, T-015 and T-016, all done. GitHub #4 (COORD-003
  to podvm, the answer to `PodUtils/podvm#728`) is closed: T-017 to
  T-019 are done.

## Work order

Finish each entry, close it in place, update this page in the same commit,
then take the next entry. A new podvm ask on GitHub #2 (a kwemu patch, a
target change) comes first.

1. T-021 (P1, M1): Static QEMU built by podos (GitHub #5).
2. T-023 (P1, M1): Cloud Hypervisor built from source by podos (GitHub #5).
3. T-022 (P1, M1): The QEMU variants `qemu-pcache` and `qemu-pcid` (GitHub #7).
4. T-025 (P1, M1): virtiofs in every guest kernel target (GitHub #7).
5. T-024 (P2, M1): Firecracker built from source by podos (GitHub #5).
6. T-020 (P2, M3): A post-quantum co-signature of the release `SHA256SUMS`.
   It waits for its start condition (a `pod-release` of podcrates that
   verifies it).
7. T-026 (P3, M1): A static LKL runner (GitHub #8). It waits for its start
   condition (a project that asks to use it).

New asks of podvm (#2) and podinit (#3) come first.

## Questions for the owner

* Q1 (2026-12-03): the Release step of `release.yml` got HTTP 403
  "Resource not accessible by integration" on `POST /repos/PodUtils/podos/releases`
  in runs 47017884468 and 47126470772 (each also on a re-run), and
  succeeded in runs 46996226963 and 47028425485. The same account
  dispatched each run, the job has `contents: write`, and the repository
  has no ruleset. Is an organization or repository setting (Actions
  workflow permissions, release or tag rules) blocking release creation
  by `GITHUB_TOKEN` at times? Recommendation: let `GITHUB_TOKEN` of
  `release.yml` create releases. Until then podos dispatches a new run
  when the step fails; the build artifacts of a failed run stay valid for
  checks.
