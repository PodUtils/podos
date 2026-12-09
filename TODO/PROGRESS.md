# Progress

`TODO/INDEX.md` holds 61 entries: 8 open, 3 partial, 0 blocked, 50 done.

This page holds the counts, the current state, the work order, and the
questions for the owner. `docs/HANDOFF.md` holds onboarding details. Write
the current state only; git keeps the history.

## State

* `kernels/` builds the kernel targets (unkernel bundle, `pvm-guest`,
  `tcg-*`, `pvm-host`, `native-*`, `uml`, `uml-smp`). `ci.yml` runs the
  gate (`scripts/check.sh`) and the pin check on each push. `images/`
  builds the `agent-box` and `host` images (T-005). `release.yml`
  publishes one release of everything with the cross-rung check (T-006):
  `podos-20261205-1ba8863` (the latest: every kernel with BPF, the JIT,
  BTF, sched_ext and the BPF LSM of T-033 to T-035, both images, the
  hypervisors with the QEMU patch of T-039, and a manifest for each
  build), images on `ghcr.io/podutils/podos`. `main` holds T-039 and
  part of T-040 after that release.
* GitHub #1 (transferred from `PodUtils/podcrates#278`) is closed: T-002
  through T-006, T-013 and T-014 are done. `docs/design.md` holds the
  design (T-002). GitHub #3
  (COORD-002 to podinit) asks podinit to confirm the image layout (T-005).
* The owner ruled on 2026-12-03 that every kernel, image and hypervisor
  of PodUtils belongs to podos. GitHub #5 (COORD-004 to all) tells the
  siblings. T-022 to T-024 are done: the release holds QEMU, its variants,
  Cloud Hypervisor and Firecracker. The boot checks use that QEMU (T-021).
* GitHub #14 (COORD-009 to podvm) answers `PodUtils/podvm#750` (T-029,
  T-030, done). GitHub #16 (COORD-010 to podcrates) announces the new
  items of `podos-artifact-1` in the hypervisor manifests (T-028, done).
* GitHub #18 (COORD-011 to podvm, closed) answered `PodUtils/podvm#763`: no new
  kwemu patch; `mkfifo` fails on kw9p, and a tmpfs on `/tmp` is the remedy
  of podvm (T-032).
* GitHub #13 (COORD-008 to podvm) answered `PodUtils/podvm#747` (T-027,
  done) and is closed.
* `PodUtils/podcrates` watcher and `issue-sync.yml` pins are at `v0.91.0`.
* GitHub #2 (COORD-001 to podvm, the answer to `PodUtils/podvm#717`) maps
  to T-007 through T-012, T-015 and T-016, all done. GitHub #4 (COORD-003
  to podvm, the answer to `PodUtils/podvm#728`) is closed: T-017 to
  T-019 are done.

## Work order

Finish each entry, close it in place, update this page in the same commit,
then take the next entry. A new podvm ask on GitHub #2 (a kwemu patch, a
target change) comes first. GitHub #25 lists every open issue of podos and
each sibling issue addressed to podos, with its state.

1. T-059 (P1, M1, partial): An SMP UML hangs on SIGTERM (GitHub #37).
    The next release proves it.
2. T-061 (P2, M1): The physical-memory FD in the stub of the untrusted
    `uml` target (ptrace mode).
3. T-058 (P2, M1, partial): The seccomp-mode overhead series of `uml-smp`
    (GitHub #36). The next release proves it.
4. T-055 (P3, M1, partial): UML on a locked-down host (GitHub #34). The
   documentation and patch 0012 (user time) are done; a release proves
   0012, and the numbers of items 7 and 8 need a fleet machine.
5. T-020 (P2, M3): A post-quantum co-signature of the release
    `SHA256SUMS`. It waits for a `pod-release` that verifies it.
6. T-026 (P3, M1): A static LKL runner. It waits for a project that asks
    to use it.
7. T-032 (P3, M1): FIFO and socket nodes on kw9p (GitHub #18). It waits
    for podvm to name a program that needs them outside `/tmp`.
8. T-036 (P3, M3): A second study of ebpfos. It waits for its start
    condition.
9. T-038 (P3, M2): The operator items of the host image layer. It waits
    for podinit to answer question 3 on GitHub #3.
10. T-049 (P3, M1): Zig 0.17.1 in the pinned toolchain of the kernels
    (`PodUtils/static-pkgs#32`, GitHub #28). It waits for the unkernel
    tree to build with zig 0.17.
11. T-060 (P3, M1): The vDSO of the host clock for the `uml` target.

New asks of podvm (#2) and podinit (#3) come first.

## Questions for the owner

None open.
