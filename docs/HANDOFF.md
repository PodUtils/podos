# Handoff

This page gives a fresh session everything it needs to start work on `podos`
immediately.

## Current state (2026-12-01)

* Repository state: skeleton only (documentation, agent hooks, watchers,
  `issue-sync.yml`, and `TODO/` record). No kernel build pipeline or image
  recipes exist on 2026-12-01 (T-001).
* Pinned `PodUtils/podcrates` release for watchers and `issue-sync.yml`:
  `v0.86.0` (commit `22d1a7557c982b8eb5bef5b8c0e030f5ac54f6ef`).
* Open GitHub issues: 1 (`#1`, transferred from `PodUtils/podcrates#278`).

## Open GitHub issues

| Issue | Subject | Entries |
| --- | --- | --- |
| #1 | Proposal: a PodUtils distribution, own kernel and userland, built once for every podvm rung (new sibling project) | T-002, T-003, T-004, T-005, T-006 |

## First steps for the next session

1. Run `sh scripts/session-start.sh` (or `--no-watchers` plus the two
   `--run-watcher` daemon tasks on Gemini / Antigravity Cloud) and source
   `. ./scripts/cloud-env.sh`.
2. Read `TODO/PROGRESS.md` and start with `T-001` (build scripts, pin checks,
   CI gate) and `T-002` (user-space kernel research and concrete distribution
   design for `#1`).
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
