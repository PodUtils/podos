# Progress

`TODO/INDEX.md` holds 237 entries: 50 open, 23 partial, 0 blocked, 164 done.

This page holds the counts, the current state, the work order, and the
questions for the owner. `docs/HANDOFF.md` holds onboarding details. Write
the current state only; git keeps the history.

## State

* **The owner stopped the work on 2026-12-26, after the two releases of that day. Go on when the owner
  asks for it.** `docs/HANDOFF.md` has the state of each part, what `main` has more than the releases, the
  branches that hold work, and what comes first.
* The newest releases are `podos-20261226-54e6f35` (run 51893120512, published by 51912903649) and
  `vm-20261226-54e6f35` (run 51893123737, published by 51902464523).
* Each kernel target is on Linux 7.4, and LKL too (T-115). `pvm-host` has `HOLD` (T-116). podos owns
  the series of `uml-inproc` (`docs/decisions.md`).
* A `vm-*` release is never the "latest" release of GitHub.
* GitHub #25 lists the open issues of podos and the sibling issues addressed to podos.
  #2 closes when podvm closes `PodUtils/podvm#717`, #31 when it closes `#790`. #3 waits for
  podinit, #5 for podvm, podinit and podnode, #44 for podcrates (T-157).
* The `PodUtils/podcrates` pins (watchers with `ghread.py`, `issue-sync.yml`,
  `pod-todo`) are at `v0.91.0` (T-057).

## Work order

Finish each entry, close it in place, update this page in the same commit,
then take the next entry. A new podvm ask on GitHub #2 (a kwemu patch, a
target change) comes first. GitHub #25 lists every open issue of podos and
each sibling issue addressed to podos, with its state. The first seven entries come from the
releases of 2026-12-26. An entry that waits for somebody says so: take the next one.

1. T-336 (P2, M1): UML: small findings of the readers of 2026-12-26.
2. T-335 (P2, M1): passt: what a reader found beside the repair 0016.
3. T-337 (P2, M1): uml-inproc: with a fork bomb at a real memory limit the host
    can still end one process.
4. T-339 (P2, M1): passt: one connection of 268 timed out after passt had
    stood still for 19 s.
5. T-116 (P1, M1, partial): PVM host interface updates and open review items.
6. T-230 (P2, M1): UML: a write-back for hostfs, so that small writes on a
    share are fast again.
7. T-340 (P2, M1): The load test of a VM is only on a branch.
8. T-070 (P3, M1): Fewer host mappings for UML guest memory (GitHub #41).
9. T-071 (P3, M1, partial): The UML backlog of GitHub #41: step 1 (the
    coverage checks, with a delayed FUSE read) is in; items 2 to 6 and 8
    to 10 stay.
10. T-078 (P3, M2): A boot option of seccomp mode with no memory FD in
    the stub between batches (GitHub #40, ask 3).
11. T-090 (P3, M3, partial): The checked start of a development profile
    (GitHub #48).
12. T-020 (P2, M3): A post-quantum co-signature of the release
    `SHA256SUMS`. It waits for a `pod-release` that verifies it.
13. T-026 (P3, M1): A static LKL runner. It waits for a project that asks
    to use it.
14. T-032 (P3, M1): FIFO and socket nodes on kw9p (GitHub #18). It waits
    for podvm to name a program that needs them outside `/tmp`.
15. T-036 (P3, M3): A second study of ebpfos. It waits for its start
    condition.
16. T-038 (P3, M2): The operator items of the host image layer. It waits
    for podinit to answer question 3 on GitHub #3.
17. T-049 (P3, M1): Zig 0.17.1 in the pinned toolchain of the kernels
    (`PodUtils/static-pkgs#32`, GitHub #28). It waits for the unkernel
    tree to build with zig 0.17.
18. T-101 (P2, M1, partial): `vm.yml` can take the image of an earlier run.
    No full run with `image_run` has finished.
19. T-104 (P2, M1, partial): The link of a UML kernel uses the GNU ld of the
    host. The build now stops below GNU ld 2.42; the pin stays.
20. T-110 (P2, M1, partial): No check runs the faults of the vector driver that
    patch 0011 fixes.
21. T-106 (P2, M2, partial): Build each image in a container, for both
    architectures.
22. T-107 (P1, M2, partial): The image web: a stock systemd for a browser tab.
23. T-157 (P1, M3): The released reader of podcrates reads no manifest of
    podos-artifact-2.
24. T-158 (P2, M1): uml-inproc does not check that the host has FSGSBASE and
    XSAVE.
25. T-191 (P3, M2): Options that cost much or that change each container:
    IPIP, GRE, AppArmor, SCTP, XFS, NFS.
26. T-192 (P3, M2): No fentry programs of BPF on tcg-* and pvm-guest.
27. T-120 (P1, M1, partial): uml-inproc: a guest CPU enters the host process
    of a program that ends.
28. T-122 (P1, M1, partial): uml-inproc: the host ends a process of the guest
    with SIGSEGV.
29. T-127 (P3, M1): uml-inproc: a program that reads, copies or cuts its own
    code meets the jumps.
30. T-131 (P3, M2): unkernel: a stored machine starts only with the same count
    of CPUs.
31. T-132 (P3, M2): unkernel: packs for the 64-bit kernel and for more than
    one CPU.
32. T-133 (P3, M3): unkernel: native WebAssembly programs in place of hot
    guest programs.
33. T-134 (P2, M3): The feature layers of images/systems as files of a
    release.
34. T-185 (P3, M2): unkernel: a program at an event stop of its tracer still
    refuses a save.
35. T-186 (P2, M2, partial): unkernel: a save writes the code caches of each
    CPU.
36. T-188 (P3, M1, partial): unkernel: the cost of the wheel, of touch and of
    linux/0013 is not measured.
37. T-189 (P3, M2): unkernel: a desktop gets a key before an earlier click
    with XInput 2.
38. T-153 (P1, M3, partial): A GPU of the host in the guest with no step by
    hand (GitHub #72).
39. T-154 (P3, M1): uml-smp: a program that had threads gives no stub back to
    the pool.
40. T-182 (P2, M1): The check hostvdso fails at times where the host refuses
    personality().
41. T-183 (P2, M1): uml-smp: threads side by side lose time when they map and
    unmap memory.
42. T-184 (P3, M1): On gVisor the ptrace mode counts a third of the user time
    as system time.
43. T-200 (P3, M2): No UML kernel starts in a machine of uml-inproc.
44. T-201 (P2, M2): Words that each launcher gives and that the UML kernels
    can know.
45. T-203 (P2, M2): A UML kernel does not tell its guest what is built into
    it.
46. T-214 (P3, M2): A UML guest with no mem= gets 64 MB, and each launcher has
    a formula.
47. T-196 (P2, M1): A UML guest whose memory file is on a disk stands still
    when the host throttles writers.
48. T-135 (P3, M1): tb-link of riscv64 stopped once under qemu-pcache, not
    explained.
49. T-208 (P1, M1, partial): uml-inproc says nothing when a guest CPU stands
    still.
50. T-221 (P2, M1): uml-inproc: a guest CPU writes to the disk itself, and
    another host thread takes it over when that lasts.
51. T-222 (P2, M1): UML: calls of the host that can wait and that a guest CPU
    still makes.
52. T-223 (P3, M1): uml-inproc: 64 writes that wait for room on the host keep
    each discard out.
53. T-175 (P3, M2): uml-inproc: the speed of the memory guard on an aged
    guest, and what each program costs the host.
54. T-232 (P2, M2): No image of podos has a browser, or Docker for a box of
    its own.
55. T-238 (P3, M1): The checks of the hostfs shares never ran on gVisor.
56. T-239 (P2, M1): A machine state never moved between two hosted notebooks.
57. T-218 (P3, M2): Downloads of a build that have one source and no pin of
    podos.
58. T-280 (P2, M3): kvm_pvm: no run on a CPU with INVLPGB, on bare metal or on
    an 8370C.
59. T-290 (P3, M2): docker load takes no OCI archive of podos.
60. T-270 (P1, M1, partial): UML: a file on a share loses data when its other
    hard link is looked up.
61. T-271 (P2, M1, partial): UML: a limit for the size of a file on the host
    ends the guest.
62. T-273 (P3, M2): UML: a program that opens a name on a share gets the file
    that had this name before.
63. T-274 (P1, M1, partial): UML: a program writes into another file of the
    host after a rename there.
64. T-242 (P3, M1): uml-smp: a write to a hostfs share was still open after 5
    s, on a kernel that waits in each poll.
65. T-250 (P3, M2): uml-inproc: two old findings under memory pressure that
    nobody has shown again.
66. T-251 (P3, M2): uml-inproc: the disk threads hold the guest back before
    the host does.
67. T-252 (P3, M2): uml-inproc: a guest CPU whose process the host has ended
    waits for a new one with interrupts off.
68. T-260 (P2, M2): A program under a small memory limit is ended for huge
    pages that it does not use.
69. T-261 (P3, M2): uml-inproc: who fills pipes is not found after a walk that
    was cut off.
70. T-262 (P3, M2): A guest that is full of pipes ends its largest programs,
    not the one that fills them.
71. T-310 (P2, M1): hostdev=: a program that sleeps until the GPU is ready
    copies slowly.
72. T-334 (P2, M1): uml-inproc: the watcher does not see each wait for a claim
    of a stopped process.
73. T-338 (P3, M2): uml-inproc: a fork in the guest costs 1.6 to 1.8 times one of
    the host.

New asks of podvm (#2) and podinit (#3) come first.

## Questions for the owner

1. T-116: who can read the switcher of `pvm-host`? It needs a person who knows the entry code of
   x86: `arch/x86/entry/entry_64_switcher.S`, the PVM changes in `entry_64.S` and `calling.h`, and
   `pvm_vcpu_run_noinstr()` in `pvm.c`. The review by an agent could not finish there. The target
   keeps its `HOLD` until then. `PVM-SECURITY.md` lists what else is not tested or reviewed.
