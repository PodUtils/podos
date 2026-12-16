# Progress

`TODO/INDEX.md` holds 96 entries: 16 open, 22 partial, 0 blocked, 58 done.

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
* The latest release is `podos-20261209-20df62d` (run 48287292046): patch
  0026 of T-062 and the series of T-064, T-065 and T-066 (patches 0027 to
  0033: the host mapping limit, THP `always`, the compute series, the CPU
  pairing). `scripts/verify-release.sh TAG --all --hypervisors` passes on
  it (it needs `cosign`). Earlier: `podos-20261209-fdc1262` (T-058,
  T-059, T-061).
* `main` holds patches 0034 to 0044, 0046 and 0047 (T-086, T-063, T-067, T-068, T-069, T-060,
  T-074, T-076, T-077, T-079, T-080, T-081), the options of T-072 and
  T-073, the coverage checks of T-071 and the gate check `boot` (T-084).
  Release run 48342178705 (`main` at `73c4326`: all but T-071, T-081 and
  T-084) was in progress at the end of the session of 2026-12-09; verify
  it, then close the `partial` entries that it proves.
* GitHub #25 lists the open issues of podos and the sibling issues
  addressed to podos. #2, #7, #14 and #31 close when podvm closes
  `PodUtils/podvm#717`, `#739`, `#750` and `#790` (#35 closed). #26 waits for
  ask 3 (`pod_release::manifest` reads the image and set manifests). #3
  waits for podinit, #5 for podvm, podinit and podnode.
* The `PodUtils/podcrates` pins (watchers with `ghread.py`,
  `issue-sync.yml`, `pod-todo`) are at `v0.91.0` (T-057).
* `wip/t062-stub-filter` and `wip/t063-docker-uml` are merged or
  replaced on `main`; delete them.
* Branches `wip/t081-zswap-pool` (T-081 step 4, T-082) and
  `wip/t083-userfaultfd` (T-083) hold unfinished work (`docs/HANDOFF.md`).
* GitHub #44 (COORD-016) answers `PodUtils/podcrates#327`: T-085 owes the
  exact shape of `boot_requirements`.

## Work order

Finish each entry, close it in place, update this page in the same commit,
then take the next entry. A new podvm ask on GitHub #2 (a kwemu patch, a
target change) comes first. GitHub #25 lists every open issue of podos and
each sibling issue addressed to podos, with its state.

1. T-094 (P1, M2, partial): The parts of a VM that is an ordinary process
   (`vm/`): the Ubuntu disk and passt.
2. T-095 (P1, M1, partial): The kernel target `uml-inproc`. It waits for the release
   of its author for use; the split and the checks do not wait.
3. T-096 (P1, M1, partial): The TLB sync of UML can undo a change of a page
   table entry (patch 0048).
4. T-086 (P1, M1, partial): The ubd COW bitmap (GitHub #45, patches
   0046 and 0047). A release proves it.
5. T-087 (P2, M1): A COW check in the UML boot checks (GitHub #45, ask 4).
6. T-085 (P1, M3): boot_requirements in each kernel manifest (GitHub
   #44, the answer to `PodUtils/podcrates#327`).
7. T-066 (P2, M1, partial): The CPU pairing `uml_pin` (patch 0033), in
   `podos-20261209-20df62d`; the boot check of the SMP targets
   writes the spread and the native cost to `bench.txt`. A release proves it.
8. T-063 (P2, M2, partial): The memory file of UML goes to a tmpfs
   (patch 0034, the `tmpdir` check). A release proves it.
9. T-074 (P1, M1, partial): The fixes of the independent review of GitHub
   #36 (patches 0035 and 0036; the reboot and `seccomp=off` checks). A
   release proves it.
10. T-076 (P3, M2, partial): The boot words of UML do not go on to the init
   of the guest (the `noarg` check). A release proves it.
11. T-067 (P1, M1, partial): A TLB flush of SMP UML waits for the other
   CPUs of the MM (patches 0037 and 0038, the `tlbsmp` check; GitHub #39).
   A release proves it.
12. T-077 (P2, M2, partial): `user_page()` and the futex operations of UML
   (patch 0037). A release proves it.
13. T-072 (P2, M1, partial): CPUSETS, CFS_BANDWIDTH, FANOTIFY and bridge
   VLAN filtering in the kernels (GitHub #42). A release proves it.
14. T-068 (P2, M1, partial): The FD 3 of the seccomp stub: the trust note
    and the argument checks of the stub filter (patch 0039). A release
    proves it.
15. T-069 (P2, M1, partial): Free page reporting of a UML guest (patch 0040,
   the `freerep` check; GitHub #41). A release proves it.
16. T-075 (P2, M2): docker.service does not finish its start under UML
    when the host CPUs are busy.
17. T-060 (P3, M1, partial): The vDSO of the host clock for the `uml` target
    (patch 0041, the `hostvdso` check). A release proves it.
18. T-070 (P3, M1): Fewer host mappings for UML guest memory (GitHub #41).
19. T-071 (P3, M1, partial): The UML backlog of GitHub #41: step 1 (the
    coverage checks, with a delayed FUSE read) is in; items 2 to 6 and 8
    to 10 stay.
20. T-073 (P3, M2, partial): Incus in agent-box (GitHub #42): the forward
    rules and the separate state file system (`install-external`) pass the
    UML test. A release proves it.
21. T-078 (P3, M2): A boot option of seccomp mode with no memory FD in
    the stub between batches (GitHub #40, ask 3).
22. T-079 (P3, M1, partial): The seccomp stub keeps only the host vDSO, and
    a SIGBUS goes to the guest (patch 0042). A release proves it.
23. T-080 (P3, M2, partial): A SIGBUS of the guest gets its fault address
    (patch 0043, the `sigbus` check). A release proves it.
24. T-084 (P2, M3, partial): The gate builds the /init of the boot check for
    each architecture; step 2 (the zig in `ci.yml`) after the release run.
25. T-081 (P2, M1, partial): zswap and a page that does not compress
    (patch 0044 for UML); step 4 (the other targets) stays.
26. T-082 (P3, M1): A pooled stub keeps the host mappings of its last MM.
27. T-083 (P3, M1): userfaultfd in the kernels.
28. T-092 (P2, M1): The `hostvdso` check failed one time in 11 on a busy host.
29. T-093 (P2, M1): The unkernel build and an empty download of git.kernel.org.
30. T-091 (P2, M1): A flush of the guest does not sync the ubd file of the host.
31. T-088 (P2, M1, partial): A COW that moves between hosts (GitHub #46):
    the base, checkpoint and data disk tools are in; the manifest fields and
    a check across two hosts stay.
32. T-090 (P3, M3, partial): The checked start of a development profile
    (GitHub #48).
33. T-020 (P2, M3): A post-quantum co-signature of the release
    `SHA256SUMS`. It waits for a `pod-release` that verifies it.
34. T-026 (P3, M1): A static LKL runner. It waits for a project that asks
    to use it.
35. T-032 (P3, M1): FIFO and socket nodes on kw9p (GitHub #18). It waits
    for podvm to name a program that needs them outside `/tmp`.
36. T-036 (P3, M3): A second study of ebpfos. It waits for its start
    condition.
37. T-038 (P3, M2): The operator items of the host image layer. It waits
    for podinit to answer question 3 on GitHub #3.
38. T-049 (P3, M1): Zig 0.17.1 in the pinned toolchain of the kernels
    (`PodUtils/static-pkgs#32`, GitHub #28). It waits for the unkernel
    tree to build with zig 0.17.

New asks of podvm (#2) and podinit (#3) come first.

## Questions for the owner

None open.
