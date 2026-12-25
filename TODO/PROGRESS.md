# Progress

`TODO/INDEX.md` holds 209 entries: 51 open, 35 partial, 0 blocked, 123 done.

This page holds the counts, the current state, the work order, and the
questions for the owner. `docs/HANDOFF.md` holds onboarding details. Write
the current state only; git keeps the history.

## State

* The newest releases are `podos-20261225-013ed82` (run 51774233266) and
  `vm-20261225-dac5838` (run 51771060567). They have all that `main` had on 2026-12-25 but
  `pvm-host` (`HOLD`, T-116). `docs/HANDOFF.md` has the state of each part, and the
  branches that hold work.
* Each kernel target is on Linux 7.4 but LKL (6.18, T-115). `uml-inproc` has no `HOLD`: podos
  owns its series (`docs/decisions.md`).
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
each sibling issue addressed to podos, with its state.

1. T-095 (P1, M1, partial): The kernel target `uml-inproc`. Version 10
   (0001-0012, `ee8373f5`, with the fix of T-102) is released in
   `vm-20261218-b1258e1`, with no `HOLD`. Next: `HZ=250` and the other items
   of its steps 4 and 5.
2. T-102 (P1, M1, partial): The guard of `uml-inproc` takes a wrapped
   `MemAvailable` of lxcfs as a large host. The fix (0011) is released in
   `vm-20261218-b1258e1`. Prove it on a wrapped value of lxcfs (step 3).
3. T-085 (P1, M3, partial): boot_requirements in each kernel manifest (GitHub
   #44, the answer to `PodUtils/podcrates#327`).
4. T-070 (P3, M1): Fewer host mappings for UML guest memory (GitHub #41).
5. T-071 (P3, M1, partial): The UML backlog of GitHub #41: step 1 (the
   coverage checks, with a delayed FUSE read) is in; items 2 to 6 and 8
   to 10 stay.
6. T-078 (P3, M2): A boot option of seccomp mode with no memory FD in
   the stub between batches (GitHub #40, ask 3).
7. T-090 (P3, M3, partial): The checked start of a development profile
    (GitHub #48).
8. T-020 (P2, M3): A post-quantum co-signature of the release
    `SHA256SUMS`. It waits for a `pod-release` that verifies it.
9. T-026 (P3, M1): A static LKL runner. It waits for a project that asks
    to use it.
10. T-032 (P3, M1): FIFO and socket nodes on kw9p (GitHub #18). It waits
    for podvm to name a program that needs them outside `/tmp`.
11. T-036 (P3, M3): A second study of ebpfos. It waits for its start
    condition.
12. T-038 (P3, M2): The operator items of the host image layer. It waits
    for podinit to answer question 3 on GitHub #3.
13. T-049 (P3, M1): Zig 0.17.1 in the pinned toolchain of the kernels
    (`PodUtils/static-pkgs#32`, GitHub #28). It waits for the unkernel
    tree to build with zig 0.17.
14. T-099 (P2, M1): `uml-inproc` stands still while the host refuses one more
    thread. Do it in the next series, with its author.
15. T-101 (P2, M1, partial): `vm.yml` can take the image of an earlier run.
    No full run with `image_run` has finished.
16. T-104 (P2, M1, partial): The link of a UML kernel uses the GNU ld of the
    host. The build now stops below GNU ld 2.42; the pin stays.
17. T-146 (P3, M2): The UML kernels make 13 network interfaces that nobody
    asked for.
18. T-147 (P3, M2): The host can only read on the console that it is short of
    memory.
19. T-110 (P2, M1, partial): No check runs the faults of the vector driver that
    patch 0011 fixes.
20. T-105 (P1, M1, partial): The unkernel bundle for a distribution with
    systemd.
21. T-106 (P2, M2, partial): Build each image in a container, for both
    architectures.
22. T-107 (P1, M2, partial): The image web: a stock systemd for a browser tab.
23. T-108 (P1, M3, partial): The golden snapshot and the system checks of the
    image web in each release.
24. T-115 (P3, M2): The LKL library is on Linux 6.18: its port to 7.4 hangs
    before init.
25. T-116 (P1, M1, partial): PVM host interface updates and open review items.
26. T-157 (P1, M3): The released reader of podcrates reads no manifest of
    podos-artifact-2.
27. T-158 (P2, M1): uml-inproc does not check that the host has FSGSBASE and
    XSAVE.
28. T-159 (P2, M3): No boot check proves the mode pvm-guest, and a runner can
    skip gVisor.
29. T-160 (P2, M1): The kernel uml accepts seccomp=on, and its guest then
    loses a process at a SIGBUS.
30. T-190 (P1, M1, partial): The guest kernels lack options that Docker, k3s,
    Incus, LVM and eBPF tools need.
31. T-191 (P3, M2): Options that cost much or that change each container:
    IPIP, GRE, AppArmor, SCTP, XFS, NFS.
32. T-192 (P3, M2): No fentry programs of BPF on tcg-* and pvm-guest.
33. T-193 (P2, M1, partial): uml and uml-smp take a segment base that an x86
    kernel refuses.
34. T-120 (P1, M1, partial): uml-inproc: a guest CPU enters the host process
    of a program that ends.
35. T-122 (P1, M1, partial): uml-inproc: the host ends a process of the guest
    with SIGSEGV.
36. T-127 (P3, M1): uml-inproc: a program that reads, copies or cuts its own
    code meets the jumps.
37. T-167 (P1, M1, partial): uml-inproc: mremap() that grows and moves a file
    mapping leaks pages.
38. T-131 (P3, M2): unkernel: a stored machine starts only with the same count
    of CPUs.
39. T-132 (P3, M2): unkernel: packs for the 64-bit kernel and for more than
    one CPU.
40. T-133 (P3, M3): unkernel: native WebAssembly programs in place of hot
    guest programs.
41. T-134 (P2, M3): The feature layers of images/systems as files of a
    release.
42. T-185 (P3, M2): unkernel: a program at an event stop of its tracer still
    refuses a save.
43. T-186 (P2, M2, partial): unkernel: a save writes the code caches of each
    CPU.
44. T-187 (P3, M2, partial): images: resume --new-link ends the connections
    made since the return too.
45. T-188 (P3, M1, partial): unkernel: the cost of the wheel, of touch and of
    linux/0013 is not measured.
46. T-189 (P3, M2): unkernel: a desktop gets a key before an earlier click
    with XInput 2.
47. T-153 (P1, M3, partial): A GPU of the host in the guest with no step by
    hand (GitHub #72).
48. T-154 (P3, M1): uml-smp: a program that had threads gives no stub back to
    the pool.
49. T-155 (P3, M1): hostdev=: an ioctl() that waits takes a CPU of the guest.
50. T-156 (P2, M1, partial): The usual UML kernels lack options that a
    distribution uses.
51. T-180 (P1, M1, partial): uml-smp: a program with the alignment check flag
    loses its stub.
52. T-182 (P2, M1): The check hostvdso fails at times where the host refuses
    personality().
53. T-183 (P2, M1): uml-smp: threads side by side lose time when they map and
    unmap memory.
54. T-184 (P3, M1): On gVisor the ptrace mode counts a third of the user time
    as system time.
55. T-200 (P3, M2): No UML kernel starts in a machine of uml-inproc.
56. T-201 (P2, M2): Words that each launcher gives and that the UML kernels
    can know.
57. T-203 (P2, M2): A UML kernel does not tell its guest what is built into
    it.
58. T-214 (P3, M2): A UML guest with no mem= gets 64 MB, and each launcher has
    a formula.
59. T-196 (P2, M1): A UML guest whose memory file is on a disk stands still
    when the host throttles writers.
60. T-215 (P2, M1, partial): A program under memory.max is killed while the
    swap has room.
61. T-135 (P3, M1): tb-link of riscv64 stopped once under qemu-pcache, not
    explained.
62. T-171 (P2, M1, partial): The heap and .bss have exec permission in each
    UML kernel.
63. T-172 (P2, M1, partial): uml-inproc: the waits with no bound, and what
    ends each.
64. T-207 (P1, M1, partial): uml-inproc stands still while the host holds back
    a write to its disk.
65. T-208 (P1, M1, partial): uml-inproc says nothing when a guest CPU stands
    still.
66. T-209 (P2, M1, partial): uml-inproc: two faults of requests between
    threads, found by reading.
67. T-221 (P2, M1): uml-inproc: a guest CPU writes to the disk itself, and
    another host thread takes it over when that lasts.
68. T-222 (P2, M1): UML: calls of the host that can wait and that a guest CPU
    still makes.
69. T-223 (P3, M1): uml-inproc: 64 writes that wait for room on the host keep
    each discard out.
70. T-230 (P2, M1): UML: a write-back for hostfs, so that small writes on a
    share are fast again.
71. T-231 (P1, M1, partial): uml-smp: a program that forks and gets signals
    can end with SIGSEGV, and init with it.
72. T-162 (P3, M2): uml-inproc: the guard cannot tell which of the forked
    programs has taken the shared memory.
73. T-163 (P2, M2, partial): uml-inproc: the memory guard ends programs of a
    crowd that does not grow.
74. T-175 (P3, M2): uml-inproc: the speed of the memory guard on an aged
    guest, and what each program costs the host.
75. T-176 (P3, M2): A full guest of the other kernels can end a program while
    memory is free in the lists of its CPUs.
76. T-177 (P3, M2): uml-inproc: memory of the guest kernel that grows on a
    short host is not stopped.
77. T-178 (P2, M2): uml-inproc and uml-smp: a guest CPU makes the holes for
    free memory.
78. T-179 (P3, M2): uml-inproc: a fork bomb makes a short host dry for
    seconds.
79. T-232 (P2, M2): No image of podos has a browser, or Docker for a box of
    its own.
80. T-238 (P3, M1): The checks of the hostfs shares never ran on gVisor.
81. T-239 (P2, M1): A machine state never moved between two hosted notebooks.
82. T-236 (P3, M1): um_free_irq() frees an entry that the handler of SIGIO can
    still have.
83. T-218 (P3, M2): Downloads of a build that have one source and no pin of
    podos.
84. T-219 (P3, M2): Zig stopped one unkernel build with "No available targets".
85. T-220 (P3, M2): The headers package of a native kernel can hold a temporary
    file of kbuild.
86. T-235 (P1, M1, partial): UML: TCP through passt loses packets, and an
    upload can fall below 1 MiB/s.

New asks of podvm (#2) and podinit (#3) come first.

## Questions for the owner

None.
