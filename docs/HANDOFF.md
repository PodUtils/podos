# Handoff

This page gives a fresh session what it needs to start work on `podos` at once. It needs no memory of an
earlier session: all that is left to do is in this repository, its branches `wip/` and its GitHub issues.
Read "What a cloud session can do" in `docs/hosted-sessions.md` when you have no other machine.

## State on 2027-01-01

**The owner stopped the work on 2026-12-26. On 2026-12-31 he allowed one part: what ToolKit uses. That was T-341
(GitHub #84), and it is out. Nothing runs, and no step is half done on `main`.** ToolKit starts its guests with the
kernel, passt and the disk of the VM release. Go on with other work when the owner asks for it.

| Release | Commit | Run that built it, and that published it |
| --- | --- | --- |
| `podos-20261226-54e6f35` (the latest) | `54e6f358` | 51893120512, 51912903649 |
| `vm-20270101-08e22e9` | `08e22e9f` | 53072422458, 53080247385 |

The VM release has the disk of `vm-20261226-54e6f35`, byte for byte (`image_run`, T-101), a new kernel and a new passt.
Its kernel ran for 6.4 hours under load in a guest that ToolKit had made: no wrong page (T-341). The scripts of T-340
did not run for it.

**The podos release `podos-20261226-54e6f35` still has a `uml-inproc-linux` with the fault of GitHub #84.** Take the kernel from
the VM release. `uml-smp` holds private memory another way
(patch `0027`): the example of the issue ran on it for 6.4 hours with no wrong page (T-341). `docs/changes.md` lists what else a consumer of the next podos release sees.

These parts are on `main`, and in no podos release:

| Part | State |
| --- | --- |
| `inproc/0170` (T-341) | in the VM release; two readers, the check `stale5` |
| passt `0017`, `0018` (T-332) | in the VM release; a reader found three small things (T-342) |
| `pvm-74/0054` to `0057` (T-116) | the nested check of `kernels.yml` (run 51898568556) passes with them. No test shows the four faults |

The branch `wip/integrate-20261229` is of 2026-12-29 and holds the work of another session on hostfs, passt, the guard, `uml-smp` and
`pvm-host`. Its runs are red: its patch 0185 does not apply after 0184. Its patches 0170 and 0171 are an earlier repair of GitHub #84:
do not take them. `inproc/0170` replaces them (T-341 says why).

| Part | State |
| --- | --- |
| Kernels | Linux 7.4 for each target and for LKL (T-115). `pvm-host` has `HOLD` (T-116) and is in no release. A reader has read its switcher; `kernels/linux/PVM-SECURITY.md` lists what is left. |
| `uml-inproc` | The kernel of the VM. It goes on when the host refuses threads or processes (T-099), and has a guard against fork bombs and full pipes (T-162, T-177, T-179). |
| `uml-smp`, `uml-smp-bbr3` | One kernel for both modes: the target `uml` is gone (T-160). Devices of the host (T-153, T-155). `uml_threads=` is experimental (T-183). |
| Shares | hostfs writes at once. A write-back was taken out before the release, because an append of both sides could lose bytes (T-230). |
| Network | passt with the patches `0001` to `0018`: what the guest sends after a gap stays (T-330). |
| Hypervisors | QEMU 11.2.0, Cloud Hypervisor 55.0, Firecracker 1.19.0, r64m 0.2.0-beta.2. |
| Browser | the unkernel bundle, `unkernel64.wasm`, the image `web` and three systems (T-105 to T-108). |
| Manifests | `podos-artifact-2`. The released reader of podcrates does not read it (T-157). |

### Branches that hold work

| Branch | What is in it and not in `main` | Next |
| --- | --- | --- |
| `wip/drafts-20261226` | drafts, the answers of the readers, and the load test of a VM; its `drafts/README.md` lists them | T-335, T-336, T-340, T-334, T-222, T-260 |
| `wip/w-inproc-b` | patches `inproc/0155` (a discard gets in behind writes that wait) and `0156` (a program can cut its text) | A reader says: take `0155`, after a look at `blk_mq_map_swqueue()` for a queue with no discards. `0156` must look after the new mapping is in place, and at the mappings beside it (T-223, T-127). |
| `wip/w-lkl-b` | UML is linked with the pinned lld | No boot check has run (T-104). |
| `wip/w-web` | the browser systems: `linux/0018` to `0020`, the feature layers | T-185, T-186, T-134. Marked WIP. |
| `wip/uml-gpu` | a target of 2026-12-23 that `hostdev=` of `uml-smp` has replaced | Nothing. The owner can delete it. |

The branches `bunix-*` belong to another project of the owner: leave them. Delete no `packages-*` release that
`main` or a tag names, and no `vm-*` release that has an image (`docs/maintenance.md`).

### What comes next

The work order is in `TODO/PROGRESS.md`, and only there. When the owner says "go on":

1. Read #25 (the list of all), then #2, `PodUtils/podvm#717`, #3 and #44 for new asks. "Work order" says which of
   them come first.
2. Take the entries from the top. T-336 is the first: each of its lines names a place in the code.
3. Before the next podos release, settle T-339 (call C10 in `docs/decisions.md`): find the cause of the lost connection,
   or take the change out that brought it.

## How to work here

* The rulings and calls: `docs/decisions.md`. The rules: `AGENTS.md`.
* The PC of the owner is a thin client. Build and test on GitHub runners, on the test
  machines of the fleet (`scripts/test-machine.sh`) or on machines that the owner lends. A cloud
  session has none of these machines at its start. The runners of GitHub build and check a candidate;
  only the load test of the VM (T-340) needs another machine.
* A worker proves a change on the targets that it builds. A fault shows red without the
  repair and green with it: run the new test on the old kernel too. A second reader looks at each
  kernel patch: the readers of 2026-12-25 and 2026-12-26 found a fault in nearly each set.
* `kernels/linux/patch-tree.py` makes a git repository from the patches of a target, and a patch from a change.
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
2. Do "What comes next" above, when the owner has asked for it.
3. Runs 50027298477, 50068165703, 50099167645 and 50160031051 of `vm.yml` are withdrawn:
   do not publish them.

## Open questions

The questions for the owner are in `TODO/PROGRESS.md`.
