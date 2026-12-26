# Handoff

This page gives a fresh session what it needs to start work on `podos` at once.

## State on 2026-12-26

The newest releases are `podos-20261226-54e6f35` (run 51893120512, published by 51912903649) and `vm-20261226-54e6f35` (run
51893123737, published by 51902464523). Their pages list what a consumer must change. All that `main` had on
that day is in them, but `pvm-host`, which has `HOLD` (T-116). `docs/changes.md` has what came after them.

| Part | State |
| --- | --- |
| Kernels | Linux 7.4 for each target and for LKL (T-115). |
| `uml-inproc` | 7.4. It goes on when the host refuses threads or processes (T-099), and has a guard against fork bombs and full pipes (T-162, T-177, T-179). |
| `uml-smp`, `uml-smp-bbr3` | 7.4, one kernel for both modes: the target `uml` is gone (T-160). Devices of the host (T-153, T-155). `uml_threads=` is experimental (T-183). |
| Shares | hostfs writes at once. A write-back was taken out before the release, because an append of both sides lost bytes (T-230). |
| Network | passt with the patches `0001` to `0018`: what the guest sends after a gap stays (T-330). |
| Hypervisors | QEMU 11.2.0, Cloud Hypervisor 55.0, Firecracker 1.19.0, r64m 0.2.0-beta.2. |
| Browser | the unkernel bundle, `unkernel64.wasm`, the image `web` and three systems (T-105 to T-108). |
| Manifests | `podos-artifact-2`. The released reader of podcrates does not read it (T-157). |

### Branches that hold work

| Branch | State | Next |
| --- | --- | --- |
| `wip/w-inproc-b` | patches `inproc/0155` and `0156` | a reader says: take `0155`; `0156` needs the check after the new mapping is in place (T-221, T-222) |
| `wip/w-lkl-b` | threads of LKL (T-104) | not ready; the commit `c76183b3` with text only can be taken |
| `wip/w-web` | the browser systems (T-185, T-134) | go on with it |

Delete no `packages-*` release that `main` or a tag names, and no `vm-*` release that has an image
(`docs/maintenance.md`).

### What comes next

1. The answers of siblings to the new releases: #2 (podvm), #3 (podinit), #44 (podcrates,
   T-157).
2. `TODO/PROGRESS.md`, "Work order".
3. T-116: a person reads the switcher of `pvm-host`; the patches `0054` to `0057` close what two readers found.
4. T-230: a write-back as a word of a share, for one that only the guest writes.
5. T-334 to T-338: what the readers and the consumers found on 2026-12-26.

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
