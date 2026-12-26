# Drafts of 2026-12-26

This branch (`wip/drafts-20261226`) keeps what was not ready for `main` when the work stopped. Nothing here
is built or released. Take a part to `main` when its entry in `TODO/` is worked on, then delete it here.

| Path | What it is | Entry |
| --- | --- | --- |
| `T-334/` | The first patch of the watcher, its boot check and a small `/init`. It gives the line in each boot, but a reader stopped it: T-334 says for what. Do not merge it as it is | T-334 |
| `T-335-passt.diff`, `T-335-passt.md` | A repair of passt for the points that are left: the edge of the window, a FIN behind a gap, the memory of a slot. Written by a model against passt with the patches `0001` to `0015`. It was read, but not built. It is large: take one point at a time. | T-335 |
| `T-222-hostjob-test.diff` | A change of the test `hostjob` that was not finished | T-222 |
| `T-260-0144.patch` | Huge pages that are mostly unused are split when a cgroup needs memory. A program under a small limit was ended in 3 of 3 runs without it and in 0 of 3 with it. Not measured: what a split costs | T-260 |
| `readers/` | The full answers of the readers before the release. Each "blocker" in them was checked in the code: the patches `0176` to `0188`, `inproc/0157`, `0158`, `0167` and passt `0016` close those that were true. T-336 has the rest. `rev-c.md` is the second round, on the repairs. `pvm-*.md`: `pvm-host`. | T-336, T-116 |
| `soak/` | The load test of a VM with one command: containers, transfers with SHA-256, and troubles (the disk held, a process or passt stopped). `soak/README.md` says how. It ran for each release of December 2026. It needs Linux with Docker, 5 CPUs, 32 GB of memory and 40 GB of disk. | T-340 |
| `tools/quick.sh` | Single boot checks of a UML kernel side by side: `hostwrite`, `moveback`, rows of `hostrows`, tests of the guard | |
| `tools/hob.c`, `tools/smcost.c` | Small `/init` programs: the cost of an open on a share, and of a read of `smaps` | |

To work on kernel patches, use `kernels/linux/patch-tree.py` of `main`.
