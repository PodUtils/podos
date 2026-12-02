Bootstrap, CI gates, and initial distribution research for `podos`.

# T-001: Bootstrap repository build scripts, CI gate, pin verification, and ghcr.io release scaffold

**Source:** skeleton bootstrap (owner rulings 2026-11-05 to 2026-12-01)
**Category:** chore
**Milestone:** M0
**Priority:** P1
**Effort:** M
**Status:** done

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
cargo todo check
sh scripts/check.sh all
sh scripts/check-pins.sh
```

## Done

2026-12-02, commit `976d27c`. `.github/workflows/ci.yml` runs on each push:
job `gate` runs `scripts/check.sh all` with the pushed range (the 500-line
cap of source files, shellcheck at warning level on each shell script,
each `uses:` pinned by a full commit SHA, each kernel pin with a SHA-256
or a 40-digit commit, `.githooks/commit-msg --self-test` and `--range`,
and `cargo todo check` through `crates/podos-todo`, which is pod-todo of
podcrates `v0.86.0`); job `pins` runs `scripts/check-pins.sh` (each pinned
URL answers 200, each pinned commit is fetched by its object). CI run
46888697659 passed both jobs. The four Prove commands pass on the session
host; planted faults (a short SHA-256, an action pinned by a tag) fail
`check.sh pins` and `check.sh actions`. `scripts/check-static.sh` checks
for `PT_INTERP` and `DT_NEEDED`, and the boot check of each kernel target
runs it on its `/init`; podos ships no other helper binary yet. The
release scaffold is `.github/workflows/kernels.yml`: `SHA256SUMS`, its
keyless cosign signature `SHA256SUMS.sigstore.json` (checked, and refused
on a changed copy) and build provenance on a GitHub release. The push to
`ghcr.io/podutils/podos` belongs to T-006.


# T-002: Research user-space kernel rungs and fix the distribution design (GitHub #1)

**Source:** GitHub #1
**Category:** research
**Milestone:** M0
**Priority:** P1
**Effort:** M
**Status:** done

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
cargo todo check
test -s docs/design.md
```

## Done

2026-12-02. `docs/design.md` fixes the design: the artifacts of each rung
of podvm, the kernel trees (kernel.org 7.3.y, `kholia/linux` `pvm-730`,
`pithings/unkernel`), the config rules (fragments checked against
`.config`, no modules in guests, built-in tuning, mitigations), the two UML
profiles (seccomp SMP for trusted images, ptrace single-CPU for untrusted
ones), the WebAssembly verdict (unkernel is a target; v86, CheerpX, the
NOMMU ports, container2wasm and the unikernels are not), the four userland
layers, the trust line between `agent-box` and `host`, and the three
formats from one root tar. The measured inputs are in GitHub #1, GitHub #2
and `PodUtils/podvm#716`. The interface with podvm is GitHub #2; the
interface with podinit is asked in GitHub #3 (COORD-002). `cargo todo
check` agrees, and `docs/design.md` is not empty.
