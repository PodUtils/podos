# The unkernel patch series of podos

The series applies on `pithings/unkernel` at the commit of `../pin.env`.
`../build.sh source` applies it. Third-party patches keep their licence
(the Linux patches are GPL-2.0; the patches of upstream files keep the
licence of each file).

## patches/unkernel/ (on the upstream repository, `git am`)

| Patch | Origin | Licence | Reproducer |
| --- | --- | --- | --- |
| `0001-kw9p-mount-with-negtimeout-0.patch` | podos, for PodUtils/podvm#717 | GPL-2.0-or-later (the file's licence) | In a guest with a host directory on kw9p, run `ls /mnt/x` (absent), make `x` on the host, and run `ls /mnt/x` at once. Without the patch the guest reports no file for up to 1 s. |
| `0002-kernel-build.sh-merge-the-fragments-of-KW_EXTRA_FRAG.patch` | podos; the same hook as `0001-build-extra-frags.patch` of `johnhenry/unkernel-kernels` `vad23026` | GPL-2.0-or-later | `KW_EXTRA_FRAGS=$PWD/kernels/unkernel/fragments/podos.config kernel/build.sh kernel`; without the patch the kernel has no `-podos` in `uname -r`. |
| `0003-kwemu-ignore-the-top-byte-of-a-data-address-TBI0.patch` | `PycKamil/undroid` at `af35b0a`, `patches/unkernel/0001-kwemu-top-byte-ignore.patch`, rebased on the reverse map of the write TLB (asked in PodUtils/podvm#717) | MIT | A static aarch64 program that loads `x` through its address with the top byte set to 0x2a gets SIGSEGV without the patch and reads `x` with it. |
| `0004-alpine-a-fixed-time-in-the-apk-log-of-the-image.patch` | podos: the Alpine image of CI run 46837883647 and a local build of the same pins differed in `var/log/apk.log` (the time of the build-time `apk add`) only | GPL-2.0-or-later | Build the Alpine image twice (`kernel/build.sh distro alpine`), one minute apart, and compare `alpine.id`; without the patch the ids differ. |
| `0005-image.sh-build-the-erofs-images-with-one-compression.patch` | podos (T-011): the threaded compression of the patched `mkfs.erofs` (erofs-utils 1.9.4) crashes with SIGSEGV on a loaded host; one worker gives the same bytes | GPL-2.0-or-later | Run the two `mkfs.erofs` passes of `distro_erofs` on the kept `vendor/build/distro/alpine.tar` in four parallel loops of 25: 43 of 100 runs crash with four workers, none with `--workers=1`. |
| `0006-kernel-build.sh-build-lld-without-the-git-revision-i.patch` | podos (T-015): upstream applies its lld patches with `git am` (new commits with the build time), and `LLVM_APPEND_VC_REV` puts that commit in the lld version of the kernel banner | GPL-2.0-or-later | Build `unkernel.wasm` twice with a fresh `vendor/build/lld22` and compare: without the patch the banner strings `LLD 22.1.8 (... HASH)` differ (178 bytes between `kernels-20261202-656c3b3` and `podos-20261202-3faa81e`). |
| `0007-kernel-tools-env.sh-try-a-failed-empty-or-wrong-down.patch` | podos: `0009` and `0012` of the series on `f06079e9` in one patch. Release run 47254201053 failed when snapshot.debian.org answered a transient HTTP 404 for a pinned package list, and run 48118087158 when git.kernel.org answered with HTTP 200 and an empty body. `fetch_verified` now tries the whole download, and its checksum, 5 times | GPL-2.0-or-later | Source `fetch_verified` of `kernel/tools/env.sh` and call it with a URL that answers 404 (`https://snapshot.debian.org/archive/debian/20261116T000000Z/dists/trixie/NOPE`): with the patch it prints `try 1 of 5` to `try 5 of 5` and returns 1; without it, one 404 ends the build. Then serve a directory with an empty file by `python3 -m http.server` and call it with that URL and the SHA-256 of the real file: with the patch it prints `checksum mismatch` and tries again. Drop the patch when upstream retries both. |
| `0008-kwtty-keep-the-session-server-from-the-out-of-memory-killer.patch` | podos, a full tmpfs on a guest of 256 MiB made the kernel kill `kwtty`, and the host lost each session | GPL-2.0-or-later | In a session, `cat /proc/$(pgrep -o kwtty)/oom_score_adj` prints -1000 and `cat /proc/self/oom_score_adj` prints 0; without the patch both print 0 . |
| `0009-kwemu-packs-of-guest-code-translated-ahead-of-time.patch` | podos, for the pack compiler `aot/` of `PodUtils/bunix` | GPL-2.0-or-later | `strings -n 20 unkernel.wasm \| grep kwpack=` prints the layout that a pack needs; without the patch nothing. `KWEMU_PACK=0 kernel/build.sh kernel` leaves the option out. |
| `0010-js-core-the-host-side-of-packs.patch` | podos | 0BSD (`js/core/pack.ts`), the licence of each other file | Boot with `createKernel({ packs: { packs: [module] } })`: `stats().packs.active` is 1. With `cpus: 2` it is 0, the error code is `abi`, and the guest runs as without the pack. |
| `0011-base-initramfs-more-than-one-read-only-layer-under-the-root.patch` | podos: features of a system as files that a host attaches (each erofs with the label `kwlayer-NN`), and no installation in the guest. 0009 and 0010 are for the packs of kwemu | GPL-2.0-or-later | Attach two erofs images with the labels `kwlayer-10` and `kwlayer-20`: their files are in the root, and those of 20 hide those of 10. Start the same disk without one of them: safe mode, and the changes of the user stay |
| `0012-base-initramfs-swap-on-zram-also-for-a-guest-with-much-memory.patch` | podos: a guest with 4 GiB or more had no swap with `kw.zram=50%` | GPL-2.0-or-later | Boot `unkernel64.wasm` with 6144 MiB and `kw.zram=50%`: `/proc/swaps` has three devices; without the patch none, and `/run/kw-overlay.msg` says "cannot swap on /dev/zram0" |
| `0013-mktree.py-keep-the-extended-attributes-of-the-files.patch` | podos: an image with a list of boot files lost the file capabilities, so `podman` of Arch could not map the ids of a user | GPL-2.0-or-later | `images/web/kwroot.sh build` compares each file with attributes in the root with the image, and stops when one has none |
| `0014-js-core-a-snapshot-with-no-copy-of-the-memory.patch` | podos, taken from `PodUtils/bunix` | GPL-2.0-or-later | `smoke/sdk.mjs`: a snapshot with `inPlace`, then a restore with `load` |
| `0015-js-the-screen-in-a-snapshot-and-small-steps-of-the-wheel.patch` | podos, taken from `PodUtils/bunix` at `81d4437` (branch `try/desktop-next`; `main` has it without the wheel) | GPL-2.0-or-later | `smoke/sdk.mjs`: four quarters of a click give 120 small steps and one click. The screen in a snapshot needs a desktop: the tests of `PodUtils/bunix` have it |
| `0016-js-core-a-hold-that-wakes.patch` | podos, taken from `PodUtils/bunix` | GPL-2.0-or-later | `smoke/sdk.mjs`: a line of input calls `onHeldIrq`, and the clock of the guest does not jump after `continue-still` |
| `0017-base-the-link-takes-the-MTU-of-the-lease.patch` | podos, taken from `PodUtils/bunix` | GPL-2.0-or-later | Boot with `net: { kind: "net", mtu: 1380 }`: `/sys/class/net/eth0/mtu` is 1380; without the patch 1500 (`smoke/sdk.mjs`) |
| `0018-js-one-line-for-a-kernel-of-another-SDK.patch` | podos | GPL-2.0-or-later, `js/core/host-abi.ts` 0BSD | Start a bundle whose section `unkernel.hostabi` has another number, or that imports an unknown function: `createKernel()` ends with one line that says so (`smoke/sdk.mjs`) |
| `0019-kwemu-packs-only-on-a-host-that-has-them.patch` | podos | GPL-2.0-or-later | Boot the bundle with the `js/` of upstream at the pin: it runs. Without the patch the kernel calls a function that this host does not have, and ends (`smoke/sdk.mjs`) |
| `0020-base-busybox-static-r35.patch` | podos (T-093): the mirror of Alpine deleted r32 | GPL-2.0-or-later | `curl -I` of the URL of r32 in `guest/base/pins.sh` answers 404. r33 to r35 are security fixes of busybox 1.37.0 |
| `0021-kernel-tools-env.sh-KW_FETCH_LOG-names-each-file-of-a-build.patch` | podos (T-093) | GPL-2.0-or-later | After a build, `build.sh listed` compares the log with `../sources.list`. Without the patch there is no log |
| `0022-kwemu-say-where-the-caches-of-a-CPU-start.patch` | podos, by the owner of the CPUs in `PodUtils/bunix`: for `linux/0017` | GPL-2.0-or-later | `linux/0017` does not link without it |

The release has the SDK that fits the kernel: `unkernel-sdk.tar.gz` holds the
sources of `js/` with the patches above. Node 24.20 or later runs them as they
are (`import "./unkernel-sdk/js/node.ts"`, outside of `node_modules`).

Move the SDK together with the kernel: a start of a wrong pair is refused with one
line. Raise `HOST_ABI` in `0018` when an
import or a structure that both sides read changes.

A kernel that is built with `KWEMU_PACK=1` (the default of patch 0009) imports
three `kw_host_pack_*` functions. It calls them only on a host that says that
it has them, so it also runs on the SDK of upstream at the pin, with no packs.
Without a pack such a kernel is not slower: a boot to `running` took 4,298 ms
against 4,302 ms (6 pairs in turns, 2026-12-23).

Dropped with the pin `0f20c071`:

| Patch of the series on `f06079e9` | Why |
| --- | --- |
| `0007` (cache sizes of kwemu as build options) and `0008` (`kw.cache=build` at boot) | upstream has its own `kw.cache=MiB` (`cdfbc80`, `d5947d1`, `f14505e`): the caches start at 9 MiB per CPU and grow to 24 MiB when the guest compiles much code, and until then the guest uses the 15 MiB. `0008` took 18 MiB per CPU at boot. With 256 MiB, `MemAvailable` in the base shell is 236,324 KiB with the default, 236,596 KiB with `kw.cache=9`. The word `build` is gone: `kw.cache=` takes a size from 9 to 24, and any other value gives one line and the default. A runner of builds needs no option: the numbers are below. |
| `0010` (another URL for xwayland-satellite) | upstream pins a build that answers |
| `0011` (busybox-static r32) | upstream pins r32 with the same SHA-256 |

A build load on the kernels (runs of 2026-12-24 on two runners of GitHub, one
CPU, 1 GiB, the same Debian image; seconds, the first runner / the second):

| Kernel | xz 5.8.4 `configure` | `make` | 10 times `gcc -c` of an empty file | 200 times `sh -c` |
| --- | ---: | ---: | ---: | ---: |
| `podos-20261216-ad0aa94` | 67.0 / 60.9 | 323.6 / 296.2 | 1.56 / 1.39 | 0.35 / 0.28 |
| the same with `kw.cache=build` (0007 and 0008) | 67.4 / 55.2 | 314.1 / 263.3 | 1.67 / 1.32 | 0.37 / 0.28 |
| this series | 38.3 / 31.8 | 204.1 / 170.3 | 0.91 / 0.80 | 0.21 / 0.17 |
| this series with a port of 0008: 24 MiB from the start | 36.6 / 31.1 | 206.1 / 168.3 | 0.92 / 0.78 | 0.22 / 0.17 |

`configure` and `make` together take 36% less time than with `kw.cache=build`
before. Caches with their full size from the start change the sum by less than
2%, so the port is not in the series.

## patches/linux/ (added to upstream's Linux series)

| Patch | Origin | Licence | Reproducer |
| --- | --- | --- | --- |
| `0001-kconfig-allow-CPUSETS-on-uniprocessor-kernels.patch` | `johnhenry/unkernel-kernels` `vad23026` (from `gregbell/linux-wasm-unk8s` commit 44faf65f), rebased | GPL-2.0 | Build the UP kernel with `CONFIG_CPUSETS=y`; without the patch `check_config` reports that `.config` lacks it. |
| `0002-cpuset-define-the-UP-no-op-dl_rebuild_rd_accounting.patch` | `johnhenry/unkernel-kernels` `vad23026` (half of `gregbell/linux-wasm-unk8s` commit e0b28909), rebased | GPL-2.0 | With 0001 and without 0002, `dl_rebuild_rd_accounting` is an import of the kernel module (the import list of `wasm-objdump -x vmlinux`). |
| `0003-wasm-poll-the-timer-tick-once-per-32-calls-of-cond_resched.patch` | `johnhenry/unkernel-kernels` `vad23026-poll32`, which supersedes `vad23026` for the OOM-reclaim case, rebased (upstream still polls once per 128 calls) | GPL-2.0 | `docs/oom-hang-repro.mjs` of `johnhenry/unkernel-kernels` (a 256 MiB guest near its memory limit): 3 of 128 attempts unhealthy with 128 polls, 0 of 180 with 32. |
| `0004-wasm-select-HAVE_EFFICIENT_UNALIGNED_ACCESS.patch` | the `HAVE_EFFICIENT_UNALIGNED_ACCESS` part of `PycKamil/undroid` at `af35b0a`, `patches/kernel/0003-wasm-compat-mmap-entropy-and-efficient-unaligned-acc.patch` (asked in PodUtils/podvm#717); the mmap compat entropy part is left out | GPL-2.0-only | `grep CONFIG_HAVE_EFFICIENT_UNALIGNED_ACCESS=y` in the kernel `.config`; the A/B read time of an erofs image is in T-007. |
| `0005-signal-wasm-let-a-stopped-task-leave-its-group-stop-for-a-park-cycle.patch` | podos, a program that is stopped with Ctrl-Z blocked each snapshot | GPL-2.0-only | In a session, `sleep 100 & kill -STOP $!; echo 1 >/proc/kwpark; sleep 3; cat /proc/kwpark`: with the patch `result 0`; without it `result -16` and the blocker is `sleep`. |
| `0006-random-let-root-replace-the-boot-id.patch` | podos: two copies of one snapshot had the same boot id, and a container in each of them showed it in spite of a bind mount | GPL-2.0 | As root in a guest: `cat /proc/sys/kernel/random/boot_id`, `echo new >/proc/sys/kernel/random/boot_id`, `cat` again: another id; `unshare --mount --pid --fork --mount-proc cat /proc/sys/kernel/random/boot_id` gives the same new id |
| `0007-ovl-start-the-write-of-a-file-that-replaces-a-lower-one.patch` | podos: `/etc/bash.bashrc` was empty after a kill in the middle of an upgrade on an overlay root | GPL-2.0 | On an overlay with ext4 as the upper layer: `cp /etc/services /etc/s && mv /etc/s /etc/services`, wait 8 s, kill the machine: after the next boot the file has its data (`images/web/system/checks/general/g2-disk.mjs`) |
| `0008-kwnet-take-a-new-address-while-the-link-is-up.patch` | podos: a copy of a stored machine lost its routes for 1 s when it got its own address | GPL-2.0 | As root in a guest: `ip link set dev eth0 address 02:00:00:00:00:01` ends with 0 while the link is up, and `ip route` still has the default route |
| `0009-9p-close-of-a-written-file-tells-if-the-server-kept-it.patch` | podos, for the folders of the PC in `PodUtils/bunix`: `mv` to a full drive removed the source, because the host finds out only at the end of the file | GPL-2.0 | A 9p host whose fsync answers ENOSPC: `cp a /mnt/b` ends with 1 and "No space left on device", `mv a /mnt/b` keeps `a`, and `(exec 5>/mnt/log; for i in 1 2 3; do sh -c 'echo x >&5'; done)` sends one Tfsync |
| `0010-park-wasm-drop-the-caches-before-the-wait-for-the-work.patch` | podos: a save of the machine failed after 2 s with `kworker/0:1:D did not park` | GPL-2.0 | In Chromium, with a second machine beside it: a cold boot, the work of the day, `guest suspend`, a snapshot. 4 of 23 failed without the patch |
| `0011-park-wasm-a-claimed-CPU-sleeps-until-it-gets-a-kick.patch` | podos, found by the owner of the CPUs in `PodUtils/bunix`: a machine with several CPUs that a page keeps parked took about a fifth of a core | GPL-2.0 | Eight CPUs, a snapshot that the host holds open for 5 s: each worker thread wakes about 4000 times without the patch, some 20 times with it |
| `0012-kwinput-small-steps-of-the-wheel.patch` | podos, for the desktop of `PodUtils/bunix`: a touchpad moves by parts of a click, and the tablet took only whole ones | GPL-2.0 | In the guest `evtest /dev/input/event2` lists REL_WHEEL_HI_RES and REL_HWHEEL_HI_RES; one click of the host in four parts gives one REL_WHEEL and 120 small steps, also after a save and a return. The open mask has bit 8 for a host that can send them |
| `0013-sched-wasm-a-sleeper-that-is-still-queued-does-not-make-a-CPU-busy.patch` | podos, by the owner of the CPUs in `PodUtils/bunix`: with 2 or 4 CPUs nearly each program that a shell starts moved to another CPU, and each such start cost more than with one CPU | GPL-2.0 | 200 starts of `/bin/true` from a shell with 2 or 4 CPUs: `/proc/kwmove` counts about one move for each start without the patch, and nearly none with it. Measured in run 51686821752 (`../OPTIONS.md`): 200 starts take 16 % less time with 2 CPUs and 25 % less with 4. The kernel for one CPU does not compile it |
| `0014-park-wasm-let-a-vfork-child-and-its-parent-park.patch` | podos (T-130): a child of `vfork()` that stopped before its exec blocked each snapshot | GPL-2.0-only | `smoke/park.mjs`, the tests "a stopped vfork child": without the patch `errno 16, park[N]:T did not park` or its parent |
| `0015-ptrace-wasm-a-task-that-a-tracer-holds-does-not-block-a-snapshot.patch` | podos (T-130): `gdb` at a breakpoint and `strace` blocked each snapshot | GPL-2.0-only | `smoke/park.mjs`, the tests "programs that a tracer holds": nine kinds of stop. A stop at an event: `0018` |
| `0016-park-wasm-wait-longer-while-the-host-has-a-disk-request.patch` | podos (T-130): a write or a flush that takes the host more than 2 s ended a snapshot | GPL-2.0-only | `smoke/park.mjs`, the last test: a write of 5 s; without the patch the snapshot ends after 2 s with the name of the task. A refusal can take 51 s: three waits of 15 s, each with the 2 s of `0020` |
| `0017-park-wasm-a-snapshot-leaves-out-the-code-caches.patch` | podos, by the owner of the CPUs in `PodUtils/bunix`: a closing page has about 1 s for its save, and 8 MiB for each CPU were compiled code that a restore makes anew | GPL-2.0-only | The line `suspend, snapshot` of the check g4: 85 MiB in place of 92 with one CPU, 125 in place of 150 with four (two runs of GitHub, 2026-12-24). `images/web/system/checks/systemd/22-grown.mjs`: 148 MiB in place of 182, and each program goes on after five returns |
| `0018-ptrace-wasm-a-task-at-an-event-stop-does-not-block-a-snapshot.patch` | podos (T-185): a program that its tracer holds at an event of fork, vfork, clone, exec, exit or a seccomp filter (`catch fork` of gdb, a sandbox) blocked each snapshot | GPL-2.0-only | `smoke/park.mjs`, the tests "programs at an event of their tracer": without the patch `errno 16, park[N]:t did not park` |
| `0019-park-wasm-the-programs-that-wait-for-a-FUSE-daemon-park-first.patch` | podos (T-185): a program that reads a file of a FUSE daemon (sshfs, rclone) blocked a snapshot, because the daemon parked before its answer | GPL-2.0-only | `smoke/park.mjs`, the tests "a program that waits for a FUSE daemon": without the patch `errno 16, park[N]:D did not park` |
| `0020-park-wasm-a-task-has-its-time-to-park-after-its-disk-request.patch` | podos (T-301): the phase of a cycle ended in the moment when a slow disk request ended, before the task could park | GPL-2.0-only | `smoke/park.mjs`, the last test, on a host with more load than CPUs: without the patch `dd[N]:R did not park after 4829 ms` in 5 of 10 rounds |

## fragments/podos.config

What a container host and a distribution with systemd need and upstream's
one-CPU kernel lacks: cgroup v2 controllers (memory, cpu with `cpu.max`,
cpuset, io with limits), `bpf(2)` with cgroup programs, keyrings, IPv6,
`fq_codel`, HID, the zswap shrinker, and the netfilter options of Docker,
podman, ufw and kube-proxy. The base is the `net.config` and
`netfilter.config` fragments of `johnhenry/unkernel-kernels` `vad23026`.
`LOCALVERSION` is `-podos`. The SMP kernel (`kw_smp.config`) gets the same
fragment. `../OPTIONS.md` has the size and the memory of each group, and the
options that were measured and left out.

## A patch from podvm

podvm sends each kwemu (JIT) patch through PodUtils/podvm#717 or a COORD
issue of podos, with its measurement. Add it to `patches/unkernel/` with
the next number, add its row here, and rebuild.

## Drop rule

Drop a patch only when a newer upstream commit passes its reproducer
(the vendoring ruling, `docs/decisions.md`).

## The files that a build downloads

`../sources.list` has each file and commit that the build takes, and podos keeps a
copy of each in a release (`../../kept/unkernel.list`, `../../kept.sh`). `build.sh fetch` gets
all of them before it builds anything. A source that gives no answer or other bytes
is no fault: the copy takes its place, with the same checksum.

After a change of a pin: change the line in `sources.list` and dispatch `locks.yml`
with the set `unkernel`. Its artifact `locks-unkernel` is a patch for that list.
A build that takes a file with no line ends with a fault, and its artifact
`unkernel-downloads` has the line. `docs/maintenance.md` has the rules.
