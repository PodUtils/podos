# kernels/

The kernel targets of podos. Each target builds from a pinned tree with a
pinned toolchain (`toolchain.env`: LLVM 22.1.8, Zig 0.16.0, Node 24.22.3,
each with its SHA-256).

| Target | Tree | Output | Use |
| --- | --- | --- | --- |
| `unkernel` | `pithings/unkernel` (pin in `unkernel/pin.env`) plus `unkernel/patches/` | `unkernel.wasm`, `alpine.erofs`, `debian.erofs`, `distros.json` | podvm `unkernel` rung: Linux 7.3 on wasm64 with the kwemu aarch64 CPU |
| `pvm-guest` | Linux 7.4 plus `linux/patches/pvm-74/` (PVM of `kholia/linux` `pvm-730`, merged by podos; `0001` to `0053`) and `linux/patches/linux-7.4/0007`, `0044`, `0112`, `0113`, `0165`, `0190` and `0200` | `vmlinux`, `bzImage` | podvm `machine` tier under PVM, KVM and TCG; Firecracker, Cloud Hypervisor, QEMU with qboot |
| `tcg-arm64` | Linux 7.4 (kernel.org) plus `linux/patches/linux-7.4/0044`, `0112`, `0113`, `0165`, `0190` and `0200` | `Image` | QEMU `virt` under TCG |
| `tcg-riscv64` | Linux 7.4 plus `0044`, `0090`, `0112`, `0113`, `0165`, `0190` and `0200` | `Image` | QEMU `virt` under TCG |
| `tcg-loongarch64` | Linux 7.4 plus `linux/patches/linux-7.4/0001`, `0006`, `0044`, `0112`, `0113`, `0165`, `0190` and `0200` | `vmlinux` | QEMU `virt` under TCG |
| `tcg-ppc64le` | Linux 7.4 plus `0044`, `0112`, `0113`, `0165`, `0190` and `0200` | `vmlinux` | QEMU `pseries` under TCG |
| `tcg-s390x` | Linux 7.4 plus `0044`, `0112`, `0113`, `0165`, `0190` and `0200` | `bzImage` | QEMU `s390-ccw-virtio` under TCG |
| `native-x86_64`, `native-arm64` | Linux 7.4 plus `0003`, `0007` (x86_64) or `0009` (arm64), `0008`, `0044`, `0112`, `0113`, `0165`, `0190` and `0200` | `linux-image-*.deb`, `linux-headers-*.deb`, `bzImage` or `Image` | a host kernel package with the built-in tuning; it also boots directly as a guest of podvm's machine tier |
| `uml-smp` | Linux 7.4 plus `linux/patches/linux-7.4/0002`, `0005`, `0011` to `0024`, `0027` to `0037`, `0039`, `0040`, `0042` to `0044`, `0046` to `0057`, `0059` to `0071`, `0073` to `0078`, `0080` to `0086`, `0100` to `0103`, `0110` to `0112`, `0120` to `0123`, `0125` to `0135`, `0140`, `0142`, `0143`, `0150`, `0151`, `0160` to `0165`, `0170` to `0175`, `0180` to `0183`, `0186`, `0187` and `0200` | `linux` (static, the same sysroot) | podvm `uml` rung. SMP in seccomp mode (`seccomp=on`), trusted images only. Ptrace mode (`seccomp=never`), one CPU, untrusted images inside an outer sandbox |
| `uml-inproc` | Linux 7.4 plus those patches of `uml-smp` that are not for stubs (`linux/targets/uml-inproc.env`), `0113` and the series `linux/patches/linux-7.4/inproc/` | `linux` (static, the same sysroot) | a VM with no `/dev/kvm` and no privilege (`vm/README.md`): the guest kernel runs in the process of each guest program. First released in `vm-20261218-b15ffec` (version 9 of its series); version 10 in `vm-20261218-b1258e1` (T-095) |
| `uml-smp-bbr3` | `uml-smp` plus the 13 BBRv3 patches of `google/bbr` branch `bbr-v3-2026-09-16-01` (`linux/patches/linux-7.4/bbr3/`, each with an origin header; `0009` ported to the context of 7.4) | `linux` (static, the same sysroot) | an opt-in variant for podvm to measure: `bbr3` beside the default `bbr` (BBR v1); a guest selects it with `sysctl net.ipv4.tcp_congestion_control=bbr3`; trusted images only |
| `pvm-host` | Linux 7.4 plus `linux/patches/pvm-74/` (`0001` to `0053`) and `linux/patches/linux-7.4/0003`, `0007`, `0008`, `0044`, `0165` and `0200` | `linux-image-*.deb`, `linux-headers-*.deb`, `bzImage` | a host kernel whose `kvm_pvm` gives `/dev/kvm` without VMX or SVM; read `linux/PVM-SECURITY.md` first |

## Build

```sh
kernels/linux/build.sh TARGET          # source, config, kernel, boot, dist
kernels/unkernel/build.sh              # toolchain, source, kernel, smoke, dist
kernels/lkl/build.sh                   # toolchain, source, library, smoke, dist
kernels/release-assets.sh IN OUT       # one directory of release assets
```

`.github/workflows/kernels.yml` runs the same scripts on GitHub-hosted
runners (`workflow_dispatch`; inputs `targets`, `unkernel`, `lkl`, and
`release`, which publishes a kernel-only release with `SHA256SUMS`, its
keyless cosign signature `SHA256SUMS.sigstore.json` and build provenance).
`.github/workflows/release.yml` builds the kernels, the images and the
hypervisors from one commit and publishes the full release.

Host packages (Debian or Ubuntu): `flex bison bc m4 cmake ninja-build cpio
e2fsprogs libssl-dev libelf-dev autoconf automake libtool pkg-config
liblz4-dev libzstd-dev uuid-dev zlib1g-dev zstd dpkg-dev debhelper rsync kmod
libdw-dev`. `build.sh` builds the pinned `pahole` (`toolchain.env`) with
`cmake` and `libdw-dev`; it writes the BTF of each Linux target.
The host programs of a `linux-headers` package (objtool, modpost and the
others) are static musl programs for the target, not programs of the
build host: kernel patch `0008` rebuilds them with the pinned clang, the
musl sysroot and static zlib and libelf (`ensure_host_sysroot` in
`lib.sh`). The build maps each path of the build host (the kernel trees,
the tools directory and the build directory of zlib and libelf) to a
fixed name. Thus two hosts give the same headers package.
The boot check needs no QEMU of the host: `linux/boot/qemu.sh` fetches the
static QEMU of a podos release (`hypervisors/qemu/`) for the host, amd64 or
arm64, by the pins of `linux/boot/qemu.env` (each SHA-256 is checked).
To move to the QEMU of a newer release, copy its tag and the sums of its
signed `SHA256SUMS` into `qemu.env`.

## Checks of each Linux target

1. `config`: each option of a podos fragment (`linux/fragments/`) must be
   in the final `.config` as written. Kconfig drops an option whose
   dependencies are not met without a word; the check stops the build with
   exit code 3. Then `linux/check-builtin.sh` checks the rules of
   `linux/builtin.list` (exit code 3): the guest drivers of podvm (9p,
   virtiofs, overlay, fuse, vsock with virtio, erofs with its decoders,
   ext4, virtio-blk, virtio-net, virtio-console) `=y` on `native-*`,
   `pvm-guest` and `tcg-*`; `IKCONFIG_PROC=y` on these and `pvm-host`;
   the VPS boot drivers (e1000, e1000e, ahci, sd_mod, nvme; ata_piix on
   x86) `=y` on `native-*` and `pvm-host`; overlay, fuse, vsock, virtiofs
   and erofs `=y` on `pvm-host`; zswap with zstd, and `bbr` with `fq` by
   default on each target. A rule also holds where a base config, not a
   fragment, sets the option. `scripts/check.sh kernel` checks the same
   rules against the fragments on each push, and fails when a file but
   Markdown sets `zswap.zpool` or `ipv6.disable` on a command line.
2. `boot`: QEMU boots the image under TCG with a static `/init`
   (`linux/boot/init.c`). It checks the file systems (9p, ext4, overlay,
   squashfs, erofs, tmpfs, fuse, cgroup2) and the virtio drivers (blk, net,
   9p, console, vsock) and the built-in tuning (zswap on with zstd, BBR,
   fq, THP `madvise`, MGLRU), the `cpu` and (on SMP) `cpuset` controllers of
   the cgroup v2 root, and `/proc/config.gz`. The initramfs holds
   no module, and `/proc/modules` must be empty: each file system and
   driver that `/init` finds is built in. `linux/boot/feat.c` checks what
   container tools need: `userfaultfd()` resolves a fault of a second
   thread, also in a region of huge pages (T-083), `nf_tables` offers 20
   matches and targets of xtables for IPv4 and for IPv6 (T-097), a JITed
   BPF program calls a helper, and
   `inotify`, `kcmp`, `/dev/loop-control`, `binfmt_misc` and timers of 1 ns
   work. `linux/boot/nat.c` makes a masquerade and a redirect rule for IPv4
   and for IPv6, and a connection goes through the redirect (T-097).
   `linux/boot/segbase.c` compares `arch_prctl()` for `%fs` and `%gs` with
   the answers of an x86 kernel (T-193). A second virtio disk is a swap device for `swapthp` (T-081). Then
   `/init` prints `PODOS-BOOT-OK` and powers off. A failed check prints the
   whole console. A
   UML target runs as a process with a list of its own (`/checks`: no
   virtio, THP `always`) and moves packets on two transports: `vec0` on `bess`
   and `vec1` on `tap` must each get an ICMP echo reply (below). For
   `pvm-host` it loads `kvm-pvm.ko` and its dependencies and checks that
   `/dev/kvm` appears; then `linux/boot/pvm-nested.sh` boots `pvm-guest` under it
   in `kernels.yml`. For `tcg-loongarch64`, QEMU adds a
   `virtio-rng-pci` device, and `/init` must find a virtio device in
   `/sys/bus/pci/devices` (the PCI bus of the device tree). A UML target must also print its user-space mode
   in the kernel log (below). A UML target also runs the `vdso` check and
   the bench of `linux/boot/bench.c` (below). A failure stops the build
   with exit code 4.

## UML on a locked-down host

For a non-destructive copy of one running machine’s disk, see the
[host-side UML COW copy procedure](checkpoint/README.md).

`HOSTS.md` lists what the hosts refuse, what a kernel does then, its exit codes,
and `KERNEL --check-host`. The table below is about directories and words.

A UML kernel is a host process. These five conditions of the host must
hold. Each one failed a boot on a Google Colab CPU runtime (a Docker
container with no KVM, no `CAP_NET_ADMIN`, `/dev/shm` mounted `noexec`).

| # | Requirement | Symptom | Remedy |
| --- | --- | --- | --- |
| 1 | `TMPDIR` allows exec | `Checking PROT_EXEC mmap in /dev/shm/... Operation not permitted` | Since patch `0131` the kernel takes a memfd when each tmpfs has `noexec`. With an older kernel, set `TMPDIR` to a directory on a file system without `noexec`, such as a tmpfs mounted without `noexec`. |
| 2 | `HOME` or `uml_dir=` is writable | `Failed to mkdir '/root/.uml/': Permission denied`, then `Kernel panic - not syncing: Segfault with no mm` | Set `HOME`, or pass `uml_dir=DIR` with a writable `DIR`. |
| 3 | The working directory is enterable | `absolutize : Can't cd to '/root' - errno = 13`, then `Failed to open 'COW', errno = 22` | `ubd0=COW,BACKING` resolves `BACKING` against the working directory. Run the kernel from a directory that the process can enter, or give absolute paths. |
| 4 | hostfs takes `-o hostfs=PATH` | `hostfs: Unknown parameter` | On 7.3 and later (the new mount API) write `mount -t hostfs -o hostfs=PATH none DIR`, not `-o PATH`. `PATH` is below the `hostfs=` of the kernel command line. |
| 5 | The kernel process calls `setsid()` | A supervisor that kills its session misses the kernel and its stubs, and the machine keeps running | Give the kernel `umid=NAME` and find its processes by that name, then stop them. |

### UML management console utilities

Use the [static-pkgs UML utilities release](https://github.com/PodUtils/static-pkgs/releases/tag/uml-utilities-20070815).
It supplies `uml_mconsole`, `uml_moo` and `uml_mkcow`; podos does not ship a
second copy. Verify the release sums and Sigstore bundle before using
the archive for your host architecture.

For a read-only connectivity check, run the following in the same
network namespace as the UML process. The server has a filesystem socket;
the client uses a Unix datagram reply address. Seeing the server path is
not enough when the network namespaces differ.

```sh
dir="$HOME/.uml/$UMID"
pid=$(cat "$dir/pid") || exit 1
test "/proc/$pid/ns/net" -ef /proc/self/ns/net || {
	echo 'mconsole: run in the network namespace of this UML process' >&2; exit 1;
}
test -S "$dir/mconsole" || exit 1
timeout --kill-after=1s 4s uml_mconsole "$dir/mconsole" version
```

A timeout is not a successful response. Check the UML startup log for
management-console initialization, the server path, Unix datagram
support and the client's network namespace. Do not infer filesystem or
checkpoint consistency from `version`, a pause or an in-guest freeze.
The standalone-data-disk test is in
[the image guide](../images/README.md#a-separate-data-disk-for-an-agent-box-uml-guest).

### The memory file of a UML kernel

UML keeps the memory of the guest (`mem=`) in a `MAP_SHARED` file. Put
this file on a tmpfs. On a disk the host writes back the dirty pages of
the guest memory, and the host `vm.dirty_ratio` applies to it. Measured
on 2026-12-09 on a cloud container (host kernel 6.18, `/tmp` on ext4),
`agent-box` under `uml-smp-linux` of `podos-20261209-fdc1262`: in one
boot with `TMPDIR` on ext4, `docker.service` did not finish its start in
240 s; with `TMPDIR=/dev/shm` it started 5 s after the kernel start.
Later boots with the file on ext4 started it in 5 s (T-063). These boots were
judged by the console, and on a busy host systemd prints no line for a unit that
starts after the login prompt: ask `systemctl is-active` (T-075).

Patch `0034` (each UML target) chooses the directory of the file:

1. `uml_tmpdir=DIR` on the command line: `DIR`, a tmpfs or not.
2. The first of `TMPDIR`, `TMP` and `TEMP` that is set, when it is a
   tmpfs that is not mounted `noexec` and has free space for `mem=`. A
   `huge=always` tmpfs (below) goes here.
3. `/dev/shm`, then `/tmp`: the first that is a tmpfs, is not mounted
   `noexec` and has free space for `mem=`. When step 2 found another
   directory, the kernel log says `the memory file goes to /dev/shm (tmpfs)`.
4. Else a memfd, which needs no directory (patch `0065`): `The memory file is a
   memfd`.
5. On a host with no `memfd_create()`: the directory of step 2, or `/tmp`, with
   the line `Warning: tempdir DIR is not on tmpfs`, when it has room for `mem=`.
   Then give the guest a tmpfs: for example `mount -t tmpfs -o size=SIZE tmpfs
   DIR` as root, with SIZE at least `mem=`, and `TMPDIR=DIR`.

The boot check runs each UML target with `TMPDIR` on a directory of the
work directory. When that is not a tmpfs, it requires the line of step 3
(or of step 4 when the host has no usable tmpfs).

The host gets the memory of free guest pages back (patch `0040`, each
UML target, T-069). The kernel reports free blocks of 2 MiB and more
(`page_reporting`, about 2 s after a large free) and punches them out
of the memory file (`fallocate(FALLOC_FL_PUNCH_HOLE)`). Thus the
allocated size of the file follows the memory that the guest uses, not
the most memory that it used once. A guest page that the kernel uses
again gets a new zero page of the file. The kernel log says `UML: free
page reporting: on, free blocks of 2048 KiB and more go back to the
host`. `uml_free_report=0` turns it off. The guest kernel parameter
`page_reporting.page_reporting_order=N` changes the smallest block
(order N, 4 KiB << N). The `freerep` step of the boot check frees 256
MiB in the guest and requires that the file shrinks by at least 192
MiB. Measured on a host of 4 vCPUs (`uml-smp`, `/dev/shm`): the file
went from 341 MiB to 97 MiB 0.6 s after the free; without the patch it
stayed at 332 MiB. The cost: a guest that uses a reported block again
gets new host pages. To touch 256 MiB again after the free took 118 to
147 ms, and 79 to 89 ms with `uml_free_report=0`. The bench of the boot
check did not change beyond its spread.

The numbers below that name `uml` are of the target with one CPU and ptrace mode that
`uml-smp` with `seccomp=never` has replaced (T-160). Against it that mode needs, in
instructions of the host with all its processes: 25 % less for a system call, 5 % less for
a `fork()`, 3 % less for fork and exec, and 4 % less with `vfork()` (QEMU `-icount`,
2026-12-25). New memory is written in a third of the time.

Measured by a user on one host (a Google Colab CPU runtime, a Docker
container on a Container-Optimized OS VM, no KVM) on 2026-12-08, with
`podos-20261208-766fa28`. podos did not measure these numbers. They show
the cost of the two modes (T-055 holds the plan to measure them on a fleet
machine).

| Measure | ptrace (`uml`) | seccomp (`uml-smp`, `ncpus=4`) | Native |
| --- | --- | --- | --- |
| 1,000 fork+exec | 26 s | 5.4 s | 0.85 s |
| Boot to systemd | about 80 s | 7.3 s | not applicable |
| awk loop, 30M iterations | not measured | 1,095 ms (72% of native) | 790 ms |
| `sha256sum` of 512 MiB | not measured | 341 MB/s | 1,091 MB/s |

Measured by podos on a cloud container (4 CPUs, Intel Xeon Processor
@ 2.10GHz, no KVM), release `podos-20261209-ab843ee`, 2026-12-09. Each
value is the median of 3 runs. The guest is `agent-box-amd64.ext4` (COW
overlay, `mem=1G`, `init=/bin/sh`, commands through the console, wall time
measured by the host). The native column runs the same commands in the
host shell (dash).

| Measure | ptrace (`uml`, one CPU) | seccomp (`uml-smp-linux`, `seccomp=on ncpus=4`) | Native |
| --- | --- | --- | --- |
| 1,000 fork+exec of `/bin/true` | 7.32 s | 5.10 s | 1.17 s |
| Boot to `graphical.target` (docker and containerd masked) | 12.9 s | 4.5 s | not applicable |
| awk loop, 30M iterations | 0.69 s (107% of native) | 0.74 s (100% of native) | 0.74 s |
| `sha256sum` of 512 MiB from `/dev/zero` | 9.95 s, 54 MB/s | 8.5 s, 63 MB/s | 0.52 s, 1,027 MB/s |

`openssl speed -seconds 1 sha256` (no `-elapsed`, OpenSSL 3.0.13) under
`uml-smp-linux` in seccomp mode, median of 3 runs: 106.2 MB/s at 16 bytes
and 1,577 MB/s at 16 KiB (native: 139.8 and 1,647 MB/s). All rates are
finite, which proves patch `0012` on the release kernel.

Notes on these numbers: CPU-bound user code runs at host speed in both
modes; the cost is in system calls and process creation (fork+exec,
pipes). The boot time of the full image is not reached on this host:
`docker.service` does not finish its start in 15 minutes (ptrace) or in 2
minutes (seccomp), so the table masks `docker.service`, `docker.socket`
and `containerd.service`. That was judged by the console, which can miss the line
(T-075); it is not measured again. Another job can share this host; its load
changes timing by a few percent.

User time: guest user code runs in a stub process, and the UML kernel of
`podos-20261208-766fa28` and before counts each timer tick as system time.
On these kernels `times()` and `getrusage()` give a user time of zero, and
`openssl speed` divides by it and prints `inf` for each block size. Use
`openssl speed -elapsed` (wall-clock time) there. Patch
`linux-7.4/0012` counts a tick that comes while the kernel waits for the
stub as user time, in both modes; with it `openssl speed` prints finite
rates without `-elapsed`. Wall-clock measures, `date +%s%N`,
`CLOCK_MONOTONIC` and `CLOCK_PROCESS_CPUTIME_ID` are correct on each
release. The boot check (`cpu 300` in `linux/boot/check.sh`) fails when a
busy process gets less than half of its CPU time as user time.

## The speed of a UML kernel, and its stop

The boot check of each UML target (`linux/boot/check.sh`) runs three more
checks (`linux/boot/bench.c`, `linux/boot/init.c`):

* `vdso`: `clock_gettime()` of REALTIME, MONOTONIC, BOOTTIME,
  MONOTONIC_RAW, REALTIME_COARSE and MONOTONIC_COARSE through the vDSO
  brackets the system call; MONOTONIC from the vDSO does not step back
  over up to 1,000,000 reads (2 s at most); a sleep of 0.5 s measures the
  same through both. At each end, two system calls bracket one vDSO read.
  The check uses the narrowest of three samples at each end. It fails if
  the samples cannot prove both 0.5 s elapsed and agreement within 1 ms.
  `linux/boot/tests/vdso-fast.sh KERNEL NEW_DIR` repeats only this check in
  three boots with the host clock.
* `idle 1500`: `/init` prints a line and sleeps 1.5 s. Meanwhile
  `check.sh` lists the FDs of each stub process (`uml-userspace`, a
  child of the UML process) three times into `stubfd.txt`. In ptrace mode
  the check fails when no stub is found or a stub holds an FD other
  than 0 in each sample (T-061).
* `bench 300`: the mean cost of a system call (`getppid`),
  `clock_gettime()` (the vDSO, then the system call), a page fault
  (first write to an anonymous page), `fork`+`wait` and `fork`+`exec` of
  a static program, about 300 ms each; then the THP mode, the first
  write to each page of 64 MiB, `fork`+`wait` of a process with that
  heap and a pointer chase over it (T-065). `bench.txt` also holds the
  vDSO clock line and the CPU pairing lines of the kernel log. It never
  fails. `build.sh dist`
  keeps the lines as `TARGET-bench.txt` (role `bench` in
  `TARGET-artifact.json`), so a regression shows from one release to the
  next. The numbers depend on the host: compare them on one host.
* `maplimit PAGES 120` (T-064): a child process writes twice to PAGES
  anonymous pages with a free page between each two and huge pages off
  (`MADV_NOHUGEPAGE`), so each page is a host mapping of its own in the
  stub. `check.sh` sets PAGES to the host `vm.max_map_count` plus 4096.
  The host refuses a mapping; the kernel must evict the host mappings of
  the process and map the pages again (patches `linux-7.4/0027` and
  `0028`, each UML target). The check fails when the child does not end
  in 120 s (`UML_MAPLIMIT_S`) or ends on a signal. Without the patches the
  child gets `SIGSEGV` after about 65,520 writes; a release kernel of the
  report looped on the fault. A host limit above 80,000 needs more memory than
  the guest has (1 GiB): the check skips, and `UML_MAPLIMIT=require`
  makes that a failure. The CI job of a UML target sets
  `vm.max_map_count` to 65530 (the Linux default) and requires the check.
* `ext4rw /dev/ubda 2000` (T-065): `check.sh` makes a 64 MiB ext4 with
  `metadata_csum` (`mkfs.ext4` of the host) and gives it to UML as
  `ubd0`. The guest mounts it (the kernel reads the checksums of
  e2fsprogs), writes 2,000 files, removes 1,000 and unmounts. Then
  `e2fsck -fn` of the host must find no fault (e2fsprogs reads the
  checksums of the kernel). The crc32c of the kernel is the SIMD code of
  patch `linux-7.4/0032`. Without `mkfs.ext4` and `e2fsck` the check
  skips.

The guest of the check has 1 GiB (`mem=1G`): Linux turns THP off in a
guest with less than 512 MiB of RAM.

`UML_EXTRA` adds words to the UML command line of the check, for example
`UML_EXTRA=vdso_hostclock=off` or `UML_EXTRA=uml_spin=0`.

`uml-smp` and `uml-smp-bbr3` carry the seccomp-mode series of GitHub #36
(patches `linux-7.4/0014` to `0023`, T-058): the IPI signal is masked
lazily, the stub keeps the physical memory FD, each side of the hand-off
spins before it sleeps, destroyed stubs go to a pool of 8, an old PTE
gives no host access, and the vDSO reads the host clock through the host
vDSO. Kernel parameters of the series:

| Parameter | Default | Effect |
| --- | --- | --- |
| `uml_spin=N` | 1000 when the process may use at least as many host CPUs as UML has (its affinity, capped by the cgroup v2 `cpu.max` of its cgroup and each parent), else 0 | iterations of PAUSE that each side of the seccomp hand-off spins before it sleeps; give `uml_spin=0` on a host with a small CPU quota |
| `uml_pin=0\|1` | on when the process may use at least two host CPUs for each UML CPU | seccomp mode: pin each UML CPU thread to a host CPU and the stubs that it resumes to a second host CPU (patch `0033`, T-066); the kernel log and the bench lines say `UML CPU pinning: on, ...` or `off (...)`; give `uml_pin=0` when other work uses the same host CPUs |
| `vdso_hostclock=off` | on | each `clock_gettime()` traps into the UML kernel; the kernel log says `vDSO clock: system call`; in both modes (`0162`) |
| `seccomp=never` | off | ptrace mode, and the kernel ends with exit code 1 when `seccomp=on` or `seccomp=auto` is there too, before or after it (`0163`). For guests with untrusted code |

`uml-smp` and `uml-smp-bbr3` carry `0016` (p2): the stub keeps the
physical memory FD open, so a guest process that jumps into the stub
code can map all memory of the UML kernel. This is one reason why
seccomp mode is for trusted images only. In ptrace mode the stub does not
keep it (`0160`).

Trust inside a `uml-smp` guest (T-068, GitHub #40): guest user code runs
in the host process of its stub, and in seccomp mode that process holds
the guest memory file as FD 3. Thus each local user of a `uml-smp` guest
can read and write all guest memory, the guest kernel too: each local
user is root to the guest. Use a `uml-smp` guest for one agent or one
job. For users who do not trust each other, use ptrace mode (`seccomp=never`,
patches `0160` and `0161`) or a VM. The kernel log says it: `UML untrusted code: yes,
inside an outer sandbox`, or `no, each program can act as root of the guest`.

`uml-smp` and `uml-smp-bbr3` carry `0039` (T-068): the seccomp filter of
the stub checks the arguments of each call from the stub code page. It
permits `rt_sigreturn()`, `futex()` with `FUTEX_WAIT` or `FUTEX_WAKE`,
`mmap()` with `MAP_SHARED | MAP_FIXED` only on FD 3, `munmap()`,
`arch_prctl()` with `ARCH_SET_FS` or `ARCH_SET_GS`, `recvmsg()` on FD 0
and `close()`. The range of an `mmap()` or a `munmap()` must end at or
below the stub, so guest code cannot map over or remove the stub pages.
Each other call from the stub code page kills the stub. A call from
another address is a guest system call: the filter traps it, as before.
The filter does not make a boundary: an `mmap()` of FD 3 below the stub
stays possible. The boot check cuts the filter out of the patched
`stub_exe.c` and runs it in a host test program
(`linux/boot/stubfilter-seccomp.c`, 42 cases).

`0160` (T-061, T-160): in ptrace mode the stub holds no FD of the
UML kernel between batches. It keeps only FD 0, a socket to the kernel.
Before each batch with an `mmap()` the kernel sends the physical memory
FD over that socket (`SCM_RIGHTS`), as in seccomp mode, and the stub
closes it after the batch. The stub pages and the guest pages stay
shared mappings of the physical memory file. The `idle` check of the
boot check lists the FDs of each stub process while `/init` sleeps; in
ptrace mode a stub that holds an FD other than 0 fails the check. Seccomp
mode shows FD 3 there, on purpose (`0016`).

`0161` (T-062, T-160): in ptrace mode the stub also installs a
seccomp filter, so a host system call of guest code that escapes
`PTRACE_SYSEMU` cannot remap the physical memory file
(`remap_file_pages()`, `mremap()`). The host stops a `PTRACE_SYSEMU`
call before seccomp runs, so guest system calls do not run the filter.
The filter permits `recvmsg()` on FD 0, `close()`, `munmap()` and
`mmap()` (`MAP_SHARED | MAP_FIXED`, with `MAP_POPULATE` or not, below the stub) from the stub code
page, and `kill(own PID, SIGSTOP)`, `exit_group()`, `time()`,
`gettimeofday()` and `getcpu()` from any address. Each other call kills
the stub. On a host that refuses one more filter ptrace mode goes on without it, and the
kernel log says `UML untrusted code: no, the host refuses a seccomp filter for the stub`.
Only with `seccomp=never` the kernel ends there: that word is for untrusted code.

| The host refuses | `uml` of `podos-20261225-013ed82` | `seccomp=off`, or no word | `seccomp=never` |
| --- | --- | --- | --- |
| `close_range()` | exit code 14 | starts, with all protection | starts, with all protection |
| one more seccomp filter | exit code 14 | starts, and the kernel log says that the filter is missing | exit code 14 |
| the same, and ends the program for the call | exit code 14 | as above | exit code 14 |
| `close_range()`, and ends the program for it | exit code 14 | exit code 14 | exit code 14 |

The boot check makes two checks of the filter:

* It cuts the filter out of the patched `stub_exe.c` (`STUB_SRC`, set by
  `build.sh`) and runs it in a host test program
  (`linux/boot/stubfilter.c`): `remap_file_pages()`, a growing
  `mremap()` and each other call outside the list kill the process, the
  calls of the stub pass, and a call that `PTRACE_SYSEMU` traps does not
  reach the filter.
* The `idle` check reads the `Seccomp:` line of each stub process into
  `stubsec.txt`. A stub without a filter of its own (`Seccomp:` other
  than 2) fails the check.

`0162` (T-060, T-160): in ptrace mode too the guest vDSO reads the host
clock through the host vDSO. The stub keeps only
the host `[vvar]`, `[vvar_vclock]` and `[vdso]` above `TASK_SIZE` (the
kernel reads `/proc/PID/maps` of each new stub); its start stack goes.
With the system call clock the stub keeps no host page. Guest code can
read the host clock data and run the host vDSO code: a host process reads
the same, and a system call of that code stops at `PTRACE_SYSEMU` like
each guest system call, so the filter of `0161` needs no change. The boot
check of each UML target runs `hostvdso` (`linux/boot/hostvdso.c`):
`clock_gettime(CLOCK_PROCESS_CPUTIME_ID)` through the host function
gives the guest CPU time and the stub lives; a bad pointer gives
`SIGSEGV`. It also reads each page from 1 MiB below the host function to
the stub, 64 MiB at most: only the pages of the host vDSO may be readable. Each mapping of
each stub must be on the list of `host_maps_check` (`boot/umlstubs.sh`):
the memory file, `[vsyscall]`, and with the host clock `[vdso]` and `[vvar]`. Measured on
2026-12-09 on one host (4 vCPUs, host kernel 6.18, `tsc`): the
`clock_gettime` of the `uml` bench costs 53 to 59 ns (the system call
26.7 to 32.5 us), and 27.0 us with `vdso_hostclock=off`.

`uml-smp` and `uml-smp-bbr3` carry `0042` (T-079): `stub_host_vdso()` of
the host clock in both modes. Each stub keeps only the host `[vvar]`,
`[vvar_vclock]` and `[vdso]` above `TASK_SIZE`; its start stack (with
`AT_RANDOM`) goes. Both unmaps end at or below the stub pages, so the
filter of `0039` permits them. In ptrace mode (`seccomp=off`) or with the
system call clock the stub keeps no host page. The seccomp stub also
handles `SIGBUS`: a guest read of a host `[vvar]` page with no backing
gives the guest `SIGBUS`, and the stub lives. Before `0042` the stub
died, and the process got `SIGSEGV`. The boot check of each UML target
runs `hostvdso 1`, and the maps check (`linux/boot/umlstubs.sh`) runs in
both modes.

Each UML target carries `0043` (T-080): `relay_signal()` gives the guest
the `si_addr` of the host siginfo of the stub, not the address of the
fault data in the registers. In ptrace mode the kernel also reads the
fault data of a `SIGBUS` through the stub handler, as for `SIGSEGV`, and
reads the siginfo before that handler runs. The stub handler makes no
system call, so the filter of `0161` needs no change. Before `0043` a
`SIGBUS` of a host `[vvar]` page in ptrace mode had the address of the
last `SIGSEGV`, and in both modes a `SIGBUS` of the alignment check, a
`SIGILL`, a `SIGFPE` or a `SIGTRAP` had the address of an earlier page
fault. The boot check runs `sigbus` (`linux/boot/sigbus.c`), and
`hostvdso 1` checks the `si_addr` of each `SIGBUS`.

The vDSO uses the host clock only when the host clocksource is `tsc`,
`kvm-clock`, `hyperv_clocksource_tsc_page` or `arch_sys_counter`; the
kernel log says `vDSO clock: the host's, no trap`.

Measured on 2026-12-09 on one host (4 vCPUs, host kernel 6.18, another
UML guest running), the median of 3 boot checks, `uml-smp` with
`ncpus=2 seccomp=on`, against `uml-smp-linux` of
`podos-20261209-1fe6766`:

| Per operation | `uml-smp` 1fe6766 | `uml-smp` with T-058 | | `uml` 1fe6766 | `uml` with T-058 |
| --- | --- | --- | --- | --- | --- |
| system call (`getppid`) | 29.3 us | 4.8 us | 6.1x | 30.6 us | 29.4 us |
| `clock_gettime` | 28.5 us | 74 ns | 386x | 32.2 us | 31.9 us |
| `clock_gettime` system call | 29.6 us | 4.4 us | 6.7x | 32.6 us | 31.1 us |
| page fault | 44.6 us | 7.8 us | 5.7x | 93.6 us | 91.1 us |
| `fork`+`wait` | 1.06 ms | 0.29 ms | 3.7x | 1.21 ms | 1.25 ms |
| `fork`+`exec` | 1.87 ms | 0.54 ms | 3.5x | 1.94 ms | 2.10 ms |

With `uml_spin=0` the system call of `uml-smp` costs 30.0 us and
`fork`+`exec` 1.0 ms: on this host most of the gain of the system call
comes from the spin. With `vdso_hostclock=off`, `clock_gettime` costs
4.7 us, as the system call.

Each UML target carries the compute series of GitHub #36 (T-065):
`0029` (p10: `rep stosq` and `rep movsq` for pages, `rep movsb` for user
copies with ERMS), `0030` (p11: THP, a 2 MiB leaf is one host mapping),
`0031` (p12: `-mcmodel=small` for a static UML without modules) and
`0032` (p14: the x86 SIMD code of `lib/crc` and `lib/crypto`;
`kernel_fpu_begin()` disables preemption). `uml.config` sets
`CONFIG_TRANSPARENT_HUGEPAGE_ALWAYS=y`. p13 (Clang LTO) is not taken:
the report measured no gain.

Notes for users of a UML kernel:

* Put the memory file of UML on a tmpfs mounted with `huge=always`, then
  the host can back each 2 MiB of the guest with a huge page. A
  `TMPDIR` on tmpfs holds the file (above):
  `mount -t tmpfs -o huge=always,size=SIZE tmpfs DIR` as root, then start
  UML with `TMPDIR=DIR` (or `uml_tmpdir=DIR`). Give SIZE at least the
  `mem=` of the guest.
* Each guest page that is not next to its neighbour in guest memory is
  a host mapping of its own. A guest with a large scattered working set
  can pass the host `vm.max_map_count` (65530 by default). Then the
  kernel evicts the host mappings of the process and maps the pages
  again (patch `0027`, T-064): the guest goes on, but slowly. THP (2 MiB
  mappings) keeps most guests below the limit. On a host where you are
  root you can also raise it: `sysctl -w vm.max_map_count=1048576`.
  A container cannot change it.

Measured on 2026-12-09 on one host (4 vCPUs, host kernel 6.18, other
sessions' work on the host), the median of 3 alternated boot checks
(`check.sh` of T-065 for both), before (main at `48fd9ea`) and after
patches `0027` to `0032`, the memory file in `/tmp` (ext4):

| Per operation | `uml-smp` before | `uml-smp` after | `uml` before | `uml` after |
| --- | --- | --- | --- | --- |
| system call (`getppid`) | 4.9 us | 5.5 us | 32.9 us | 31.5 us |
| page fault | 9.1 us | 8.8 us | 99.7 us | 102.3 us |
| `fork`+`wait` | 0.29 ms | 0.29 ms | 1.28 ms | 1.27 ms |
| `fork`+`exec` | 0.48 ms | 0.44 ms | 2.10 ms | 2.17 ms |
| first touch of a page (64 MiB) | 13.0 us | 3.4 us | 104.3 us | 3.5 us |
| `fork`+`wait`, 64 MiB heap | 1.84 ms | 0.36 ms | 2.07 ms | 1.36 ms |
| pointer chase, 64 MiB | 203 ns | 211 ns | 191 ns | 201 ns |

With the memory file on a `huge=always` tmpfs (`uml-smp`, 3 runs): first
touch 1.4 to 2.7 us, `fork`+`wait` of 64 MiB 0.31 to 0.37 ms, pointer
chase 187 to 195 ns (before: 203 to 211 ns). This host is a virtual
machine; the report saw the pointer chase drop from 131 ns to 55 ns on
its host. The system call varies by 2x from run to run on this host
(the spin of `0017` and `0022`, T-066).

`uml-smp` and `uml-smp-bbr3` carry `0033` (p16, T-066), the CPU pairing
of seccomp mode (`uml_pin`, above). Measured on the same host, 5
alternated boot checks each of `uml-smp` with `ncpus=2`: with
`uml_pin=1` the system call costs 3.9 to 4.2 us, with `uml_pin=0` 1.7 to
4.9 us; `fork`+`wait` 0.21 to 0.23 ms and 0.20 to 0.22 ms. On this
4-vCPU host the pairing makes the cost steady, not lower. The report saw
the gain on a 2-vCPU host with `ncpus=1`. With 3 host CPUs
(`taskset -c 0-2`) the kernel log says `UML CPU pinning: off (fewer than
2 host CPUs for each UML CPU)`.

The standard boot check of each SMP target appends `pin-spread` to
`bench.txt`. It uses one UML CPU and the first two host CPUs in the
allowed set. Five fresh boots run with pairing off and five with it on.
The first mode alternates between pairs. Each pair also runs the same
static `getppid` loop on the host. The summary gives the minimum, median
and maximum in ns per call, and the paired guest-minus-native cost.
With only one allowed CPU, the check measures the unpinned case and
marks pairing unavailable. It does not set a speed threshold or change
the default pairing policy. A restricted CPU set is not a dedicated
two-CPU machine. A custom `UML_EXTRA` run keeps its own bench only.
A fault of this measurement gives the line `pin-spread: no complete
result` in `bench.txt` and does not fail the boot check.

`uml-smp` and `uml-smp-bbr3` carry `0035` (T-074), the fixes of an
independent review of the series: a reboot or an exit kills the stubs of
the pool, which held the memory file of the previous boot; a reboot
gives the next boot the CPU affinity of the process, not the pin of CPU
0; `seccomp=off` (ptrace mode) keeps no host `[vdso]`, `[vvar]` or
`[stack]` in the stubs and uses the system call for the vDSO clock; a
stub from the pool keeps nothing of the previous process; helper
processes do not inherit the pin of a CPU. Each UML target carries
`0036`: one read of the PMD and the PTE in `user_page()`, and one stub
error dump at the host mapping limit. The boot check of each UML target
reboots the guest once and fails when a stub maps the memory file of the
first boot.

`uml-smp` and `uml-smp-bbr3` carry `0037` (T-067, GitHub #39, and
T-077): a TLB flush of a user MM stops the stub that runs guest code of
the MM on another UML CPU (SIGALRM) and waits for it, and waits for each
other CPU that copies to or from a page of the MM, as a TLB shootdown of
x86 does. Before it, a thread on another CPU wrote to pages that a THP
collapse or a compaction had copied away (lost writes), up to one tick
after the flush. The futex operations of the kernel on a user word are
atomic against guest code on another CPU (Linux 7.4 has the change).
The `tlbsmp` check of the boot check (`boot/tlbsmp.c`) runs a writer
thread on CPU 1 against THP collapses, compactions, forks, frees and
`FUTEX_WAKE_OP` on CPU 0, and fails on a lost write or addition. Releases
before these patches lose writes of multi-threaded guest programs on
`uml-smp` under memory compaction or THP collapse: run such programs on
`ncpus=1` there.

Each UML target also carries `0048` (T-096): the sync of the host mappings
takes its mark out of a page table entry with an atomic operation. Before
it, a plain store could put an entry back that another CPU had just
changed. The check `unmap2` (`boot/unmap2.c`) unmaps a file range while
another thread gives memory back: the range must then give SIGSEGV, and
private memory that is mapped there must stay.

Each UML target also carries `0049` (T-088): `ubd.dirty=FILE` keeps a map of
the parts of `ubda` that the guest changed, for `vm-state` (`vm/STATE.md`).
`vm/state/check.sh` tests it. It does not work with a COW file.

`uml-smp` and `uml-smp-bbr3` also carry `0050` (T-091): an `fsync()` of
the guest waits for the disk of the host. Before it, a power loss of the host
could lose what the guest believed to be safe. For a guest whose disk is thrown
away, `ubd.flush=0` gives the old speed.

`uml-smp` and `uml-smp-bbr3` carry four patches for faults that
were found in the move to Linux 7.4:

* `0051` (GitHub #79): a kernel fault at an instruction with an exception
  table entry goes on at its fixup. The entries of UML are loads that can
  go over the end of the last mapped page (`load_unaligned_zeropad()`):
  such a load got a panic, or the kernel took the same fault for ever. The
  fix in the issue (read the entry as a relative one) is not sufficient,
  because `segv()` can panic before it looks at the table, the new address
  went to a copy of the registers that the host does not resume, and such
  a load also needs its register filled. The kernel tests each kind of
  fixup at boot and panics when one is wrong; the
  boot check needs the line `UML exception table: self test passed`.
* `0052`: `pgd_alloc()` counts the page that `pgd_free()` takes off. With
  Linux 7.4 as it is, `PageTables` in `/proc/meminfo` goes to 0 (`pgtables`
  of the boot check).
* `0053`: a jump to a page without exec permission gives `SIGSEGV`. With
  Linux 7.4 as it is, the process takes the same fault for ever (`nxjump`
  of the boot check).
* `0054`: the stub pages are at the end of the address space also on a host
  that refuses `personality()` (the seccomp filter of a container, such as a
  Google Colab runtime). Before it, about half of the boots there had no
  vDSO clock and left the start stack of the stub mapped. Guest code could
  write to that stack, and the host grew it outside of `mem=`, up to the
  stack limit of the host for each stub. The boot check of each UML target
  starts six short boots with `personality()` refused (`noperso_boots` in
  `boot/umlstubs.sh`).

`uml-smp` and `uml-smp-bbr3` carry `0055`: a stub that goes to the pool and
never ran guest code (a failed `execve()`) loses its start stack too before
the next process gets it (`badexec` in `noperso_boots`).

`uml-smp` and `uml-smp-bbr3` carry `0057`: on a host that refuses
`personality()`, each stub moves its host vDSO to one address above the guest
addresses. Before, a host with a new kernel (seen: Linux 7.0) put it lower for
about half of the processes, and their clock was a system call. And a guest
process that was forked in a signal handler while its parent read the clock
died (T-112). The kernel log says `UML: a stub moved its host vDSO above the
guest addresses`, and the boot check requires that line.

`0056` repairs the idle sleep
(T-111). The end of a disk request or a network packet that came just before
the sleep was lost until the next timer of the guest: one request in some
thousands took up to 0.5 s, in one case 18.6 s. Under the same load the
longest request is now about 20 ms.

`uml-smp` and `uml-smp-bbr3` carry `0059` (T-113): a host `SIGTERM` or
`SIGINT` ends the guest with its data on the disk. Before it, a guest with no
working `/sbin/poweroff` lost each write since its last sync, and `uml` could
panic at the signal. With an older kernel, run `sync` in the guest before the
signal. The boot check sends 50 signals to a busy guest (`power_off_boots` in
`boot/umlsig.sh`; `UML_POWEROFFS=N` gives another number), and starts the
kernel from a parent that blocks all signals (`blocked_boot`).

Linux 7.4 against 7.3.7, both with the podos series, measured on 2026-12-24
on a Google Colab runtime (8 vCPUs, host kernel 6.6, no other work), the
memory file on a tmpfs. Five boots of each kernel, in turns; the median and
the range. The ranges overlap in each row but the clock: no loss is seen.

| Per operation | `uml-smp`, `ncpus=1`: 7.3.7 | 7.4 | `uml-smp`, `ncpus=4`: 7.3.7 | 7.4 | `uml`: 7.3.7 | 7.4 |
| --- | --- | --- | --- | --- | --- | --- |
| system call (`getppid`), us | 4.6 (4.1 to 4.7) | 3.7 (2.7 to 4.9) | 4.8 (4.3 to 4.9) | 4.7 (2.4 to 4.9) | 132 (131 to 142) | 143 (138 to 278) |
| page fault, us | 8.9 (6.7 to 9.4) | 8.6 (7.6 to 9.3) | 8.9 (7.9 to 9.3) | 9.0 (8.0 to 9.3) | 295 (285 to 334) | 304 (296 to 675) |
| `fork`+`wait`, ms | 0.22 (0.16 to 0.22) | 0.19 (0.19 to 0.20) | 0.40 (0.36 to 0.49) | 0.35 (0.32 to 0.37) | 5.2 (5.1 to 5.5) | 4.6 (4.4 to 9.8) |
| `fork`+`exec`, ms | 0.34 (0.31 to 0.35) | 0.33 (0.30 to 0.35) | 0.62 (0.58 to 0.84) | 0.56 (0.51 to 0.65) | 8.0 (7.8 to 9.2) | 7.7 (7.5 to 16.5) |
| pipe round trip, us | 37 (23 to 38) | 36 (24 to 38) | 66 (61 to 72) | 64 (63 to 70) | 581 (561 to 626) | 605 (579 to 1216) |
| `ubd` random read of 4 KiB, us | 49 (43 to 52) | 52 (42 to 55) | 86 (76 to 95) | 84 (53 to 98) | 208 (197 to 329) | 235 (184 to 432) |
| `vec0` (`bess`) echo of 64 bytes, us | 93 (66 to 96) | 85 (71 to 105) | 114 (106 to 224) | 120 (114 to 152) | 660 (611 to 684) | 664 (650 to 1126) |

`clock_gettime` costs 0.06 us in each boot of `uml-smp` 7.4 (0.17 to 0.41 us
in `uml`). With 7.3.7 it costs that, or as much as a system call, by the
random addresses of the boot (`0054`). Writes of 128 KiB to `ubd` have two
modes on both kernels, about 0.1 ms (`uml`: 0.3 ms) and 0.3 to 1.8 ms. The slow mode came more
often with 7.4 (18 of 69 samples, 8 of 69 with 7.3.7). Its cause is the lost
wake that `0056` repairs; this table is from before them.

`0080` to `0086` are for each UML target:

* `0080` and `0081` (T-140): an ext4 with the mount option `discard` sends each
  freed block to the disk one time, and a remount with `nodiscard` ends the
  queue. Without them, a deletion of many small files sends the same free area
  again for each file. `0080` is of the linux-ext4 list. Drop it when a release
  of upstream passes `boot/discard.sh`.
* `0082` (T-140): with no COW file, a discard of up to 128 MiB is one
  `fallocate()` of the host.
* `0083` to `0085` (T-141, `boot/hostfs.sh`): hostfs, see below.
* `0086` (T-145, `boot/grow.sh`): a disk grows while the guest runs:

```sh
truncate -s 100G disk                       # on the host
echo 1 >/sys/block/ubda/rescan              # in the guest, or by mconsole: config ubd0=rescan
resize2fs /dev/ubda                         # in the guest, the file system can be mounted
```

  A smaller file is refused, and so is a disk with a COW file. The map of
  `ubd.dirty=` has room for a disk of 1 TiB, or twice the size of a larger one.
* `0143` (T-178, `boot/hostjob.sh`, boot `holes`): a host thread also makes the holes in
  the memory file, with which free memory goes back to the host, up to 32 in one
  job. A guest CPU made them before, and stood still while the host held one up.
* `0140` (T-207, `boot/hostjob.sh`): a host thread writes to a file of the host, for
  the console and for hostfs. The host can hold a writer up for a minute, and a
  guest CPU that waits there hears no interrupt. The program waits as before.
  To hand a write over costs time. One call takes up to 1 MiB, so large writes
  gain. **Small writes on a share are slower**: `write()` of 4 KiB on `uml-inproc` has
  54 % of the speed that it had on ext4 (single rounds: 178 to 880 MB/s). That is the price for a guest that the host
  cannot stop with a slow disk. `0183` below gives the speed back (T-230). MB/s for `write()` on hostfs, medians of 7
  rounds in turns on a hosted runner with 4 CPUs:

| `write()` of | The share is on | `uml-inproc`, without | with | `uml`, without | with |
| --- | --- | --- | --- | --- | --- |
| 4 KiB | ext4 | 917 | 492 | 140 | 130 |
| 64 KiB | ext4 | 941 | 808 | 841 | 1012 |
| 1 MiB | ext4 | 930 | 1579 | 1286 | 1581 |
| 4 KiB | tmpfs | 918 | 456 | 136 | 129 |
| 64 KiB | tmpfs | 1192 | 818 | 956 | 955 |
| 1 MiB | tmpfs | 1130 | 1055 | 1558 | 1511 |

  4 KiB on ext4 with a quota of 1.5 CPUs (`cpu.max`): 922 without and 278 with. With as many
  busy programs on the host as it has CPUs: 312 and 55.

* `0180` to `0182` (T-270, T-271, T-274, `boot/hostwrite.sh`): a file on hostfs keeps its
  bytes when another name of it is looked up (`0180`) and when the host gives its name to
  another file (`0182`). A host with a limit for the size of a file (`ulimit -f`) refuses a
  write with `EFBIG`; before, its signal ended the kernel (`0181`).
* `0183` (T-230, `boot/hostwrite.sh`): the bytes of a `write()` on hostfs stay
  in the guest for up to 20 ms. See "hostfs" below for what the host sees when. MB/s for
  `write()`, up to the end of `close()`, medians of 11 rounds in turns (`uml-inproc`) and 7
  (`uml-smp`), 2 guest CPUs, a leased machine with 5 CPUs and nothing else to do. The rounds
  differ by a factor of 2 to 10, so read the order and not the digits:

| `write()` of | `uml-inproc` before `0140` | with `0140` | with `0183` | `uml-smp` before `0140` (7.3.7) | with `0140` | with `0183` |
| --- | --- | --- | --- | --- | --- | --- |
| 100 bytes | 55 | 19 | 232 | 23 | 17 | 31 |
| 4 KiB | 198 | 191 | 448 | 160 | 105 | 222 |
| 64 KiB | 246 | 121 | 502 | 461 | 153 | 1100 |
| 1 MiB | 468 | 291 | 820 | 957 | 135 | 1253 |

  Up to the last `write()` alone it is 538 MB/s for 4 KiB on `uml-inproc` with `0183`. With
  5 busy programs on the host, 4 KiB on `uml-inproc`: 59, 38 and 94 (an earlier form of `0183`).

#### Page tables

`0100` to `0103` (T-169) are for each UML target:

* `0100`: a new page table keeps the mark of its PMD; the host-mapping sync
  covers the whole marked entry. Check `refill` (`boot/refill.c`).
* `0101`: a new PUD or P4D table keeps the mark of its entry. Check `upper`
  (`boot/refill_upper.c`).
* `0102`: a full-MM flush marks all user addresses. Check `low`
  (`boot/refill_upper.c`).
* `0103`: a fault reads the PMD under its lock; a build guard refuses an
  unexpected page-table move.

`uml-inproc` has its own sync, flush and fault code (`arch/um/inproc/mm.c` and
`fault.c`), and it does not compile `tlb.c` and `trap-mmu.c`. So of these patches:

* It needs the part of `0100` in `pgalloc.h`. When a huge page of a program that
  no guest CPU runs is taken away, the unmap waits until a CPU enters its host
  process. A page table that another program puts there before (for example with
  `process_vm_readv()`) must keep the mark, or the 2 MiB stay mapped after they
  were freed. Check `remote` (`boot/filemap.c`).
* `0101` is a guard. An upper table goes only with the last mapping in its reach,
  and the flush then unmaps at once: no way to lose the mark is known.
* `0102` and `0103` have no effect. Its `flush_tlb_mm()` marks all addresses, and
  its fault code takes the lock (patch `inproc/0123`). It has them so that the
  series of `uml-smp` and `uml-inproc` have one base.

`0110` to `0113`:

* `0110` (T-193, each UML target): `arch_prctl()`, `clone()` and
  ptrace refuse a segment base outside the user addresses, as an x86 kernel
  does. Check `segbase` (`boot/segbase.c`). In `uml-inproc` a program with a base
  of `%gs` pays about 1.3 us more for each system call (patch `inproc/0142`). Such
  a program must set the base with `arch_prctl()`. The kernel does not hear of an
  instruction that changes `%gs`. After `mov $0, %gs`, or `wrgsbase` with an address
  that is not mapped, the next system call works (patch `inproc/0148`). After
  `wrgsbase` with an address that is mapped and writable, it writes 4 bytes 80 bytes
  behind the base and 8 bytes 8 bytes behind it, and ends the guest: a panic, exit
  code 11. A program must look at `AT_HWCAP2` before it uses `wrgsbase`, and that says
  no.
* `0111` (T-082, seccomp mode): a stub with more than 256 mappings unmaps the
  guest range before it goes to the stub pool, not when a new process takes it.
  Check `forkburst`.
* `0112` (T-190, each target with `programs.config`, and `uml-inproc`): a short
  measurement chooses the XOR routine of Btrfs at boot.
* `0113` (T-190, `tcg-*`, `native-*`, `pvm-guest`, `uml-inproc`): the kernel puts
  the values of the enums into the format of a trace event in one pass, not in one
  pass for each enum.
* `0130`, `0131` (T-211, T-212, each UML target): one list of exit codes, and the
  test of the host before the start (`HOSTS.md`). `0132` (seccomp mode): the spin
  uses the same count of CPUs. `0133`: no segment of the program is writable and
  executable, so it can start where the host forbids that. `0134` (not
  `uml-inproc`): one line when the host refuses the process of a stub. `0135` (seccomp mode): no
  `ptrace()` at the end of a stub. Check
  `boot/hostrows.sh`.

`0164` (T-216, T-217, `uml-smp`, `uml-smp-bbr3`, `uml-inproc`): the barriers between the
CPUs of the guest are those of native x86. Before it each `smp_load_acquire()` and
`smp_store_release()` was an `mfence`: 9048 in `uml-smp`, now 7. The header of the patch
names each place that needs more than x86 gives by itself.

`0165` (T-215, each target): a charge of a memory cgroup that reclaim cannot help
waits 10 ms before it tries again. So a program under `memory.max` with room in the
swap mostly lives when `khugepaged` holds the lock of its memory. It can still be
killed when another busy program keeps `khugepaged` (nice 19) off the only CPU. A
real OOM kill comes up to 0.32 s later. Huge pages do not wait. Check `swapthp`
(`boot/cover.c`), with `khugepaged` busy.

`0200` (T-176, each target, `linux/boot/pcpfull.sh`): before Linux ends a program, it
takes back the free pages in the lists of all CPUs and tries the allocation one more
time. These lists hold up to an eighth of the memory. Linux empties them only when
reclaim gave something: a guest with no swap that is full of tmpfs files lost programs
with 39 MiB free there. It runs only at that step and takes 0.2 ms, or 2.3 ms for
115 MiB.

`uml-smp` and `uml-smp-bbr3` carry `0120` (T-161): the CPU that powers off,
reboots or gives up stops the other CPUs before it kills the stubs. Without it
another CPU could give init a SIGSEGV and panic: UML then ended with SIGABRT
and not with 0, and one power-off of some hundreds did not end. Check
`exit_boots` (`boot/umlsig.sh`, `boot/slowerr.py`). A power-off that does not
end makes the boot check print the console, the threads and their stacks
(`boot/umlstack.py PID`, which helps with each UML process that stands still).

Each UML target carries `0150` (T-171): the heap and the `.bss` of a program have
no exec permission, as on native x86. A program that writes code asks for
`PROT_EXEC`. Check `nxjump limit` (`boot/nxjump.c`).

`uml-smp` and `uml-smp-bbr3` carry `0121` (T-070): private memory comes in folios of 16,
32 and 64 KiB too, not only of 4 KiB and 2 MiB. One fault and one host mapping
then serve up to 16 pages. The sizes follow
`/sys/kernel/mm/transparent_hugepage/enabled`. To turn one off in the guest:
`echo never >/sys/kernel/mm/transparent_hugepage/hugepages-64kB/enabled`. On the
kernel command line, `thp_anon=` replaces all defaults, so name each size that
stays: `thp_anon=16K,32K,2M:inherit` turns off 64 KiB, and `thp_anon=2M:inherit`
all three.

The memory that this costs, measured on 2026-12-24 (`uml-smp`, 170 small
programs, 5 boots each): 8 to 9 MiB more of private memory, 1.2 % of
`MemAvailable` with `mem=1G` and 0.7 % with `mem=2G`. Linux turns all sizes off
in a guest with less than 512 MiB.
In a cgroup with 256 MiB and no swap, Java, PostgreSQL, Redis, a Go server, Python
and gcc took 0.3 to 7 MiB more at their peak, with no OOM kill. A program that
touches one page in each 64 KiB of many mappings below 2 MiB takes 16 times the
memory: 8000 such pages gave an OOM kill, and 33 MiB with `thp_anon=2M:inherit`. In a
mapping of 2 MiB or more the huge pages do the same, with this patch or without.

Each UML target carries `0122` (T-202): each disk has a host thread for its
writes, one for its reads and one for its flushes, so a flush stops no other
request. The host does not collect more writes of the guest than its disk takes in
1.5 s: `ubd.hold=MS` (1500). The kernel measures the disk, so a write on a fast one
waits only behind some hundred MB or more. It also stays below half of what the
host takes before it slows down each writer (`vm.dirty_ratio` and
`vm.dirty_background_ratio` of the host, or of its cgroup: Google Colab has 2 and 1
percent). Busy disks share that. `ubd.hold=0` turns this off;
`ubd.flush=0` and the flag `s` do too. Reads have a queue of their own, so writes that
wait take no place from them; with two queues Linux uses the I/O scheduler `none` for a
ubd disk. Beside 100 writers and a write-out of 1.5 s the longest read took 0.5 s with
`none` and 1.3 s with `mq-deadline`; with one queue it took 2.8 s. An error of the host for a write that came late is that of the next flush.
Check `boot/ubdsync.sh`; it delays calls of the host with `boot/slowcall.c`, which needs
seccomp notifications (Linux 5.5) and goes with ptrace mode too.

`uml-smp` and `uml-smp-bbr3` carry `0126` (T-198), for gVisor: the signal of an
interrupt comes after the epoll FD knows of the event, so no interrupt gets lost. When
the host loses one all the same, `ubd` finds out after 2 s
(`/sys/module/ubd/parameters/late` counts that). Check: `boot/sigorder.c` in
`boot/gvisor-check.sh`.

Each UML target carries `0123`, for the network driver: `ethtool -S` on a device while
packets come could stop the guest for ever. Check: `vecnet` (`boot/vecnet.c`).

Each UML target carries `0127` (T-233): the program at the other end of a `bess`
socket can end and start again under a running guest, for example for an update of
passt. Meanwhile the interface has no carrier, and packets are dropped. The driver
tries to connect one time in a second. The kernel log says `the peer has gone` and `the
peer is back after N s`, and one line more when a try fails for another reason than a peer
that is away. passt has the state of the TCP connections in its memory: open
them again after its restart. Two limits stay: `ip link set eth0 up` fails when no peer listens,
and the peer must be there at the start of the guest. Before `0127` the log said
`sendmmsg err=-32`, and only a down and up of the interface gave the network back.

Each UML target carries `0128` (T-234): a peer that took no packets for more than 0.5 s
while the guest sent UDP at full speed could make the guest panic with `BUG: failure at
lib/dynamic_queue_limits.c`. Now the packets wait, and the kernel log says one time `the
host takes no packets, they wait`. With an older kernel, add `vec=0` to the options of the
network device: the driver then sends each packet with a call of its own. Check for both:
`vecnet` (`boot/vecpeer.c`).

Each UML target carries `0129` (T-235, T-237): the driver stops its send queue when the 64
places are full. Before, it dropped the packet, and with an MTU of 1500 one upload could
fall to less than 1 MiB/s. And it waits for the interrupt of the host when that takes no
packets. Before, it polled: that took a whole CPU of the guest, and a guest with one CPU
stood still until the peer read again. Check: `vecnet`.

`uml-smp` and `uml-smp-bbr3` carry `0151` (T-231): a copy to the memory of a program
faults again when another thread has forked just after the page fault. Before, a system
call could give `EFAULT` for good memory, and a program that was to get a signal could end
with SIGSEGV; when that was init, the guest panicked. Each release with `0030` has that
fault. Check: `forkframe` (`boot/forkframe.c`, with `um.test_fault_us=`).

Each UML target carries `0125`: 250 ticks in a second, not 100. A program that wakes up
on a busy guest waits for the next tick, and a login starts many. Median of a login
beside 20 services that compute, 3 guest CPUs, 6 boots each on GitHub runners:

| | HZ=100 | HZ=250 | HZ=1000 |
| --- | --- | --- | --- |
| `uml-smp` | 2.6 to 3.4 s | 0.9 to 1.2 s | 0.38 to 0.60 s |
| `uml-inproc` | 1.7 to 2.8 s | 0.43 to 0.71 s | 0.24 to 0.38 s |

`make` took at most 2.9 % longer with HZ=250 (the median of one runner, -1.1 to +5.6 %)
and up to 5.4 % with HZ=1000. An idle guest costs the host the same. The guests for
QEMU have the value of their base config. HZ has no prompt for UML: a config file cannot
change it, the default in `arch/um/Kconfig` must.

#### hostfs

From patch `0084` on, the host names what the guest can mount. The kernel
refuses each other mount. `KERNEL --help` of a kernel that has the named shares
names `hostfs.<name>=`.

| Kernel command line | In the guest |
| --- | --- |
| `hostfs=DIR` | `mount -t hostfs -o hostfs=/SUB none PLACE`: a directory in `DIR`; `hostfs=/` is `DIR` |
| `hostfs.NAME=DIR` | `-o hostfs=/NAME` or `-o hostfs=/NAME/SUB`. At most 32, `NAME` has letters, digits, `-` and `_`. It wins over a directory `NAME` in `hostfs=DIR` |
| `hostfs=/` | the whole host, on purpose. It is then the only share |
| none | nothing, and the kernel log says so |

* The path of `DIR` has no symbolic link. No share is in another one or around
  it. The directory of the kernel (`uml_dir`, by default `~/.uml`) is in none.
  The kernel does not start when one of these rules is broken, when a flag is
  unknown, or when `DIR` is a file or cannot be opened. It says why and exits
  with 1: a share path must not depend on writable directory contents.
* A `DIR` that does not exist does not stop the start: a drive can come later.
  The kernel log says so, a mount of this share gives `ENOENT`, and mconsole
  can add the share when the directory is there. `/NAME` is then never a
  directory `NAME` in `hostfs=DIR`.
* The kernel does not see that a bind mount of the host shows a part of another
  share at a second place. Do not share both.
* Resolve each path one time, before the first start, and store it. Do not
  call `realpath` at each start.
* A guest that runs gets one more by mconsole: `config hostfs.NAME=DIR`, with
  the same rules. `remove hostfs.NAME` permits no new mount of it. A mount that
  is there stays, and so does each open file. When the guest reboots in the
  same kernel process, both still hold. A launcher that starts the kernel again
  gives the words itself.
* Flags after the directory. `,append`: no size of a file gets smaller, each
  write goes to its end, and no name is removed or renamed. The guest can still
  make new files. `,special`: device nodes and setuid files are permitted.
  Without it a device node, a chmod to setuid or setgid, and a write to such a
  file give `EPERM`: the host limits those file modes by default. `mknod` of a
  usual file makes it without these bits. A directory can have the setgid bit.
  `,writethrough`: see the next points.
* The host has the bytes of a `write()` (`0183`):
  - at the latest when `close()`, `fsync()`, `sync()`, a truncate, a rename, a new link, a
    change of the times or modes, or a `stat()` that asks for the times returns, and before
    a power-off;
  - without one of these, about 20 ms after the `write()`, or when 1 MiB has come together.
    A program of the host saw a line 26 ms after the `write()` (the median of 100), and 3 ms
    with `writethrough`. With a busy host it is later (0.6 s seen);
  - at once for the first `write()` of an empty file, and when the host has less than 128 MiB
    of room;
  - of a file that only grows, always a part from its start, with no hole.

  **When the kernel of the guest is killed (`kill -9`), a program of the guest can lose what it
  wrote in the last 20 ms or so and has not closed or synced.** When the host is slow or holds
  the file, it can lose such bytes for as long as the host does that. A program that goes on to
  write to the file waits after 1 s, so it loses about the last second at most. Before `0183` such a kill lost nothing that `write()` had taken. After `close()` or
  `fsync()` nothing is lost by a kill. Between two files there is no order without them: a later
  `write()` to one file can be on the host, and an earlier one to another file not. When the host itself loses power, only `fsync()` keeps the
  bytes, as before. The host gets the bytes that the guest wrote and none beside them, so a program of the host can write
  to other places of the same file. A page that a guest program changes by `mmap()` goes out
  whole. A flag file that a program makes before it closes the data file can be on the host
  before the data. A second mount of the same directory in the guest sees the bytes as late as
  the host does.
* An error of the host (no room, a quota) can come at the next `write()`, `fsync()` or
  `close()` of that file, and not at the `write()` that it belongs to. A program that looks at
  none of them does not hear of it. After that each `write()` on the mount waits for the host and
  gives its own error: for 60 s after "no room" and "quota", else for 10 s.
* `writethrough` as a flag of the share (`hostfs.NAME=DIR,writethrough`) or as an option of the
  mount (`-o hostfs=/NAME,writethrough`): the host has the bytes when `write()` returns, and
  `write()` gives each error. Take it for a file that the host follows at once. Small writes are
  slower then. A share with `append` always works so.
* A root file system on hostfs: `hostfs=DIR root=none rootfstype=hostfs rw
  init=/init`, and `rootflags=/SUB` for a directory in it.
* No link leads out of a share. The kernel opens the directory of a share one
  time and finds each file from there, one name at a time, with `openat2()`
  where the host has it. The guest follows links itself. The path of a mount
  has no link and no `..`. A directory that the host moves out of a share is
  gone for the guest, but for the files in it that are open.
* `hostfs_owner=ID` shows each file as owned by this user and group of the
  guest. `chown` there succeeds and changes nothing.
* The attributes `user.*` of a file are those of the host. The guest does not
  see others, and cannot set them.

The hostfs rules hold only while the guest kernel is trusted. Run the kernel as
a user on the host with access only to what the guest may have, or in a
container with that access. For `uml-smp` and `uml-inproc`, guest programs and
the guest kernel share one process, so hostfs rules do not define a boundary
inside the guest. Do not put the disk, the kernel, `uml_dir`, the file of
`ubd.dirty=` or a private key in a share.

The coverage checks of each UML target (T-071; `boot/cover.c`,
`boot/cover.sh`): `thpsplit` changes parts of huge pages with
`mprotect()`, `mremap()`, `MADV_DONTNEED` and `munmap()` and checks each
word, also in a forked child; `swapthp` writes 192 MiB of THP memory in
a memory cgroup with `memory.max` 64 MiB and swap on a second ubd, and
reads each word back; `forkburst` runs 64 children at once, and the host
then counts the stub processes (at most the guest processes, one lazy
MM for each CPU, and the stub pool of 8 in seccomp mode). `uml-smp`
boots a second time with `ncpus=4` for `thpsplit`, `tlbsmp` and
`forkburst`. The standard UML check also runs `fusemap`: a reader
maps a file on a new read-only FUSE mount inside the guest. The server
delays the read reply. The reader must find all 4096 expected bytes.
A wrong byte, a missing read, or a timeout fails the check. The check
needs no host FUSE mount or helper. Each kernel target turns the zswap shrinker on
(`CONFIG_ZSWAP_SHRINKER_DEFAULT_ON`, T-081). zswap of upstream keeps a page
that does not compress as it is and charges it to the memory cgroup: a
cgroup at `memory.max` then fills with such pages and gets an OOM kill
while the swap device has room. The shrinker writes some of them back,
not always in time. Each kernel target carries `0044`: zswap rejects such
a page, and the kernel writes it to the swap device. The boot check of each
QEMU target but `pvm-host` runs `swapthp` too: 96 MiB under a `memory.max`
of 32 MiB, with swap on a virtio disk.

Stop: a SIGTERM or SIGINT of the UML process asks the guest for an
orderly power-off (patch `linux-7.4/0013`, T-059): the kernel runs the
guest's `poweroff_cmd` (systemd shuts down in order), or, without one,
syncs and powers off. If the power-off does not end in 30 s, UML kills
its stubs and exits with code 1. A second signal of the same number ends
UML at once. SIGHUP is ignored. Releases before T-059 hang or panic on
SIGTERM with SMP: stop them with SIGKILL or a `poweroff` in the guest.

## Programs with threads, a gVisor host, devices of the host

These parts are in `uml-smp` and `uml-smp-bbr3`. Ptrace mode has the lines with
"both".

| Word, or what | Default | Effect |
| --- | --- | --- |
| `uml_threads=N` (`0066`, `0067`) | 1 | the threads of one guest program run at the same time, at most N, and one for each UML CPU. It needs `seccomp=on`. 1: one after the other |
| a gVisor host (`0062`, `0073`), both | on | the kernel runs in a gVisor sandbox (systrap), in seccomp and in ptrace mode |
| `hostdev=PATH[:NAME],...` (`0068`) | off | character devices of the host in the guest, such as a GPU. It needs `seccomp=on` |
| `um_host_free=MB` (`0070`), both | by itself | this much memory of the host stays free: the guest gives free pages and page cache back. Without the word it is 5 % of the smaller of `mem=` and what the host or the limit of its container has, from 128 MB to 1 GB. 0: off |
| the data of a trap (`0063`), both | on | the handler of a `SECCOMP_RET_TRAP` finds the number and the address of the call |
| `/proc/cpuinfo` (`0064`, and `inproc/0143`), all three | on | the model, the clock and the flags of the host CPU. `vendor_id` stays `User Mode Linux`: systemd finds UML by it |
| the memory file (`0065`), both | on | a memfd when no tmpfs is usable |
| network devices (`0071`), both | none | no `dummy0`, `ifb0`, `ifb1`, `bond0`, `tunl0` and the like at boot. `dummy.numdummies=1`, `ifb.numifbs=2`, `bonding.max_bonds=1` and `fb_tunnels=initns` bring them back. `ip link add NAME type ipip` works without them; the old `ip tunnel add` asks `tunl0` and needs `fb_tunnels=initns` |

**Threads.** With `uml_threads=N` the stub process of a program gets one more host
thread when a second guest thread has to wait for it. A host with a limit of
processes (`pids.max`) counts each of them. When the host refuses one, the program
goes on with those that it has, and the kernel asks again after a second.

Turn it on for programs whose threads compute or make system calls, such as a
loader of training data or a compiler with threads. Leave it off for programs
whose threads map and unmap memory all the time: each flush has to stop the other
threads, and how long that takes depends on the host. Measured on 2026-12-24 with
`ncpus=4`, median of 13 runs, the kernels in turn, time for one operation of all
threads together, without and with it:

| Operation, four threads | GitHub runner, 4 CPUs | virtual machine, 5 CPUs |
| --- | --- | --- |
| compute | 952 ns, then 197 ns | 1,226 ns, then 308 ns |
| system call | 7,809 ns, then 1,560 ns | 4,461 ns, then 1,916 ns |
| first write to a page | 23,412 ns, then 8,006 ns | 11,335 ns, then **18,184 ns** |
| `mmap()`, 16 writes, `munmap()` | 382 us, then 173 us | 186 us, then **370 us** |

Give the guest no more CPUs than the host has. With `ncpus=8` on a host with 4
CPUs a program that maps and unmaps memory in 16 threads took 3 to 5 times as
long as with `ncpus=4`, with `uml_threads=1` too: a CPU of the guest that holds a
lock waits for a CPU of the host.

The first write to 64 MiB of new memory became 26 % to 30 % faster on the runner
(`0069`).

**gVisor.** The guest does not look at the memory of its host there: `/proc/meminfo` of the sandbox
shows the memory of another computer. gVisor makes no hole in a file, so neither
free memory nor free disk space goes back to the host. A system call costs about 12 us in seccomp
mode and 64 us in ptrace mode (runsc 20261221.0 on a GitHub runner).

**A host or a container with less memory than `mem=`.** The page cache of the
guest fills `mem=` in the end, and the host then ended the guest. Now the guest
looks at what the host has left: the MemAvailable of the host, and what each memory
limit of its cgroup and of those above it leaves (`memory.max` and `memory.high` of
v2, the limit of v1). It takes free pages of its own out of use until the rest fits
beside the reserve, and gives page cache back when something else on the host needs
memory. `free` in the guest shows less then. Swap of the host does not count. When
the programs of the guest need more than there is, the OOM killer of the guest ends
one of them.

**`hostdev=`.** `ioctl()` and `mmap()` of the device run in the host process of
the guest program, which has the memory of the program at the same addresses. So
the pointers in the arguments are right as they are, and the driver sees one
address space for each program. Read this before you use it:

* **NVIDIA only.** The kernel knows which calls of the NVIDIA driver keep memory of
  the program, and keeps that memory in its place (`cudaHostRegister()` and the
  like). When it cannot, the call fails. A driver of another maker that writes to
  memory after its call has ended can write into memory that has a new owner in
  the guest. `/dev/nvidia-uvm-tools` (for profilers) does that, and is refused.
* **The trust boundary.** `hostdev=` opens the driver of the host to the whole
  guest. Guest code in seccomp mode is one trust domain (`SECURITY.md`): think of
  each program as able to make each `ioctl()` and `mmap()` of the device, with the
  rights of the user of the kernel. The permission bits of the node do not change
  that. A fault in the driver is then a way into the kernel of the host, as with a
  container that has the device. It needs no fault to do harm: a program can hang
  the GPU for all its users. Give a device only to a guest that you would give the
  same device in a container, and name no KVM, FUSE, TUN, disk or input device.
* Two guests with the same GPU are separate as two processes of the host are.
* Without the word no device is open, no FD of one is in the stub, and the
  filter of the stub refuses `ioctl()` and the other calls that `hostdev=` needs
  (`stubfilter-seccomp.c`, `nohostdev`). So one kernel is enough: there is no
  target `uml-gpu`.
* The kernel refuses block devices and the memory of the host (`/dev/mem`).
* The node in `/dev` has the permission bits of the host. When the guest has a
  device of this name itself (`/dev/zero`, `/dev/fuse`), its own node stays: give
  a NAME (`hostdev=/dev/fuse:host-fuse`).
* An `ioctl()` that waits takes no CPU of the guest, and a signal ends it (`0186`). When it
  lasts more than about 10 ms, a change of the mappings of the program can end it, too, and
  the kernel makes it again: a timeout in it then starts again. When as many threads of a
  program as `uml_threads=` are in such calls, its other threads wait: with `uml_threads=1` one
  is enough. A driver that waits with signals off cannot be stopped.
* A terminal of the host (`/dev/pts/N`) needs a NAME, and has another major number in the guest
  (`0187`).
* `uml-inproc` and `uml` have no `hostdev=`.
* An `ioctl()` that makes a file descriptor fails with `EOPNOTSUPP`: the file would
  be in the host process only. So an export of GPU memory as a DMA buffer does not
  work.
* `read()` and `write()` of the device are not there, only `ioctl()`, `mmap()`
  and `poll()`.
* The host needs a limit of 1024 open files or more (`ulimit -Hn`).
* `hostdev_trace` in `/sys/module/kernel/parameters/` prints each call.

`vm/README.md` has the way to a GPU with the disk of podos, and what was tested.

### What `uml-inproc` has more

podvm starts `uml-smp` for one short task, so it stays small and starts
fast. `uml-inproc` is a machine for long work and has the whole `vm.config`. A
consumer that changes from it to `uml-smp` loses:

| What | Not in `uml-smp` and `uml-smp-bbr3` |
| --- | --- |
| File systems | XFS, F2FS, NTFS3, HFS+, NFS (client and server), CIFS, CephFS, virtiofs, fs-verity, fscrypt |
| Disks | RAID, bcache, `dm-verity`, `dm-integrity`, `dm-cache`, `dm-raid`, multipath, VDO, SCSI and the iSCSI target, RAM disks |
| Network | SCTP, TIPC, RDS, L2TP, MPLS, SRv6, multicast routing, AF_XDP, MACsec, team devices, `AF_KEY`, more TCP congestion controls, the conntrack helpers but FTP and TFTP, rare schedulers and actions of `tc` |
| Security | AppArmor, Yama, audit |
| Ciphers | those of `AF_ALG` but hashes and block ciphers, and old ciphers |

The disk of the host can have such a file system: only the guest cannot mount it.

## The COW file of a UML disk

`ubd0=COW,BACKING` opens `BACKING` read-only and writes each change of
the guest to `COW`. The kernel makes `COW` (version 3) at the first boot:

| Part | Offset | Content |
| --- | --- | --- |
| Header | 0 | `struct cow_header_v3`, 4128 bytes, big-endian: magic `0x4f4f4f4d`, version 3, the `mtime` (u32) and the size (u64) of `BACKING`, the sector size (512), the alignment (4096), the format, the path of `BACKING` |
| Bitmap | 4128 rounded up to the alignment (8192) | one bit for each sector of `BACKING`, bit `s % 8` of byte `s / 8`: set means the sector is in `COW` |
| Data | the end of the bitmap rounded up to the alignment | sector `s` at data offset plus `s * 512`; a sparse file |

* The bitmap on disk is the truth for the next boot. The running kernel
  reads the bitmap one time and then uses its copy in memory. A sector
  with data in `COW` and a clear bit on disk reads correctly until the
  power-off, and from `BACKING` after it. ext4 then finds checksum errors.
  Patch `linux-7.4/0047` (T-086) fixes the three paths that left bits
  clear on disk: a request that the I/O thread did not take, a failed
  write, and the offset of a read segment (GitHub #45).
* A `COW` is valid only against the same bytes of `BACKING`. The kernel
  compares the `mtime` and the size in the header with `BACKING` and
  refuses a difference. A changed `BACKING` with the same `mtime` and size
  is not found. GitHub #46 covers the move of a `COW` between hosts.
* Check a `COW` after a power-off, before the next boot:

```sh
python3 -I kernels/linux/boot/cowcheck.py box.cow   # exit 0: "bad=0"; exit 1: bad blocks
```

  `cowcheck.py` counts each allocated, non-zero 4 KiB block of the data
  whose 8 sector bits are not all set. It cannot see a block of zeros. To
  check the file system, copy `BACKING` to `COPY`, run `cowcheck.py COW COPY`,
  which merges `COW` into `COPY`, and run `e2fsck -fn COPY`.
* Test aids of patch `0046`: the boot option `ubd.pipe_sndbuf=BYTES` makes
  the send buffer of the pipe to the I/O thread small, so that the
  requeue path runs. `/sys/module/ubd/parameters/requeues` counts the
  requests that blk-mq sent again, and `cow_unmapped` (patch `0047`) the
  writes whose new bits were cleared again.
* The boot check of each UML target runs `kernels/linux/boot/cow.sh`: three
  boots of one COW file with a small pipe buffer, `cowcheck.py` and
  `e2fsck` after each boot, and a comparison of each file. A kernel without
  patch `0047` fails it.
* `uml-inproc` runs the same check with 2 CPUs. It opens a COW file since patch `0142`, which
  reads the bitmap through a buffer.

## The network of a UML kernel

A UML kernel has the vector network driver (`CONFIG_UML_NET_VECTOR`).
podos checks two transports of it:

| Transport | Host end | Needs | Status |
| --- | --- | --- | --- |
| `bess` | a peer process on a Unix `SOCK_SEQPACKET` socket, one Ethernet frame per message | nothing of the host but a writable directory | supported; podvm's uml rung uses it |
| `tap` | a tap interface of the host | `/dev/net/tun` and `CAP_NET_ADMIN` in the network namespace of the tap (root, or the root of a user namespace) | supported |

The other transports (`raw`, `hybrid`, `gre`, `l2tpv3`) build, but podos
does not check them. `gre` and `l2tpv3` take numeric addresses only:
the static binary has no NSS (patch `0002`).

Linux 7.4 has the fixes for `tap` on an SMP kernel, for the RX header
checks and for the NAPI cleanup of the driver. The kernel of `podos-20261208-766fa28` and before
panics when the guest sets a `tap` interface up (`Kernel mode fault at
addr 0x18` in `vector_net_open`): use `bess` there.

Patch `linux-7.4/0011` repairs what 7.4 leaves: after `ip link set vec0
down` and `up` the TX coalesce timer stayed off, `vector_legacy_rx()`
freed a packet with a bad header two times and read an IPv4 header of
`gre` and `l2tpv3` as data, and `ethtool -S` on an interface that is down
took a lock after memory was released.

It also keeps the network of a `bess` interface over a down and up and over a
reboot of the guest. Two guests cannot have the same `src=`: the kernel log of
the second one says `bess open: src=... is in use by another process`. With an
older kernel:

| Kernel | `src=` given | no `src=` |
| --- | --- | --- |
| `uml-smp` | no network after a down and up, or a reboot | no network after a reboot, when the peer serves one connection at a time |
| `uml-inproc` (it ends at a reboot, with exit code 10) | no network after a down and up, or at the next start | not affected |

Remove the `src=` file on the host before a start of such a kernel, or give no
`src=`.

A `bess` peer that gives the guest a network: `slirp4netns` with
`--target-type=bess` (a user-space TCP/IP stack with NAT, no root). It
makes the socket; start the kernel after the socket exists.

```sh
slirp4netns --target-type=bess DIR/net.sock &
linux ... vec0:transport=bess,dst=DIR/net.sock,src=DIR/uml.sock
# In the guest (slirp4netns defaults): 10.0.2.100/24, gateway 10.0.2.2,
# DNS 10.0.2.3.
ip addr add 10.0.2.100/24 dev vec0 && ip link set vec0 up
ip route add default via 10.0.2.2
```

A relay that copies each frame between a `bess` socket and a tap of the
user also works: the tap stays on the host, and the guest kernel never
opens it.

A `tap` transport:

```sh
ip tuntap add umltap0 mode tap user "$(id -u)"   # as root, once
ip addr add 10.0.0.1/24 dev umltap0 && ip link set umltap0 up
linux ... vec0:transport=tap,ifname=umltap0
```

The boot check (`linux/boot/check.sh`) proves both: `vec0` on `bess`
to `linux/boot/uml-net.py bess` (a peer that answers ARP and ICMP echo
for `10.53.0.1`), and `vec1` on `tap` in a new network namespace whose
kernel answers for `10.53.1.1`. `/init` (`linux/boot/net.c`) gives
each interface an address and must get one ICMP echo reply on each.
`check.sh` makes the namespace with `unshare -n` (root) or `unshare
--map-root-user -n` (this needs `/dev/net/tun` open to the user). If no
namespace can make a tap, it skips `tap` and prints a line;
`UML_TAP=require` makes that a failure. On GitHub-hosted Ubuntu 24.04,
`kernels.yml` turns off the AppArmor limit on user namespaces for the
UML targets.

## The EROFS mount check of a UML kernel

Each EROFS target (`guest.config`, `uml.config`) decodes LZ4, LZMA and
Zstd. `images/build.sh` makes `IMAGE-ARCH.erofs` with LZ4; the unkernel
images `alpine.erofs` and `debian.erofs` use Zstd. DEFLATE stays off: no
published image uses it. An `erofs` line in `/proc/filesystems` does not
prove a decoder. `linux/boot/erofs-check.sh` proves it on a UML kernel:

```sh
kernels/linux/boot/erofs-check.sh UML IMAGE.erofs WORKDIR [ZIG]
```

UML gets the image read-only (`ubd0r=`) and an initramfs whose static
`/init` (`linux/boot/erofs-init.c`) mounts it as erofs, puts a tmpfs
upper over it in an overlay, reads `/etc/os-release`, writes a marker to
the upper layer, reads all of `/bin/sh` (each compressed extent goes
through the decoder), and runs it in a chroot. The unkernel images are
arm64: on an x86_64 UML kernel `/init` reads their `/bin/sh` but does not
run it, and the pass line says `no exec: ELF machine 183`. The check
passes when `/init` prints `PODOS-EROFS-OK`, UML powers off within
`BOOT_TIMEOUT` seconds (default 120), the image keeps its SHA-256, and no
UML process of the run stays. When the kernel logs `algorithm N isn't
enabled`, the check prints `fail: missing decoder: the kernel lacks EROFS
algorithm N (NAME)` and exits with code 3. Without `ZIG` the script
fetches the pinned Zig. The `rungs` job of `release.yml` runs the check
for `uml-smp` and `uml-smp-bbr3` on `alpine.erofs` (Zstd) and
`agent-box-amd64.erofs` (LZ4), and expects exit code 3 for a DEFLATE
fixture.

## The manifest of each Linux target

`kernels/linux/artifact.py` writes `artifact.json` beside the outputs; the
release names it `TARGET-artifact.json` and lists its SHA-256 in
`SHA256SUMS`, so a consumer can pin it. The schema is `podos-artifact-2`, and
`linux/kernel-manifest.schema.json` gives the whole shape (JSON Schema
2020-12); `linux/bootreq.py` holds the rules between the fields. Each
manifest of a release has a `kind`: `kernel`, `library` (LKL), `build`
(`hypervisors/README.md`), `image`, `set`, `wasm_bundle` (`unkernel/`) or
`vm_image` (`vm/`). Releases before
T-085 have `podos-artifact-1`: check one with the scripts of its tag.

| Field | Value |
| --- | --- |
| `target`, `description`, `release`, `arch` | the target, its line of the table above, `uname -r`, the kernel `ARCH` |
| `files` | each file with `role`, `asset` (its release name), `size`, `sha256`. Roles: `kernel` (the boot image), `kernel_elf` (a `vmlinux` beside it), `kconfig`, `package` (a `.deb`), `modules_builtin`, `bench`, `buildinfo`; of LKL also `library` and `headers` |
| `linking` | `static` for a file that runs on the host (UML, LKL), `none` for a kernel image |
| `tuning` | `CONFIG_HZ`, the default TCP congestion control (`bbr` is BBR v1), the zswap compressor and whether zswap is on |
| `boot_requirements` | `kernel` only: what the kernel needs of its host and what its boot check proved (below) |
| `host_notes` | `pvm-host` only (`HOST_NOTES` of the target, `linux/targets/pvm-host.host.json`): the module `kvm-pvm` and its conflicts, the host command line (`pti=off` with `Mitigation: PTI`, `fred=off` on a FRED CPU), `nokaslr` as not necessary, the grade `pvm_vm` |

## What a kernel needs of its host

`boot_requirements` in the manifest of each kernel (T-085) lets a
launcher choose a kernel and a mode from the manifest alone.

| Field | Value and its source |
| --- | --- |
| `cpu_isa_level` | the least CPU that runs the kernel, from the `-march=` or `-mcpu=` of `init/main.o` and `CONFIG_X86_REQUIRED_FEATURE_*`. For a guest it is the CPU that the hypervisor shows |
| `static_release_compliant` | `true`: the program has no `PT_INTERP` and no `DT_NEEDED`, and `check-static.sh` passed for each program of a package. The build stops when one is not static |
| `modes` | one object for each way to run the kernel, from its `.config`. The first is the default. `uml-smp` has `uml-ptrace` (`seccomp=never`) and `uml-seccomp` (`seccomp=on`) |

Each object of `modes`:

| Field | Value and its source |
| --- | --- |
| `mode` | `host`, `kvm-guest`, `pvm-guest`, `tcg-guest`, `uml-ptrace`, `uml-seccomp`, `uml-inproc` |
| `isolation_grade` | `none` (a host kernel), `trusted` (only for a guest that the host trusts: UML and PVM), `untrusted` (a boundary, with a launcher that enforces its own policy) |
| `ncpus_verified` | the CPU counts that the boot check booted, from the kernel log of each boot. Empty: no boot check in this mode. For `pvm-guest` the job `pvm-nested` adds it (`bootreq.py --boot`), in a run that also builds `pvm-host` |
| `trust_note` | UML: who may use one guest. In a `uml-seccomp` guest each local user is root to the guest |
| `ncpus_max` | the most CPUs: `CONFIG_NR_CPUS` with SMP, and 1 for `uml-ptrace` (`os_early_checks()` stops with more) |
| `cmdline` | the words that select the mode: `seccomp=off`, `seccomp=on` |
| `log_line` | UML: the line of the kernel log that names the mode (patch `linux-7.4/0005`), with `{ncpus}`. The init of a guest reads it from `/dev/kmsg` |
| `needs` | what the host must allow (below) |
| `cpu_flags` | flags of `/proc/cpuinfo` that the host needs beside the level: `fsgsbase` and `xsave` for `uml-inproc` (its entry code has `wrfsbase`, `xgetbv` and `xsave64` with no other way), and `fsgsbase`, `rdtscp`, `cx16` of `kvm_pvm` for the mode `host` of `pvm-host` |
| `gvisor` | UML: whether the kernel boots in a gVisor sandbox (`linux/boot/gvisor.sh`, the platform systrap). `null`: not checked |
| `host_tasks` | UML: `process`: the host has one process for each guest process, and in seccomp mode up to 8 more. `process-cpu`: the same with up to one thread for each guest CPU in each process, and up to 32 processes more. At the limit of the host `fork()` fails in the guest (`HOSTS.md`); keep `uml-inproc` away from it (GitHub #67) |
| `memory_file` | UML: `memfd`: the guest memory goes to a tmpfs without `noexec` and with room for `mem=` (`TMPDIR`, `/dev/shm` or `/tmp`), and without one to a memfd |
| `virtio` | a VM guest: the virtio transports that are built in (`pci`, `mmio`, `ccw`) |

`needs` of a VM guest is `kvm` (a `/dev/kvm` on VMX, SVM or arm64 EL2) or
`kvm-pvm` (a `/dev/kvm` of the module `kvm_pvm`). For UML the boot check
measures it. `linux/boot/record.sh` boots each mode again on a host that
refuses one facility (`linux/boot/hostneeds.c`, a seccomp filter that gives
the error of such a host). A facility without which two boots fail is a
need. A launcher tests the same call:

| Need | The call that the host must allow |
| --- | --- |
| `ptrace` | `ptrace()` on a child |
| `seccomp-filter` | one more filter: `seccomp(SECCOMP_SET_MODE_FILTER)` |
| `syscall-user-dispatch` | `prctl(PR_SET_SYSCALL_USER_DISPATCH)`, Linux 5.11 and later |
| `wx-memory` | `mmap()` with `PROT_WRITE` and `PROT_EXEC`, of memory and of the memory file |
| `memfd` | `memfd_create()` |
| `execveat` | `execveat()` of a file descriptor with `AT_EMPTY_PATH` |
| `close-range` | `close_range()`, Linux 5.9 and later |
| `sched-setaffinity` | `sched_setaffinity()` |
| `personality` | `personality(ADDR_NO_RANDOMIZE)` |

`boot/record.sh` writes `record.txt` in the work directory of the boot check,
and `artifact.py` reads it. The record names the SHA-256 of the image that
booted: `dist` stops when it is another one, or when there is no record.
`release-assets.sh` and
`scripts/verify-release.sh` run `bootreq.py --verify`: each kernel manifest
holds and agrees with the `.config` and with
the program. A native x86_64 or PVM guest kernel also boots with KVM when
the user can write `/dev/kvm`. `UML_GVISOR=require` makes a missing sandbox a
failure.

## The manifest of each image

`images/artifact.py DIR RELEASE [--ghcr REPO]` writes
`IMAGE-ARCH-artifact.json` (schema `podos-artifact-2`) for each image in
the assets of the `publish` job of `release.yml`. Fields:

| Field | Value |
| --- | --- |
| `kind` | `image` |
| `target`, `description`, `release`, `arch` | the image (`agent-box`, `agent-box-dev`, `agent-box-browser`, `agent-box-dind`, `host`), its layers, the release tag, `amd64` or `arm64` |
| `linking` | `none` |
| `files` | roles `oci_archive` (`.oci.tar`), `erofs`, `ext4_zst`, `packages` (`.packages.txt`), `buildinfo`, and `rung` (each rung line of the release) |
| `trust` | `trusted_host` (`host`) or `untrusted_sandbox` (`agent-box` and its variants) |
| `oci` | `manifest_digest`: the digest of the image manifest in `index.json` of the OCI archive (it must equal the `OCI manifest` line of the BUILDINFO); `reference`: with `--ghcr`, the tag of the architecture on ghcr.io. `release.yml` pushes with `skopeo copy --preserve-digests` and stops when the tag has another digest. The digest of the index of both architectures is not in the manifest: `release.yml` makes the index after the release |
| `ext4` | the unpacked `.ext4.zst`: `sha256`, `size`, the canonical `mtime` (seconds, `SOURCE_DATE_EPOCH`), `label`, `unpack`. A COW file of a UML kernel is valid against exactly these bytes with this mtime: set it on each host (`images/uml-base.py`). The manifest of the VM disk has the same field |
| `erofs_algorithms` | the compression algorithms of the `.erofs` from its superblock: with `COMPR_CFGS` the bits of `available_compr_algs`; else `lz4` when `ZERO_PADDING` is set (mkfs.erofs sets it on a compressed image), else none |
| `rungs` | the rungs with a rung line in the release: `container`, `kvm`, `tcg`, `uml` (`IMAGE-ARCH-RUNG.json`, a full boot) and `erofs-TARGET` (`IMAGE-ARCH-erofs-TARGET.txt`, the EROFS mount check of the UML kernel `TARGET`) |

## The set descriptor of each architecture

`kernels/sets.py DIR RELEASE` writes `set-ARCH-artifact.json` (schema
`podos-artifact-2`, `kind` `set`) after the image manifests. `PLAN` in
`sets.py` holds each check of the `rungs` job of `release.yml`: the arch,
the rung, the kernel target, the image format, the init mode, the console,
the command line and the name of its rung line. Each `tuples` entry is one
(profile, rung, kernel, format) of `PLAN` for each image of the
architecture:

| Field | Value |
| --- | --- |
| `profile`, `rung`, `kernel`, `format`, `trust` | the image, the rung (`kvm`, `tcg`, `uml`, `pvm`), the kernel target, `ext4.zst` or `erofs`, the trust class of the image |
| `init`, `console` | `image` (the systemd of the image) or `podvm` (an initramfs `/init` that mounts the image under a tmpfs overlay); the console of the check |
| `status` | `qualified` (the release holds the rung line), `unqualified` (no check, or no rung line: for example `kvm` on a runner without KVM, `pvm`), or `incompatible` |
| `erofs` | `erofs` format only: `algorithms` of the image, `decoders` of the kernel, `compatible` and the `missing` decoders. A pair with a missing decoder is `incompatible`; with a rung line too, `sets.py` stops with exit code 3 |
| `proof`, `evidence`, `cmdline`, `kernel_asset`, `image_asset` | `qualified` only: `boot` (`images/boot/check.sh`) or `erofs-mount` (`linux/boot/erofs-check.sh`), the rung line, the command line of the check (`podos.verify` makes the image print its line and power off; `DISK`, `IMAGE` and `INITRAMFS` stand for the files), the assets of the pair |
| `reason` | not `qualified`: why |

`kernels` maps the asset of each kernel of `PLAN` that the release
holds to its capabilities, which `sets.py` reads from the `TARGET-config`
asset (its SHA-256 must match the kernel manifest):

| Field | Value |
| --- | --- |
| `target` | the kernel target |
| `erofs_decoders` | `null` without built-in EROFS (`EROFS_FS=y`); else the decoders from `EROFS_FS_ZIP` (`lz4`), `EROFS_FS_ZIP_LZMA` (`lzma`), `EROFS_FS_ZIP_DEFLATE` (`deflate`) and `EROFS_FS_ZIP_ZSTD` (`zstd`), in the order of the EROFS algorithm numbers. An empty list: uncompressed images only |
| `ikconfig` | `proc` (`IKCONFIG=y` and `/proc/config.gz`), `embedded` (`IKCONFIG=y`, in the image only), `module` or `none` |

`files` holds the members: the kernel and image assets of the
`qualified` tuples, each with its role, size and SHA-256. `set_digest` is
the SHA-256 (64 lowercase hex digits) of the canonical JSON of the
members: a list of `{"asset": NAME, "sha256": HEX}`, one per member,
sorted by `asset`, written with sorted keys, no spaces (separators `,`
and `:`) and ASCII only. Example:
`[{"asset":"native-x86_64-bzImage","sha256":"..."},{"asset":"uml-smp-linux","sha256":"..."}]`.
The size, the role and the tuples are not in the digest: the signed
`SHA256SUMS` covers the descriptor itself.

`sets.py --verify DIR` checks each `*-artifact.json` of `SHA256SUMS`:
each file has the SHA-256 of `SHA256SUMS` (and its size when `DIR` holds
it), each set digest recomputes, each `qualified` asset is a member, and
each EROFS compatibility recomputes and agrees with the image manifest
and the `kernels` table. `scripts/verify-release.sh` runs it.
`scripts/manifests-test.py` (`scripts/check.sh manifests`) holds the table
tests.

## The LKL library

`lkl/build.sh` builds the Linux Kernel Library for x86_64 musl with the
pinned LLVM, `HZ=100` (`lkl/lkl.config`), against a musl sysroot of the
pinned Debian snapshot. The source is Linux 7.4 of kernel.org (`lkl/pin.env`)
with the patches of `lkl/patches/`. `lkl/linux` has no tree after 6.18, so
`0001` is its port to 7.4: the library of `lkl/linux` at `LKL_COMMIT`, with
the changes for 7.4 and musl. `0002` to `0004` are repairs of podos and of
LKL. When `lkl/linux` has a new commit, `scripts/check-patches.sh lkl` says so.

The step `smoke` links `lkl/smoke.c` static against `liblkl.a`, boots LKL in
the process and calls `getpid` (pid 1). The step `check` (`lkl/check.sh`)
builds the tests of LKL as static programs and runs them with no root: boot
(files, epoll, threads), a disk with ext4, btrfs, XFS and VFAT, and the
network in one kernel and between two kernels. It needs `mkfs` for the four
file systems. `virtio-race.c` then counts lost wake-ups of a virtio device, and
`kallsyms.c` compares the names of `/proc/kallsyms` with the symbols of the program.
The names of data are not in it: `lkl.o` moves the data when a program links it. The release has
`lkl-liblkl.a` (no debug info), `lkl-headers.tar.gz`, `lkl-config`,
`lkl-BUILDINFO.txt` and `lkl-artifact.json` (roles `library`, `headers`;
`linking` `static`). No `liblkl.so`. A consumer links with
`clang --target=x86_64-linux-musl -static ... liblkl.a`.

## Smoke test of the unkernel bundle

`unkernel/smoke/smoke.sh` boots the bundle with the Debian image under Node
(upstream `js/cli.ts`), with a host directory on kw9p. It checks that
`uname -r` ends in `-podos`, that a load through a pointer with a tagged
top byte works (`smoke/tbi.c`, kwemu top-byte-ignore), and that a file the
host makes shows in the guest in less than 200 ms (`smoke/lag.c`,
`negtimeout=0`). Then `unkernel/smoke/forms.sh` boots `unkernel.wasm` (32-bit
memory) and `unkernel64.wasm` (64-bit memory), each with one CPU and with
two. `unkernel/OPTIONS.md` has the options of the bundle and what each costs.
`unkernel-artifact.json` (`unkernel/artifact.py`) names the variants of the
bundle: the width of the memory, its limit, the most CPUs and the SHA-256.
`unkernel-sdk.tar.gz` holds the JavaScript SDK that fits this kernel: take both
from one release. `unkernel/smoke/sdk.mjs` checks that they fit, and that a
kernel for another SDK is refused with one line.

## Fragments

| Fragment | Targets | What |
| --- | --- | --- |
| `host.config` | `pvm-host`, `native-*` | what a host kernel has on every architecture: modules, KVM-host needs, cgroups, namespaces, `/proc/config.gz`, the VPS boot drivers (e1000, e1000e, ahci, sd_mod, nvme), overlay, fuse, vsock, virtiofs and erofs built in, the built-in tuning |
| `host-x86.config`, `host-arm64.config` | `pvm-host`, `native-x86_64`; `native-arm64` | KVM (x86_64: both vendor modules, ata_piix and the mitigations of `PVM-SECURITY.md`; arm64: built in) |
| `native.config` | `native-*` | after the host and guest fragments: the host kernel is also a direct-boot guest (`-podos` local version, an initramfs) |
| `netfilter.config` | `pvm-guest`, `tcg-*`, `native-*`, `uml*` | netfilter, conntrack, NAT and WireGuard built in, for Docker, Incus and nftables in a guest: IPv4 and IPv6 rules of xtables on nf_tables and the legacy tables, `ipset`, policy routing, macvlan, ipvlan, vxlan, HTB, TBF and BPF on `clsact`, IPVS, XFRM with ESP, `nf_tables` for a bridge and for a device, AF_XDP and netkit |
| `programs.config` | `pvm-guest`, `tcg-*`, `native-*`, `uml-smp*` | what else the programs of a consumer need (T-190): Btrfs, device mapper (crypt, snapshot, thin, verity), nbd, fs-verity, CUSE, the AF_ALG sockets, `kcmp()`, task accounting |
| `guest.config` | `pvm-guest`, `tcg-*`, `native-*` | the devices of podvm's machine tier (virtio-blk, virtio-net, virtio-serial, 9p over virtio, vsock), no modules, an initramfs, `/proc/config.gz`, the EROFS decoders LZ4, LZMA and Zstd, the built-in tuning of PodUtils/podos#1, `userfaultfd` and `CHECKPOINT_RESTORE` for CRIU, `inotify`, loop devices, high-resolution timers, 9p over vsock, no audit |
| `pvm-guest.config` | `pvm-guest` | Firecracker devices: virtio-mmio with devices on the command line, 8250 serial without the IRQ probe, i8042 |
| `tcg.config` | `tcg-*` | leave out what only real hardware needs |
| `tcg-ARCH.config` | `tcg-ARCH` | the platform devices of the QEMU machine (`tcg-arm64`, `tcg-riscv64`, `tcg-loongarch64`: the generic ECAM PCI host bridge of the device tree) |
| `uml.config` | `uml*` | static link, no modules, `ubd`, `hostfs`, the vector network driver, the file systems of podvm's images (EROFS with LZ4, LZMA and Zstd), containers (cgroups with `cpu.max` and cpusets, fanotify, namespaces, seccomp, Landlock), 802.1Q and bridge VLAN filtering (with `netfilter.config`), THP `always` (patch `linux-7.4/0030`) |
| `uml-smp.config` | `uml-smp`, `uml-smp-bbr3` | `SMP` for seccomp mode (`NR_CPUS=8`) |
| `uml-distro.config` | `uml-smp` and `uml-smp-bbr3` | the part of `vm.config` that costs little: `ipset`, IPVS, routing by rules, tunnels, traffic control, LVM and encrypted disks, zram, FAT, exFAT and Btrfs. The section "What `uml-inproc` has more" has the rest |
| `uml-stub.config` | `uml-smp` and `uml-smp-bbr3` | `UML_HOST_FREE` (`um_host_free=`) |
| `uml-hostdev.config` | `uml-smp`, `uml-smp-bbr3` | `UML_HOSTDEV` (`hostdev=`) |
| `bbr3.config` | `uml-smp-bbr3` | `TCP_CONG_BBR3=y`; the default congestion control stays `bbr` |
| `btf.config` | each Linux target | BTF (`/sys/kernel/btf/vmlinux`) from the DWARF of the build; `build.sh` strips the DWARF from each shipped ELF file, and a `.deb` target ships no `-dbg` package |
| `bpf-ext.config` | each Linux target but `uml*` | sched_ext and BPF LSM (`bpf` in the default LSM list), with securityfs, kprobes and BPF events (no function tracer on `tcg-*`) |
| `pvm-host.config` | `pvm-host` | `KVM_PVM=m` with the KVM vendor modules, TSA and VMSCAPE mitigations, the fleet's boot devices and the tuning |

Under TCG the emulator is the boundary, so podvm may pass
`mitigations=off`. Kconfig lets a fragment turn `CPU_MITIGATIONS` off on
x86 only; the arch fragments turn off the compile-time mitigations that
Kconfig offers (`EXPOLINE` on s390x).

## The unkernel patch series

`unkernel/patches/unkernel/` applies on the pinned upstream commit with
`git am`. `unkernel/patches/linux/` joins upstream's own kernel series
(`kernel/patches/linux/series`), so upstream's `kernel/build.sh` applies it
after its own patches. `unkernel/fragments/podos.config` is merged into
the UP and the SMP kernel through `KW_EXTRA_FRAGS`.
`unkernel/patches/README.md` gives the origin, the licence and the
reproducer of each patch. Each kwemu patch from podvm joins
`unkernel/patches/unkernel/` with its measurement.

## uml-inproc

`uml-inproc` (`CONFIG_UML_INPROC`, T-095) has no stub and no ptrace. The
guest kernel and the guest memory are one shared file, mapped in each host
process. A guest address space is a host process. A system call is a jump
from a rewritten instruction to the kernel on the same host thread. The
private memory of a program is memory of its host process, so a page fault,
a copy on write and a fork run at the speed of the host.

**Trust.** Guest programs and the guest kernel are not protected from each
other: each program can read and write the guest kernel and each other
program, and it has the rights of the host user that runs the kernel. Use
one guest for one person, one agent or one job, and run it as a user with no
other rights. The guest has no address space randomization. The manifest
says this in `trust_note` of the mode.

The release `vm-20261218-b1258e1` has the kernel of version 10 of the series,
the author's 0001-0012 in `inproc/` (SHA-256 of `linux`
`ee8373f54b1eee3b4d1207052952e5e51c3b55650d148c53c38ced06cd8da08e`). The
release `vm-20261218-b15ffec` has version 9 (SHA-256
`6c05c6b584c45276ef879eb818e09de75fa358a33ac089d0ca4811856a83a161`). The
notes of each release give the tests and the known limits. While a version
of the series is not released for use by its author, a `HOLD=` line in
`linux/targets/uml-inproc.env` keeps the target out of `all` in
`kernels.yml`, and so out of each release. Version 10 has no `HOLD=`. A
build by name always works: `kernels/linux/build.sh uml-inproc all`.

`linux/inproc-split.py TREE BASE HEAD OUT` cuts the finished tree into the
patches of `inproc/`, one for each part, and checks that they give the same
tree. The series compiles as a whole only.

`boot/check-inproc.sh` is its boot check. Each memory test of it found a
fault of this kernel that lost memory or ended the machine:

| Check | Rule |
| --- | --- |
| `guestpages` | a page of private memory that the kernel took over keeps its contents while memory is compacted, also in a forked child |
| `cowprot` | a write of a parent during `mprotect()` does not reach its forked child |
| `unmap2` | two threads that unmap at once lose no private memory |
| `growmap` | a mapping of a file that grows and moves with `mremap()` leaves no page that counts as mapped (patch `inproc/0121`) |
| `around` | a program that unmaps a page below and a page above the kernel in one call does not unmap the kernel (patch `inproc/0123`) |
| `chunk` | a page of a program file that the kernel took over, and that was given back, is not mapped any more (patch `inproc/0123`) |
| `swapped` | a page of a program file that the program wrote and that went to the swap keeps its contents (patch `inproc/0124`) |
| `hugezap` | a huge page of a memfd is not mapped any more after it was freed (patch `inproc/0122`) |
| `standstill` | a guest CPU that spins for ever with interrupts off: the kernel names the function, and the machine ends with exit code 13 (patch `inproc/0126`) |
| `stophandoff` | the host stops the process that a guest CPU leaves for 30 s, in the middle of the hand-over, at two places: the kernel says that the host holds up a CPU, and the guest lives (patch `inproc/0126`) |
| `helddisk` | the host holds the file of the disk while 80 programs write to it: they wait, and the clock of each guest CPU goes on, and no read waits (patches `inproc/0132` and `0141`) |
| `diskerror` | the host refuses writes behind the middle of the disk: the program that wrote gets the error, and below it each write is done (patch `inproc/0132`) |
| `batch` | three reads in one `io_submit()`, and the host has only the last one in its cache: all three end (patch `inproc/0132`). It needs `strace` on the host |
| `diskfull` | the host has no room, and eight programs wait with their writes: a discard goes before them (patch `inproc/0132`). It needs `strace` on the host |
| `remote` | a huge page of a memfd, or of a file on ext4, that was freed while no guest CPU ran its program is not mapped any more when the program goes on (patch `0100`) |
| `refill`, `upper`, `low` | memory that a program gave back is gone, also behind the upper page tables and at the lowest address (as in `uml-smp`) |
| `forkcow` | memory that processes share after a fork counts one time |
| `badframe` | a bad signal frame ends the program, not the machine |
| `nxjump`, `nxjump limit` | a jump into a private, a shared and a memfd page without exec permission gives SIGSEGV, also in a program under a memory limit, and in its heap (patches `inproc/0128` and `0150`) |
| `bigrange` | `MAP_POPULATE`, `mlock()`, `MADV_DONTNEED` and `munmap()` of 384 MiB, and `mmap(MAP_FIXED)` over that much in use, do not hold up the two CPUs (patches `inproc/0130` and `0149`) |
| `populate` | the host fills the pages of `MADV_POPULATE_WRITE`; `mlock()` of memory with no access is an error, and `MLOCK_ONFAULT` fills nothing (patches `inproc/0133` and `0146`) |
| `swapwin` | a page of a program file on its way to the swap never shows the bytes of the file (patches `inproc/0129` and `0145`; `um.test_unmap_us=` holds reclaim for this check) |
| `gsinsn` | system calls work after `mov $0, %gs` and after `wrgsbase` with an address that is not mapped (patch `inproc/0148`) |
| `turns` | the host makes no more threads and processes, all the time or each 20 ms anew: each thread of 12 programs with 8 threads goes on, `fork()` and `exec` fail with an error, and who spins for the owner of a mutex does not keep the thread that this owner needs (T-099, T-209, patches `inproc/0150` to `0152`) |
| no process left | the host makes no more processes and ends those of the guest: exit code 15, and the last line names the limit (patches `inproc/0139` and `0147`) |
| `badbuf` | 17 system calls with a buffer that ends at a page with no access: each one returns, with all bytes up to the bad one or with EFAULT, as Linux on x86 does (T-272, patch `inproc/0154`) |
| `moveback` | when `mremap()` finds no memory for a page table, the private memory of the program is at its old address again (T-167, patch `inproc/0153`) |
| `oddflags` | 8 programs that set the alignment check flag, the direction flag or NT, with faults, calls and forks: the machine goes on (T-181, patch `inproc/0120`) |
| `stacks` | root can read the kernel stack of another process, and SysRq-T lists all tasks |
| `ubd.dirty` | the kernel writes the map of the changed parts of its disk, which `vm-state` needs (patch `0049`). After a growth its line still names the first process (`grow.sh`, patch `inproc/0125`) |
| `aged` | all that the machine takes from its host fits into `mem=`, also with its free memory in pieces of 64 KiB (`host-memory.py`) |
| `short` | a host that stays short of memory: the guest loses no small program, and the machine goes on |
| `textpatch` | a program whose system calls the kernel has rewritten does what its file says, from each way in: `boot/textpatch.c` and `boot/textpatch2.c` list the 26 cases (T-127, T-128, T-129) |
| `stopgo` | all host processes stop and go on many times; nearly all memory keeps its contents (`fill`). One boot without and one with the random addresses of the host (`noperso.c`) |
| `rseq` | no host thread keeps an `rseq` area (`rseq-look.py` asks the host). A host with a 7.x kernel ended the machine for it |

**The disk of uml-inproc.** No guest CPU waits for the disk of the host (patch
`inproc/0132`). The host holds a writer back when it has too many dirty pages, and
that wait takes no signal. A guest CPU that wrote by itself then heard no interrupt,
and the machine stood still until the disk had caught up. Now a guest CPU writes only
with `RWF_NOWAIT`. XFS and btrfs of Linux 6.1 and later take that for writes. ext4,
tmpfs and overlay (Google Colab, containers) refuse it, and each write goes to one of
six host threads.

That costs time for each small commit. Medians of four rounds in turns, a kernel
without the patch against one with it, 4 guest CPUs on 4 host CPUs, overlay,
`barrier=0`:

| Load | Without | With | Ratio |
| --- | --- | --- | --- |
| `pgbench`, 1 client | 1428/s | 1427/s | 1.00 |
| `pgbench`, 4 clients | 3312/s | 3543/s | 1.07 |
| SQLite, one insert for each commit, 1 process | 1618/s | 1137/s | 0.70 |
| the same, 4 processes | 4268/s | 3194/s | 0.75 |
| `pg_test_fsync`, `fdatasync` of 8 KiB | 176,888/s | 111,942/s | 0.63 |
| 4 KiB and `fdatasync()`, 1 process | 32,814/s | 22,015/s | 0.67 |
| the same, 4 processes | 101,844/s | 55,332/s | 0.54 |

These numbers are without `inproc/0141` (a queue of its own for reads). In three more
rounds in turns that patch gave SQLite 1.31 (1 process) and 1.13 (4 processes),
`pg_test_fsync` 1.31, and `pgbench` 0.96 of what `inproc/0132` alone gave. On a host
with a quota of as many CPUs as the guest has, SQLite makes half of the commits that this kernel
could make with writes of its own (T-221 has the table and the plan).

The write into the page cache of the host takes 3 to 4 us, and to hand it over
takes as long again. An idle machine took 2.9 % of one CPU without it, and 3.4 %
with an earlier form that always looked for 200 us. `um.disk_poll_us` (200) is how long a thread looks for the next request at
most.

While the host held the file of the disk for 99 s, the kernel without the patch let
in 3 of 18 logins, and a clock stood still for 98 s. With it 42 of 42 came in, the
slowest in 0.7 s, and the longest gap of a clock was 0.27 s.

**System calls.** A `syscall` instruction traps (SIGSYS), which costs about
1.3 us. When a site has trapped 16 times within a second, the kernel puts a
jump into its copy of the program (patch `0114`). `/proc/inproc_sites` lists the
last 2048 rewritten sites, and `/proc/inproc` sites that keep the trap, with
the reason. The rules:

* No byte after a `syscall` changes. The jump replaces one whole instruction of
  5 bytes or more before it. Code that enters at any other instruction runs
  the old bytes and traps. The decoder must come to the replaced instruction
  from each of 15 bytes in a row, so that it is one instruction for sure.
* Else the `syscall` becomes a short jump into dead bytes near it. All other
  sites keep the trap.
* A rewritten call keeps the flags, as the instruction does (patch `0120`). The
  kernel itself never runs with the alignment check or the direction flag of a
  program: up to `vm-20261218-b1258e1` a program that set the alignment check
  could end the machine.
* `rt_sigreturn` always keeps the trap, because unwinders know a signal frame
  by the 9 bytes of that call. A signal with its handler costs 3.7 us instead
  of 1.7 us (glibc) for that.
* Only a mapping that runs the program has the changed text (patch `0118`).
  `read()`, shared mappings and mappings to read give the bytes of the file. A
  static program that maps the text of another one, as `valgrind` does, gets
  the bytes of the file until system calls trap in that mapping.
* `ptrace`, `/proc/PID/mem` and core dumps give the bytes of the file, and a
  debugger steps through the program as its file has it (patch `0119`).
* The releases up to `vm-20261218-b1258e1` have none of these rules. A tool
  that read a program through `mmap()` after the program had run could store
  changed bytes: `git hash-object -w` did. Compare such objects with the file.
* Known limits (T-127): a program that reads, copies or checks its own code in
  memory finds the jumps, and so does a tool with a dynamic loader that maps
  programs to translate them (DynamoRIO, Pin). A shared library or PIE that
  takes the end of its own text away gets a SIGSEGV. For these, start the guest
  with `uml_patch=0`: it switches the rewriting off for the whole guest, and
  each system call then costs about 1.3 us more.

**Memory.** The kernel thread `um-memory` keeps all that the machine takes
from its host within `mem=`, and it gives memory back when the host gets
short: free pages, then page cache. It leaves an eighth of the host's memory
free, at most 900 MiB, the reserve (`um.host_low=MIB` sets another value).

* What the host has left is the least of `MemAvailable` in `/proc/meminfo` and
  of what each memory limit of the cgroup leaves, also of the cgroups above it:
  `memory.max` and `memory.high` (v2), `memory.limit_in_bytes` (v1). Page cache
  in the cgroup counts as free (`inactive_file`, `active_file`,
  `slab_reclaimable`). The memory file of the guest on a tmpfs does not.
* Swap that the cgroup may still use (`memory.swap.max`, v2) is room: page cache
  goes back, but no program is ended. It is no room when it is full, or when it
  is slow: all programs of the cgroup have stood still for 10 % of the last ten
  seconds (`full avg10` of `memory.pressure`). The swap of a host without a limit
  for the guest does not count, because other programs would go to it.
* The host ends a program at `memory.max`. At `memory.high` it only slows the
  guest down: page cache goes back for it, and the guard ends no program.
* When nothing more goes back, the guard ends one program at a time, and only
  when the programs of the guest have grown since the host last had its reserve:
  by a quarter of the reserve, or by half of what the host has left when that is
  less. It ends the program that has grown. When that one had grown by little of
  what is missing (a fork bomb), others of its session go with it, the newest
  first, until half of what is missing comes back. A program that has started
  another one (a shell, `make`) goes only when it has grown much itself. A crowd stays to blame for ten
  seconds: each time that it comes back, twice as much of it goes. While 4 MiB in a second still go back, the programs wait and nobody is
  ended, unless the host has less than 32 MiB left.
* Files in a tmpfs and shared memory do not come back when a program ends. When
  they have grown on a short host, the file that has grown gets no more room: a
  write gives `ENOSPC`, a touch of shared memory `SIGBUS`. Growth is counted for
  each file from the time when the host was last above its reserve. A file must
  have a quarter of all growth, and 16 MiB. This begins when less than half of
  the reserve is left and page cache cannot help. When a quarter is left,
  16 MiB are enough, and a file that is new since then gets 1 MiB, or nothing when
  an eighth is left. A program that touches some new pages of older shared memory
  gets them. The kernel log has one line for each file: `um-memory: the host is
  short of memory: no more room for a file in shared memory (inode N) ...`.
* What waits in pipes and sockets is memory of the guest kernel. When that has
  grown on a short host, the guard ends the program that has most of what is new
  there. What is in a pipe counts for who can write to it, not for a slow reader.
  Nobody is ended when pipes and sockets explain less than half of the growth.
* Limit: when more than four programs share the open files of such pipes, nobody
  is ended for them.
* Host threads that carry no guest CPU read the files of the host
  (`arch/um/inproc/eyes.c`). A slow host holds up no guest CPU with them. When the
  guard is busy and the host falls to half of the reserve, one of these threads
  stops the programs that take memory.
* These are five threads. A host that leaves less than 256 processes to the kernel
  gets none of them, and a guest CPU reads the files, as with
  `um.guard_threads=0`. A read that the host holds up then holds up that CPU, and
  no thread stops the programs while the guard is busy.
* When the guest itself has used up `mem=` and the host has room, the largest
  program is ended, as Linux does it. When both are short, the one that has grown.
* A crowd (a build, a fork bomb) is judged by its session: the session that has
  grown most loses programs, not a new small service beside it. When a child
  writes to memory that a fork left shared, no single program shows growth. Then
  the guard compares what each family of forks has by share, in all, and ends the
  youngest large program of the family that has grown most. When its programs are small,
  the session with most forked memory loses programs. When nothing of this explains
  the growth, the largest program is ended, and the kernel log says so.
* A program with a negative `oom_score_adj` counts for less, in proportion to
  its own size: with -500 for half. A program with -1000 stays.
* A guest that starts on a host without the reserve has 384 MiB for its
  services. What its programs take above that is growth.
* When only others on the host take the memory, the guest gives what it can.
* Memory can be free and in no free list: up to an eighth of `mem=` in the lists
  of the guest CPUs, and up to 128 MiB on its way to the host. The guard counts
  it as free. The OOM killer of Linux takes it back before it ends a program.
  Free memory that the host still holds does not make the guest full: programs
  that take memory wait while it goes back, and none is ended for it.
* Of the programs that forked, the guard asks the host what each one shares: all
  large ones (16 MiB and more), for up to a second, and as many small ones as fit
  into 50 ms. It reckons the other small ones. Growth must be larger than the error
  of that number, and when it may be that error, all are asked.

`/proc/inproc_memory` shows the numbers in the guest. Its first line is for
programs, and the text of the others can change. For the host, the file
`UML_DIR/UMID/memory` has the same line, of 128 characters:

```text
state=grown host_mib=512 reserve_mib=900 guest_mib=2100 ended=1 last=213:python3
```

| `state` | Meaning |
| --- | --- |
| `ok` | the host has its reserve |
| `short` | the host is short, and the guest has not grown |
| `grown` | the host is short, and programs, or files in a tmpfs, of the guest have grown |
| `full` | the guest has used all of its `mem=` |

`host_mib` is what the host has left, `ended` the number of programs that the
guard has ended, and `last` the PID in the guest and the name of the last one.

`boot/check-guard.sh IMAGE WORKDIR ZIG [TEST...]` tests the guard against a host
of any size: `guard-host.py` puts its own files over `/proc/meminfo` and
`/sys/fs/cgroup` in a user namespace. `GUARD_REAL=docker` or `cgroup` takes a real
limit and the OOM killer of the host. `boot/guard-tests*.txt` have the tests.
`boot/guard-cost.sh` runs the same work with two kernels and prints the times.
Two words are for the tests only: with `page_reporting.hold_ms=N` free memory
stays away for N ms longer on its way to the host, and with
`um.slow_shares_ms=N` a look at the shares of a program takes N ms longer.

* The `oom_score_adj` of a program also sets that of its host process: 0 is
  500 (`um.oom_score_adj=N` sets another value), -1000 is 50, 1000 is 1000.
  Init and the first process keep the one that the kernel was started with.

`vm.config` holds what the kernel of a cloud VM has and is no hardware.
