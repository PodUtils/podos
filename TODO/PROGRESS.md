# Progress

`TODO/INDEX.md` holds 27 entries: 2 open, 6 partial, 0 blocked, 19 done.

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

1. T-027 (P1, M1): PCI on tcg-loongarch64 and no 8250 IRQ probe in
   pvm-guest (`PodUtils/podvm#747`). Built and boot-checked; next a
   release that holds it, then a COORD issue (to podvm).
2. T-021 (P1, M1): Static QEMU built by podos (GitHub #5).
3. T-023 (P1, M1): Cloud Hypervisor built from source by podos (GitHub #5).
4. T-022 (P1, M1): The QEMU variants `qemu-pcache` and `qemu-pcid` (GitHub #7).
5. T-025 (P1, M1): virtiofs in every guest kernel target (GitHub #7).
6. T-024 (P2, M1): Firecracker built from source by podos (GitHub #5).
7. T-020 (P2, M3): A post-quantum co-signature of the release `SHA256SUMS`.
   It waits for its start condition (a `pod-release` of podcrates that
   verifies it).
8. T-026 (P3, M1): A static LKL runner (GitHub #8). It waits for its start
   condition (a project that asks to use it).

New asks of podvm (#2) and podinit (#3) come first.

## Questions for the owner

* Q2 (2026-12-03): `POST /repos/PodUtils/podos/releases` of the Release
  step answers HTTP 403 "Resource not accessible by integration" since
  2026-12-03 14:25 UTC, on every try: release runs 47126470772 and
  47143203967, the publish runs 47161065443, 47206093717 and 47250922902
  (2026-12-04, 6 tries to about 03:00 UTC). It is not transient. The
  repository has no ruleset. In the same job the attestation (scope
  `attestations`) and the cosign signature (`id-token`) pass; no other
  step uses `contents: write`. The last tag that GitHub took
  (`podos-20261203-ac8389b`) also followed changes of workflow files, so
  such a change alone is not the cause. Is a setting of the organization
  or the repository (Actions workflow permissions, an enterprise policy,
  immutable releases) refusing `contents: write` of `GITHUB_TOKEN`?
  Recommendation: let `release.yml` write contents. A test that
  separates the two causes: create the tag `podos-YYYYMMDD-SHORT` of the
  run by hand before its Release step (the session's tool refused this);
  if the 403 stays, the block covers releases, not only tags. The
  artifacts of runs 47143203967 and 47254201053 (T-027) need no new
  build: dispatch `release.yml` with `from_run`.
