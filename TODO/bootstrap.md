Bootstrap, CI gates, and initial distribution research for `podos`.

# T-001: Bootstrap repository build scripts, CI gate, pin verification, and ghcr.io release scaffold

**Source:** skeleton bootstrap (owner rulings 2026-11-05 to 2026-12-01)
**Category:** chore
**Milestone:** M0
**Priority:** P1
**Effort:** M
**Status:** open

## Problem

`PodUtils/podos` holds only the skeleton documentation, agent hooks, and work
record. Before kernel and userland recipes land, the repository needs its CI
gate, commit-message attribution check, file-size check (500-line cap),
SHA-256 pin verifier for upstream kernel/tool inputs, static-binary checker
for any helper tools, and a release workflow scaffold targeting GitHub
Releases and `ghcr.io/podutils/podos`.

## Premise

Read `AGENTS.md`, `docs/decisions.md`, and `PodUtils/podos#1` on 2026-12-01.
No build scripts or CI gate workflows exist on 2026-12-01.

## Approach

Add a CI gate workflow running commit-message checks, 500-line file-size
checks, shellcheck on POSIX scripts, pin digest verification, and `pod-todo`
record validation on each push to `main`. Pin every GitHub Action by full
commit SHA and give every job an explicit `timeout-minutes`. Include a dry-run
release scaffold that checks `SHA256SUMS` and Sigstore bundle generation with
`pod-release`.

## Prove

```sh
sh .githooks/commit-msg --self-test
pod-todo check
```

# T-002: Research user-space kernel rungs and fix the distribution design (GitHub #1)

**Source:** GitHub #1
**Category:** research
**Milestone:** M0
**Priority:** P1
**Effort:** M
**Status:** open

## Problem

GitHub #1 proposes one PodUtils distribution (one kernel tree and one
userland, built once for every `PodUtils/podvm` rung), and explicitly lists
unresearched limits: UML seccomp mode, Linux ported to WebAssembly, x86
emulation in browsers (v86, CheerpX/WebVM, container2wasm), unikernels in
browsers, and the current build/boot status of out-of-tree PVM
(`virt-pvm/linux` `pvm-612` and `cocoonstack/pvm`). The repository needs a
grounded design document before building kernel configs and image pipelines.

## Premise

Read GitHub #1 on 2026-12-01. Nothing was measured on a host or compiled.

## Approach

Research the current state of UML seccomp mode, Linux-on-WASM, browser x86
emulation, and `virt-pvm/linux` `pvm-612` using pkgforge services first.
Document concrete kernel config fragments, shared base layers, trust-boundary
rules separating the trusted host image from `agent-box`, artifact format
mappings (OCI, erofs, ext4), and whether a WebAssembly target is viable or
deferred. Coordinate interface expectations with `PodUtils/podvm` and
`PodUtils/podinit` via COORD issues.

## Prove

```sh
pod-todo check
test -s docs/design.md
```
