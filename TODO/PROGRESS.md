# Progress

`TODO/INDEX.md` holds 66 entries: 10 open, 5 partial, 0 blocked, 51 done.

This page holds the counts, the current state, the work order, and the
questions for the owner. `docs/HANDOFF.md` holds onboarding details. Write
the current state only; git keeps the history.

## State

* `kernels/` builds every kernel target (the unkernel bundle, `pvm-guest`,
  five `tcg-*`, `pvm-host`, `native-*`, `uml`, `uml-smp`,
  `uml-smp-bbr3`, LKL). `images/` builds `agent-box`, `agent-box-dev`
  and `host` as OCI, erofs and ext4. `hypervisors/` builds QEMU (with the
  `host-loopback` option of T-052), Cloud Hypervisor, Firecracker, r64m
  and arm64emu-user. `ci.yml` runs the gate and the pin check on each
  push.
* The latest release is `podos-20261209-1fe6766`: the latest release of
  GitHub, with `release-index.json` (T-044, T-046), the set descriptors
  and image manifests, the Incus bundles (T-048), and a signature that
  `pod-release` v0.91.0 verifies at `main` and the commit of the tag
  (T-045). `scripts/verify-release.sh TAG --all --hypervisors` checks a
  release.
* Release run 48261428796 (main at `fdc1262`) was queued at the end of
  the session of 2026-12-09: it carries the UML series of T-058, the
  SIGTERM fix of T-059 and patch 0025 of T-061. Verify it, then close
  T-058, T-059 and T-061 and GitHub #36 and #37.
* GitHub #25 lists the open issues of podos and the sibling issues
  addressed to podos. #2, #7, #14, #31 and #35 close when podvm closes
  `PodUtils/podvm#717`, `#739`, `#750`, `#790` and `#795`. #26 waits for
  ask 3 (`pod_release::manifest` reads the image and set manifests). #3
  waits for podinit, #5 for podvm, podinit and podnode.
* The `PodUtils/podcrates` pins (watchers with `ghread.py`,
  `issue-sync.yml`, `pod-todo`) are at `v0.91.0` (T-057).
* Branches `wip/t062-stub-filter` and `wip/t063-docker-uml` hold the
  unfinished work of T-062 and T-063 (`docs/HANDOFF.md`).

## Work order

Finish each entry, close it in place, update this page in the same commit,
then take the next entry. A new podvm ask on GitHub #2 (a kwemu patch, a
target change) comes first. GitHub #25 lists every open issue of podos and
each sibling issue addressed to podos, with its state.

1. T-059 (P1, M1, partial): An SMP UML hangs on SIGTERM (GitHub #37).
    The next release proves it.
2. T-061 (P2, M1, partial): The physical-memory FD in the stub of the
   untrusted `uml` target (ptrace mode). Patch 0025; a release proves it.
3. T-058 (P2, M1, partial): The seccomp-mode overhead series of `uml-smp`
    (GitHub #36). The next release proves it.
4. T-062 (P2, M1, partial): A host seccomp filter in the ptrace stub of
   `uml` (patch 0026).
5. T-064 (P1, M1): A UML guest livelocks at the host `vm.max_map_count`
   (p15 and p15b of GitHub #36).
6. T-065 (P2, M1): The compute series of GitHub #36 (p10, p11, p12, p14)
   and THP for the UML targets.
7. T-066 (P2, M1): The CPU pairing of p16 of GitHub #36 (`uml_pin`).
8. T-063 (P2, M2, partial): docker.service under UML on a cloud container
   (`wip/t063-docker-uml`).
9. T-060 (P3, M1): The vDSO of the host clock for the `uml` target.
10. T-020 (P2, M3): A post-quantum co-signature of the release
    `SHA256SUMS`. It waits for a `pod-release` that verifies it.
11. T-026 (P3, M1): A static LKL runner. It waits for a project that asks
    to use it.
12. T-032 (P3, M1): FIFO and socket nodes on kw9p (GitHub #18). It waits
    for podvm to name a program that needs them outside `/tmp`.
13. T-036 (P3, M3): A second study of ebpfos. It waits for its start
    condition.
14. T-038 (P3, M2): The operator items of the host image layer. It waits
    for podinit to answer question 3 on GitHub #3.
15. T-049 (P3, M1): Zig 0.17.1 in the pinned toolchain of the kernels
    (`PodUtils/static-pkgs#32`, GitHub #28). It waits for the unkernel
    tree to build with zig 0.17.

New asks of podvm (#2) and podinit (#3) come first.

## Questions for the owner

None open.
