# Progress

`TODO/INDEX.md` holds 31 entries: 3 open, 3 partial, 0 blocked, 25 done.

This page holds the counts, the current state, the work order, and the
questions for the owner. `docs/HANDOFF.md` holds onboarding details. Write
the current state only; git keeps the history.

## State

* `kernels/` builds the kernel targets (unkernel bundle, `pvm-guest`,
  `tcg-*`, `pvm-host`, `native-*`, `uml`, `uml-smp`). `ci.yml` runs the
  gate (`scripts/check.sh`) and the pin check on each push. `images/`
  builds the `agent-box` and `host` images (T-005). `release.yml`
  publishes one release of everything with the cross-rung check (T-006):
  `podos-20261204-36fdae2` (the latest: every kernel, both images, and
  the hypervisors of T-021 to T-024), images on `ghcr.io/podutils/podos`.
* GitHub #1 (transferred from `PodUtils/podcrates#278`) is closed: T-002
  through T-006, T-013 and T-014 are done. `docs/design.md` holds the
  design (T-002). GitHub #3
  (COORD-002 to podinit) asks podinit to confirm the image layout (T-005).
* The owner ruled on 2026-12-03 that every kernel, image and hypervisor
  of PodUtils belongs to podos. GitHub #5 (COORD-004 to all) tells the
  siblings. T-022 to T-024 are done: the release holds QEMU, its variants,
  Cloud Hypervisor and Firecracker. The boot checks use that QEMU (T-021).
* GitHub #13 (COORD-008 to podvm) answers `PodUtils/podvm#747` (T-027,
  done).
* `PodUtils/podcrates` watcher and `issue-sync.yml` pins are at `v0.88.0`.
* GitHub #2 (COORD-001 to podvm, the answer to `PodUtils/podvm#717`) maps
  to T-007 through T-012, T-015 and T-016, all done. GitHub #4 (COORD-003
  to podvm, the answer to `PodUtils/podvm#728`) is closed: T-017 to
  T-019 are done.

## Work order

Finish each entry, close it in place, update this page in the same commit,
then take the next entry. A new podvm ask on GitHub #2 (a kwemu patch, a
target change) comes first.

1. T-029 (P1, M1) and T-030 (P2, M1): static r64m and arm64emu-user
   (PodUtils/podvm#750, GitHub #14). Built and checked on the session
   host; left: a release that holds them, then amend GitHub #14.
2. T-028 (P2, M3): A manifest for each hypervisor asset. Written by
   `hypervisors/artifact.py`; left: the same release.
3. T-031 (P3, M1): The pinned LLVM cannot link a static aarch64 musl C
   program (arm64emu-user arm64 uses zig cc).
4. T-020 (P2, M3): A post-quantum co-signature of the release `SHA256SUMS`.
   It waits for its start condition (a `pod-release` of podcrates that
   verifies it).
5. T-026 (P3, M1): A static LKL runner (GitHub #8). It waits for its start
   condition (a project that asks to use it).

New asks of podvm (#2) and podinit (#3) come first.

## Questions for the owner

None open.
