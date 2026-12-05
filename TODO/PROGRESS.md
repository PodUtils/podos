# Progress

`TODO/INDEX.md` holds 37 entries: 7 open, 0 partial, 1 blocked, 29 done.

This page holds the counts, the current state, the work order, and the
questions for the owner. `docs/HANDOFF.md` holds onboarding details. Write
the current state only; git keeps the history.

## State

* `kernels/` builds the kernel targets (unkernel bundle, `pvm-guest`,
  `tcg-*`, `pvm-host`, `native-*`, `uml`, `uml-smp`). `ci.yml` runs the
  gate (`scripts/check.sh`) and the pin check on each push. `images/`
  builds the `agent-box` and `host` images (T-005). `release.yml`
  publishes one release of everything with the cross-rung check (T-006):
  `podos-20261204-30d303b` (the latest: every kernel, both images, the
  hypervisors of T-021 to T-024, r64m and arm64emu-user of T-029 and
  T-030, and a manifest for each hypervisor build of T-028), images on
  `ghcr.io/podutils/podos`.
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
* GitHub #18 (COORD-011 to podvm) answers `PodUtils/podvm#763`: no new
  kwemu patch; `mkfifo` fails on kw9p, and a tmpfs on `/tmp` is the remedy
  of podvm (T-032).
* GitHub #13 (COORD-008 to podvm) answered `PodUtils/podvm#747` (T-027,
  done) and is closed.
* `PodUtils/podcrates` watcher and `issue-sync.yml` pins are at `v0.89.0`.
* GitHub #2 (COORD-001 to podvm, the answer to `PodUtils/podvm#717`) maps
  to T-007 through T-012, T-015 and T-016, all done. GitHub #4 (COORD-003
  to podvm, the answer to `PodUtils/podvm#728`) is closed: T-017 to
  T-019 are done.

## Work order

Finish each entry, close it in place, update this page in the same commit,
then take the next entry. A new podvm ask on GitHub #2 (a kwemu patch, a
target change) comes first.

1. T-033 (P2, M1): `bpf(2)` and cgroup BPF in the TCG and UML guest
   kernels, so that runc and Docker run inside (`PodUtils/podvm#716`).
2. T-037 (P2, M1): The system clock from the RTC in the `tcg-*` guests.
3. T-034 (P2, M1): The BPF JIT, always on, in the host kernels.
4. T-035 (P3, M3): BTF in the host kernels. Blocked on Q3.
5. T-020 (P2, M3): A post-quantum co-signature of the release `SHA256SUMS`.
   It waits for its start condition (a `pod-release` of podcrates that
   verifies it).
6. T-026 (P3, M1): A static LKL runner (GitHub #8). It waits for its start
   condition (a project that asks to use it).
7. T-032 (P3, M1): FIFO and socket nodes on kw9p (GitHub #18). It waits
   for its start condition (podvm names a program that needs them outside
   `/tmp`).
8. T-036 (P3, M3): A second study of ebpfos. It waits for its start
   condition.

T-033, T-037 and T-034 change kernel configs only: build and check them
together, then ask for one release.

New asks of podvm (#2) and podinit (#3) come first.

## Questions for the owner

* Q3 (2026-12-05): May the host kernels (`native-*`, `pvm-host`) carry BTF
  (`CONFIG_DEBUG_INFO_BTF`)? `docs/design.md` says "no debug info". BTF
  lets CO-RE tools, BPF LSM and sched_ext run on a podos host; it needs
  DWARF at build time (not shipped) and a pinned `pahole`, and makes the
  kernel larger. Recommendation: yes for the host kernels only, after
  T-034, if two builds give the same bytes. Guests stay without BTF.
  Entry: T-035.
