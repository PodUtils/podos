# Progress

`TODO/INDEX.md` holds 6 entries: 6 open, 0 partial, 0 blocked, 0 done.

This page holds the counts, the current state, the work order, and the
questions for the owner. `docs/HANDOFF.md` holds onboarding details. Write
the current state only; git keeps the history.

## State

* Skeleton initialized on 2026-12-01. No kernel build scripts, image recipes,
  or releases exist on 2026-12-01 (T-001).
* GitHub #1 (transferred from `PodUtils/podcrates#278`) is mapped to T-002
  through T-006.
* `PodUtils/podcrates` watcher and `issue-sync.yml` pins are at `v0.86.0`.

## Work order

Finish each entry, close it in place, update this page in the same commit,
then take the next entry.

1. T-001 (P1, M0): Bootstrap repository build scripts, CI gate, pin
   verification, and `ghcr.io` release scaffold.
2. T-002 (P1, M0): Research user-space kernel rungs and fix the distribution
   design (GitHub #1).
3. T-003 (P1, M1): Native `x86_64` and `arm64` KVM kernel targets with
   built-in tuning defaults (GitHub #1).
4. T-004 (P2, M1): PVM host/guest and User-Mode Linux (`ARCH=um`) targets
   (GitHub #1).
5. T-005 (P1, M2): Shared-layer trusted host and untrusted `agent-box`
   userland in OCI, erofs, and ext4 formats (GitHub #1).
6. T-006 (P1, M3): Multi-arch tagged release on `ghcr.io`, `SHA256SUMS`,
   Sigstore attestations, and cross-rung boot proof (GitHub #1).

## Questions for the owner

None is open.
