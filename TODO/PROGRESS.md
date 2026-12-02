# Progress

`TODO/INDEX.md` holds 11 entries: 7 open, 4 partial, 0 blocked, 0 done.

This page holds the counts, the current state, the work order, and the
questions for the owner. `docs/HANDOFF.md` holds onboarding details. Write
the current state only; git keeps the history.

## State

* Skeleton initialized on 2026-12-01. No kernel build scripts, image recipes,
  or releases exist on 2026-12-01 (T-001).
* GitHub #1 (transferred from `PodUtils/podcrates#278`) is mapped to T-002
  through T-006.
* `PodUtils/podcrates` watcher and `issue-sync.yml` pins are at `v0.86.0`.
* GitHub #2 (COORD-001 to podvm, the answer to `PodUtils/podvm#717`) maps
  to T-007 through T-010. `kernels/` holds the build scripts, the pins, the
  fragments and the patch series; `.github/workflows/kernels.yml` builds
  and publishes them.

## Work order

Finish each entry, close it in place, update this page in the same commit,
then take the next entry. The podvm asks (GitHub #2) come first, in the
order of `PodUtils/podvm#717`.

1. T-007 (P1, M1, partial): The unkernel bundle built by podos with the
   podvm patch series (GitHub #2).
2. T-008 (P1, M1, partial): The pvm-guest kernel target (GitHub #2).
3. T-009 (P1, M1, partial): TCG guest kernels for five architectures
   (GitHub #2).
4. T-010 (P1, M1, partial): The pvm-host kernel package with the security
   notes (GitHub #2).
5. T-011 (P2, M1): The patched mkfs.erofs of unkernel crashes now and then
   (GitHub #2).
6. T-001 (P1, M0): Bootstrap repository build scripts, CI gate, pin
   verification, and `ghcr.io` release scaffold.
7. T-002 (P1, M0): Research user-space kernel rungs and fix the distribution
   design (GitHub #1).
8. T-003 (P1, M1): Native `x86_64` and `arm64` KVM kernel targets with
   built-in tuning defaults (GitHub #1).
9. T-004 (P2, M1): PVM host/guest and User-Mode Linux (`ARCH=um`) targets
   (GitHub #1).
10. T-005 (P1, M2): Shared-layer trusted host and untrusted `agent-box`
   userland in OCI, erofs, and ext4 formats (GitHub #1).
11. T-006 (P1, M3): Multi-arch tagged release on `ghcr.io`, `SHA256SUMS`,
   Sigstore attestations, and cross-rung boot proof (GitHub #1).

## Questions for the owner

None is open.
