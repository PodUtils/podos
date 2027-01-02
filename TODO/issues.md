# Issues

Each GitHub issue of `PodUtils/podos`, mapped to its record entries.
`TODO/github.txt` lists the numbers. `TODO/RULES.md` gives the rules.

| Issue | Kind | Subject | State | Entries |
| --- | --- | --- | --- | --- |
| #1 | report | Proposal: a PodUtils distribution, own kernel and userland, built once for every podvm rung (new sibling project) | closed (transferred from `PodUtils/podcrates#278`) | T-002, T-003, T-004, T-005, T-006, T-013, T-014 |
| #2 | coord | COORD-001: kernels and the unkernel bundle for podvm's rungs (to podvm) | open (answers `PodUtils/podvm#717`) | T-007, T-008, T-009, T-010, T-011, T-012, T-015, T-016 |
| #3 | coord | COORD-002: the podos images for podinit: agent-box and host, layers and formats (to podinit) | open | T-005, T-038 |
| #4 | coord | COORD-003: manifests, the UML mode line, BBRv3 and LKL for podvm (to podvm) | closed (answers `PodUtils/podvm#728`) | T-017, T-018, T-019 |
| #5 | coord | COORD-004: every kernel, image and hypervisor of PodUtils is built by podos (to all) | open (the ruling of 2026-12-03) | T-021, T-023, T-024 |
| #6 | coord | COORD-005: podos took the test-machine client of COORD-161 (to podcrates) | closed (podos adopted the client at `5def3ef`) | |
| #7 | coord | COORD-006: qemu-pcache, qemu-pcid and the kernel of a podvm guest: the answer to COORD-292 (to podvm) | closed (`PodUtils/podvm#739` is closed) | T-022, T-025 |
| #8 | coord | COORD-007: the podos manifest, the release notes and the hypervisor release: the answer to COORD-165 (to podcrates) | closed (every ask answered; T-026 keeps the LKL runner) | T-026, T-028 |
| #13 | coord | COORD-008: PCI on tcg-loongarch64 and no 8250 IRQ probe in pvm-guest: the answer to COORD-300 (to podvm) | closed (podvm closed `PodUtils/podvm#747`) | T-027 |
| #14 | coord | COORD-009: static r64m and arm64emu-user: the answer to COORD-303 (to podvm) | closed (`PodUtils/podvm#750` is closed) | T-029, T-030 |
| #9 | request | [gh action] requested: ci.yml on main, release.yml from run 47143203967 | closed | |
| #10 | request | [gh action] requested: ci.yml and a full release.yml of main at 2158162 (T-027) | closed | |
| #11 | request | [gh action] requested: re-run the failed jobs of release run 47254201053 | closed | |
| #12 | request | [gh action] requested: ci.yml and a full release.yml of main at 47d7c5a (T-027, unkernel patches 0009 and 0010) | closed | |
| #15 | request | [gh action] requested: ci.yml, issue-sync.yml and a full release.yml of main at 1a69347 (T-021, T-028, T-029, T-030) | closed (release run 47302584775 failed at the tag) | |
| #16 | coord | COORD-010: the hypervisor manifests of podos and the take of v0.89.0: the answer to COORD-166 (to podcrates) | closed (podcrates v0.90.0 reads the hypervisor manifests) | T-028 |
| #17 | request | [gh action] requested: ci.yml, issue-sync.yml and a full release.yml of main at 3edc793 (T-028, T-029, T-030, T-031) | closed (release `podos-20261204-30d303b`) | |
| #18 | coord | COORD-011: the levers of `PodUtils/podvm@T-2120`, the JIT host of the smoke test and mkfifo on 9p: the answer to COORD-311 (to podvm) | closed (podvm closed `PodUtils/podvm#763`) | T-032 |
| #19 | request | [gh action] requested: ci.yml, issue-sync.yml and a full release.yml of main at f047ff5 (T-033, T-034, T-035, T-037) | closed (release run 47493668576 failed: Alpine removed busybox-static r31) | |
| #20 | request | [gh action] requested: ci.yml, issue-sync.yml and a full release.yml of main at e1ac16d (T-033, T-034, T-035, T-037, T-039, unkernel patch 0011) | closed (release `podos-20261205-1ba8863`) | |
| #21 | report | agent-box: fix systemd tmp.mount/podos-swapfile cycle and ship a dev profile with pinned PodUtils check tools | closed (T-042 and T-043 done in `podos-20261208-766fa28`) | T-042, T-043 |
| #22 | report | Unified per-arch kernel+image set digests, latest release index, and kernel built-in / host-driver hardening | closed (T-044 to T-047 done; `release-index.json` and the latest release in `podos-20261209-1fe6766`) | T-044, T-045, T-046, T-047 |
| #23 | report | Qualify an opt-in Incus container profile with an offline payload | closed (T-048 done in `podos-20261208-22f8048`) | T-048 |
| #24 | report | Published UML kernel cannot mount the unkernel Zstd EROFS image | closed (T-041 and T-044 done) | T-041, T-044 |
| #25 | tracker | Meta: open issues of podos and of the siblings addressed to podos (2026-12-08) | open | T-026, T-038, T-040, T-041, T-042, T-043, T-044, T-045, T-046, T-047, T-048 |
| #26 | coord | COORD-012: podos signs at main and binds the commit of the tag; Index::signed_as and the set schema of #308 (to podcrates) | closed (the version 1 schema and the signer are done; #44 has version 2) | T-044, T-045, T-046 |
| #27 | request | [test machine] requested: podos T-043 and T-040: image and kernel builds | closed (T-043 and T-049 ran on it) | |
| #28 | coord | COORD-013: podos keeps zig 0.16.0 for the unkernel tree; cargo-nextest follows with T-043 (to static-pkgs) | closed (both asks of `PodUtils/static-pkgs#32` answered) | T-043, T-049 |
| #29 | request | [test machine] requested: podos T-048: a KVM VM for the Incus canary | closed (the KVM canary of T-048 passed) | |
| #30 | request | [test machine] requested: podos T-052: the static QEMU with host-loopback | closed (the QEMU of T-052 built and checked) | |
| #31 | coord | COORD-014: CONFIG_DUMMY in the guest kernels of podos-20261208-766fa28: the answer to COORD-317 (to podvm) | open (answers `PodUtils/podvm#790`) | T-050 |
| #32 | report | The UML kernels panic in vector_net_open on the tap transport | closed (T-053 done in `podos-20261209-ab843ee`) | T-053 |
| #33 | report | agent-box under UML: user@0.service fails, and the image has no identity or network seed | closed (T-054 done in `podos-20261209-ab843ee`) | T-054 |
| #34 | report | The requirements of the UML kernels on a locked-down host, and measured numbers | closed (T-055 done: the docs, patch 0012 and the numbers) | T-055 |
| #35 | coord | COORD-015: the host-loopback option of -netdev user in podos-20261208-22f8048: the answer to COORD-320 (to podvm) | closed (podvm closed `PodUtils/podvm#795`) | T-052 |
| #36 | report | uml-smp: ten patches that cut seccomp-mode overhead, and a boot check that measures | closed (`podos-20261216-ad0aa94`) | T-058, T-064, T-065, T-066, T-074 |
| #37 | report | SMP UML hangs on SIGTERM while CPU 0 is idle: last_ditch_exit runs blocking exitcalls on the idle thread | closed (T-059 done in `podos-20261209-fdc1262`) | T-059 |
| #38 | request | [test machine] requested: T-063, Docker under UML | closed (released) | |
| #39 | report | uml-smp: a TLB flush does not reach other UML CPUs, so a stub running there keeps stale host mappings; THP (0030) makes khugepaged and compaction rely on it | closed (`podos-20261216-ad0aa94`) | T-067 |
| #40 | report | uml-smp: every seccomp stub holds the guest memory file as FD 3 (0016): document that a guest is not a boundary between its users, and narrow the stub's mmap filter | open | T-068, T-078 |
| #41 | report | UML performance backlog after the seccomp series: free page reporting, xstate copy on change, rseq, UMWAIT, io_uring ubd, huge kernel text, fewer host mappings | open | T-069, T-070, T-071 |
| #42 | report | Incus inside a uml-smp guest works; agent-box's 3.1 GB root, CPUSETS, CFS_BANDWIDTH, FANOTIFY and Docker's FORWARD DROP get in the way | closed (`podos-20261216-ad0aa94`) | T-072, T-073 |
| #43 | request | [test machine] requested: T-075, Docker under UML with busy host CPUs | closed (released) | |
| #44 | coord | COORD-016: boot_requirements and the roles of the PVM kernels: the answer to COORD-182 (to podcrates) | open (answers `PodUtils/podcrates#327`) | T-085 |
| #45 | report | uml, uml-smp: the ubd COW file loses bitmap bits on disk, so a later boot of the COW reads stale blocks from the backing file (ext4 checksum errors) | closed (`podos-20261216-ad0aa94`) | T-086, T-087 |
| #46 | report | Persistent UML machines: a COW that moves between hosts needs the backing mtime in the manifest, an unmodified base, a data-disk seed and a static mconsole client | closed | T-086, T-087, T-088, T-239 |
| #47 | report | hypervisors/qemu: ship qemu-storage-daemon (with the FUSE export) and qemu-nbd beside qemu-img | closed (the next release carries the assets) | T-089 |
| #48 | report | Checked cold-start profiles for session tooling and distribution development | open | T-090 |
| #63 | coord | COORD-017: pod-todo takes the tag vm-DATE-SHA for a numbered release (to podcrates) | open | |
| #64 | report | vm-state save: let the caller limit how long the machine stands still | closed (`vm-20261225-dac5838`) | T-088 |
| #65 | report | uml-smp and uml: a release with ubd.dirty=, so that vm-state can save their machines while they run | closed (`podos-20261225-013ed82`) | T-088, T-091 |
| #66 | report | uml-inproc: a full guest can end a program while its free memory goes back to the host | closed (`vm-20261225-dac5838`) | T-098, T-103 |
| #67 | report | uml-inproc: the machine stands still while the host refuses one more thread | closed (the release after `podos-20261225-8e8451e`) | T-099 |
| #68 | report | uml-inproc: a program in a time namespace could read the clock from a freed page of the guest (cured in vm-20261218-b15ffec) | closed (`vm-20261218-b15ffec`) | T-100 |
| #69 | report | uml-inproc: the guest ends itself when a host thread of a guest CPU goes away in a burst of short-lived threaded programs, with memory free | open | T-120 |
| #72 | report | uml, uml-smp: the first program of the guest ends on a gVisor host (no trap number and no error code in the signal context) | closed (`podos-20261225-013ed82`) | T-150, T-152 |
| #73 | report | uml-smp: the threads of one guest process never run at the same time; a patch gives each its own host thread (3.9 times the work with 4 threads) | closed (`podos-20261225-013ed82`; T-183 has the open cost) | T-151 |
| #74 | report | uml, uml-smp: page cache never goes back to the host, and the host's OOM killer ends the guest; a patch adds um_host_free= | closed (`podos-20261225-013ed82`) | T-151 |
| #75 | report | uml-smp: Chrome's sandbox, kubelet and shared folders: syscall_rollback(), /proc/cpuinfo and hostfs_owner= | closed (`podos-20261225-013ed82`, `vm-20261225-dac5838`) | T-150, T-151 |
| #76 | report | vm: what a launcher must still set from outside: Docker at -10 with no start limit, ip_forward before Docker, noreboot for uml-smp, the size of mem= | closed (`vm-20261225-dac5838`) | T-094, T-097 |
| #77 | report | hostfs: no extended attributes in a share (an untested draft), and a link inside the share leads a mount out of hostfs=DIR | closed (`podos-20261225-013ed82`; T-141 has the share checks in gVisor) | T-141 |
| #78 | report | uml-inproc: the memory guard after version 10: six limits with their causes and the designed changes | closed (the release after `vm-20261225-8e8451e`) | T-095, T-102 |
| #79 | report | um x86: arch_fixup() reads the exception table in a form that it no longer has | closed (`podos-20261225-013ed82`) | T-225 |
| #80 | report | Linux 7.4, QEMU 11.2.0 and unkernel are out: which patches of podos they have, and which need a rebase | closed (`podos-20261225-013ed82`) | T-224 |
| #82 | coord | COORD-018: uml-inproc no longer writes past a syscall instruction (to podnet) | open (answers `PodUtils/podnet#1029`) | T-127, T-128 |
| #83 | coord | COORD-019: podvm owns the launcher of a VM that is an ordinary process; podos gives it one contract (to podvm) | open | T-201 |
| #84 | report | uml-inproc: a mapped file can show old private memory instead of the file, with no error: a refused munmap() at the host's vm.max_map_count is dropped | closed (`vm-20270101-08e22e9`) | T-341 |

#49 to #62, #70, #71 and #81 are pull requests: #49 (T-090), #51 (the clock check of the
boot check), #52, #59 and #61 (T-088), #53 (T-066), #54 (T-068), #55 (T-089),
#56 and #60 (T-071), #57 (T-072, T-073), #58 (T-086) and #62 (T-072) are
merged; #50 (T-085) is closed and not merged. #70, #81 (T-105 to T-108)
and #71 are open: podos takes their work into `main`.
