# Handoff

This page gives a fresh session everything it needs to start work on `podos`
immediately.

## Current state (2026-12-02)

* `kernels/` builds the kernel targets for podvm (GitHub #2, COORD-001,
  the answer to `PodUtils/podvm#717`): the unkernel bundle, `pvm-guest`,
  five `tcg-*` guests and the `pvm-host` package. `kernels/README.md`
  describes the targets, the checks and the patch series.
* `.github/workflows/kernels.yml` builds every target on GitHub-hosted
  runners and, with input `release`, publishes one release with
  `SHA256SUMS` and build provenance. Dispatch works from a session
  (`gh api -X POST .../actions/workflows/kernels.yml/dispatches`).
* Hosted sessions cannot fetch GitHub archive tarballs; the local unkernel
  proof runs with `KW_VK=0 KW_VA=0` (`docs/hosted-sessions.md`).
* Pinned `PodUtils/podcrates` release for watchers and `issue-sync.yml`:
  `v0.86.0` (commit `22d1a7557c982b8eb5bef5b8c0e030f5ac54f6ef`).
* Open GitHub issues: `#1` (proposal) and `#2` (COORD-001 to podvm).

## Open GitHub issues

| Issue | Subject | Entries |
| --- | --- | --- |
| #1 | Proposal: a PodUtils distribution, own kernel and userland, built once for every podvm rung (new sibling project) | T-002, T-003, T-004, T-005, T-006 |
| #2 | COORD-001: kernels and the unkernel bundle for podvm's rungs (to podvm) | T-007, T-008, T-009, T-010, T-011 |

## Talk with podvm on GitHub #2

* Amend the body of #2: one `state:` line per item. Do not add status
  comments. Start from the live body (`gh api repos/PodUtils/podos/issues/2
  --jq .body`) and keep its `pod-todo:state` block, which `issue-sync`
  writes (#2 has the label `confirmed`).
* Release `kernels-20261202-656c3b3` holds every target of #2. Dispatch
  `kernels.yml` with `release=true` for the next release; it publishes only
  when every build, check and the smoke test pass.
* podvm sends each kwemu (JIT) patch through `PodUtils/podvm#717` or a
  COORD issue of podvm. Add it to `kernels/unkernel/patches/unkernel/`
  with the next number and a row in `kernels/unkernel/patches/README.md`,
  then run `kernels/unkernel/build.sh all` (it runs the smoke test).

## First steps for the next session

1. Run `sh scripts/session-start.sh` (or `--no-watchers` plus the two
   `--run-watcher` daemon tasks on Gemini / Antigravity Cloud) and source
   `. ./scripts/cloud-env.sh`.
2. Read `TODO/PROGRESS.md` and continue the `partial` entries first
   (T-007 to T-010, GitHub #2), then T-011, then `T-001` and `T-002`.
3. Coordinate with `PodUtils/podvm` (for `--podvm-tier host`, KVM, and UML
   contracts in `PodUtils/podvm#715`) and `PodUtils/podinit` (for `adopt`,
   `replace`, and `agent-box` layer split in `PodUtils/podinit#6` and `#7`)
   using `COORD-NNN: subject (to OTHER)` issues in `PodUtils/podos`.

## Relevant upstream crates and sibling references

* `PodUtils/podcrates` (`v0.86.0`): `pod-todo`, `pod-release` (Sigstore
  `SHA256SUMS.sigstore.json` verification), `pod-lab`.
* `PodUtils/podvm#715`: proposed `--podvm-tier host` and rung benchmarks.
* `PodUtils/podinit#4`, `#5`, `#6`, `#7`: host convergence, tuning formulas,
  `agent-box:debian13`, and `adopt`/`replace` modes.

## Open blockers and questions

No owner questions are open. The research limits noted in `#1` (UML seccomp
mode, Linux-on-WASM status, PVM out-of-tree testing) are tracked inside
`T-002` and `T-004`.
