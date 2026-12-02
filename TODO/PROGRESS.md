# Progress

`TODO/INDEX.md` holds 15 entries: 2 open, 0 partial, 0 blocked, 13 done.

This page holds the counts, the current state, the work order, and the
questions for the owner. `docs/HANDOFF.md` holds onboarding details. Write
the current state only; git keeps the history.

## State

* `kernels/` builds the kernel targets (unkernel bundle, `pvm-guest`,
  `tcg-*`, `pvm-host`, `native-*`, `uml`, `uml-smp`). `ci.yml` runs the
  gate (`scripts/check.sh`) and the pin check on each push. `images/`
  builds the `agent-box` and `host` images (T-005). `release.yml`
  publishes one release of everything with the cross-rung check (T-006):
  `podos-20261202-3faa81e`, images on `ghcr.io/podutils/podos`.
* GitHub #1 (transferred from `PodUtils/podcrates#278`) is mapped to T-002
  through T-006. `docs/design.md` holds the design (T-002). GitHub #3
  (COORD-002 to podinit) asks podinit to confirm the image layout (T-005).
* `PodUtils/podcrates` watcher and `issue-sync.yml` pins are at `v0.86.0`.
* GitHub #2 (COORD-001 to podvm, the answer to `PodUtils/podvm#717`) maps
  to T-007 through T-012, all done. Release `kernels-20261202-656c3b3`
  holds the unkernel bundle and the seven Linux targets.
  `.github/workflows/kernels.yml` builds and publishes them.

## Work order

Finish each entry, close it in place, update this page in the same commit,
then take the next entry. A new podvm ask on GitHub #2 (a kwemu patch, a
target change) comes first.

1. T-015 (P2, M1): `unkernel.wasm` differs between two builds of the same
   inputs (GitHub #2).
2. T-014 (P3, M1): The clang UML binary differs between CI and the session
   host (GitHub #1).

## Questions for the owner

None is open.
