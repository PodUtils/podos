# Handoff

This page gives a fresh session what it needs to start work on `podos` at once.

## State on 2026-12-25

The newest releases are `podos-20261225-013ed82` (run 51774233266, published by 51791634528) and `vm-20261225-dac5838` (run
51771060567, published by 51788691025). `docs/changes.md` lists what a consumer must change with them. All that
`main` had on that day is in them, but `pvm-host`, which has `HOLD` (T-116).

| Part | State |
| --- | --- |
| Kernels | Linux 7.4 for each target. LKL stays on 6.18 (T-115). |
| `uml-inproc` | 7.4, with no stand-still of a guest CPU on the disk of the host (T-207), a watcher (T-208) and the new memory guard (T-162, T-163). |
| `uml`, `uml-smp`, `uml-smp-bbr3` | 7.4, also on gVisor (T-152, T-198), with devices of the host (T-153), `sync` that waits for its own data (T-202). `uml_threads=` is experimental (T-183). |
| Hypervisors | QEMU 11.2.0, Cloud Hypervisor 55.0, Firecracker 1.19.0, r64m 0.2.0-beta.2. |
| Browser | the unkernel bundle, `unkernel64.wasm`, the image `web` and three systems (T-105 to T-108). |
| Manifests | `podos-artifact-2`. The released reader of podcrates does not read it (T-157). |

### Branches that hold work

| Branch | State | Next |
| --- | --- | --- |
| `wip/sources` | second sources for each download, a store of copies in `packages-*` prereleases (T-093) | apply the lists of the two Ubuntu sets, merge `main`, the gate, one CI run for each changed build |
| `wip/stubs` | `uml-smp` in place of `uml`: one kernel for both modes (T-160) | measure ptrace mode again on the present tree |
| `wip/net` | the network of a UML guest connects again by itself (0127, T-233), no panic when it stalls (0128, T-234) | a CI run for all four UML kernels, then merge: for the next release |
| `wip/net-2` | the loss of packets of TCP through passt (T-235), a peer that never reads (T-237) | measure with a remote server and an MTU of 65520 |
| `wip/hz`, patch 0124 | the network driver sends a batch at a stopped queue (T-197) | see T-235: it can replace this patch |

All other `wip/*` branches are merged. Delete no `packages-*` release that `main` or a
tag names, and no `vm-*` release that has an image (`docs/maintenance.md`).

### What comes next

1. A release with `wip/net` and `wip/sources`: the pages of the present releases tell people
   to use `vec=0` until then.
2. The answers of siblings to the new releases: #2 (podvm), #3 (podinit), #44 (podcrates,
   T-157).
3. `TODO/PROGRESS.md`, "Work order". The partial entries of `uml-inproc` (T-095, T-120,
   T-122, T-167, T-207 to T-209) close after some days of use by the consumers.
4. T-221 to T-223 and T-230: small writes of `uml-inproc` are slower than before T-207.
5. T-179: a fork bomb leaves a short host dry for up to 14 s.
6. T-116: the review items of `pvm-host`, then its `HOLD` goes.
7. T-232: `agent-box` with a browser and with Docker (PodUtils/podinit#6).

## How to work here

* The rulings and calls: `docs/decisions.md`. The rules: `AGENTS.md`.
* The PC of the owner is a thin client. Build and test on GitHub runners, on the test
  machines of the fleet (`scripts/test-machine.sh`) or on machines that the owner lends.
* A worker proves a change on the targets that it builds. A fault shows red without the
  repair and green with it. A second reader looks at each kernel patch: on 2026-12-25 the
  readers found a fault in nearly each of them.
* Run the gate (`scripts/check.sh all`) before each push. The index of `TODO/` has one
  writer.
* About 20 runners serve all workflows. A full `kernels.yml` takes an hour, a full
  `release.yml` some hours.
* A rehearsal of `release.yml` on `main` (`publish=false`) can be published with no second
  build: `from_run=RUN`. A candidate of `vm.yml` the same: `publish_run=RUN`
  (`docs/maintenance.md`).
* Push no change of `.github/workflows` between a run and its release: GitHub refuses the
  tag.
* The boot checks use the static QEMU of a podos release (`kernels/linux/boot/qemu.env`).
* `kernels/linux/boot/check.sh` serves each target: after a change of it, run one target
  that is not UML too.
* On a fleet container, mmdebstrap needs `PODOS_MMDEBSTRAP_MODE=unshare`.
* Hosted sessions cannot fetch archives of GitHub (`docs/hosted-sessions.md`).

## Where things are

| What | Where |
| --- | --- |
| the kernel targets, their checks, each patch | `kernels/README.md`, `kernels/linux/patches/` |
| what the hosts refuse, the exit codes | `kernels/HOSTS.md` |
| the VM: disk, network, seed, state | `vm/README.md`, `vm/SEED.md`, `vm/STATE.md` |
| the images | `images/README.md`, `images/web/README.md`, `images/systems/README.md` |
| the hypervisors | `hypervisors/README.md` |
| the design | `docs/design.md` |
| releases, pins, test machines | `docs/maintenance.md` |

## Open GitHub issues

GitHub #25 lists each open issue of podos and each sibling issue addressed to podos.
Amend the body of a COORD issue, and add no status comments. Keep its `pod-todo:state`
block, which `issue-sync` writes. podvm sends each kwemu patch through `PodUtils/podvm#717`
or a COORD issue: add it to `kernels/unkernel/patches/unkernel/` with the next number and a
row in the README there, then run `kernels/unkernel/build.sh all`.

## First steps of the next session

1. Run `sh scripts/session-start.sh` (or `--no-watchers` and the two `--run-watcher`
   tasks on Gemini / Antigravity Cloud) and source `. ./scripts/cloud-env.sh`.
2. Read `TODO/PROGRESS.md` and follow its work order. Read #2, #3 and podvm#717 for new
   asks first.
3. Runs 50027298477, 50068165703, 50099167645 and 50160031051 of `vm.yml` are withdrawn:
   do not publish them.

## Open questions

The questions for the owner are in `TODO/PROGRESS.md`.
