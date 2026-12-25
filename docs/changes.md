# What changes for a consumer

The release notes start with the section of their release: `kernels/release-assets.sh`
takes "podos releases", `vm/release-assets.sh` takes "vm releases". After a release,
start each section again with an empty list. There is no compatibility with older
names and options: move to the newest release.

## podos releases

Changes since `podos-20261216-ad0aa94`.

### Update for these faults

* **`uml`, `uml-smp`, `uml-smp-bbr3`: a program could read and change memory of
  other programs of the guest, and could see wrong contents in its own.** Closed
  (T-169). No setting helps an older kernel.
* **`uml`, `uml-smp`, `uml-smp-bbr3`: root in the guest could mount each directory of
  the host that the user of the kernel can reach.** Closed (GitHub #77). The host now
  names each shared directory, and nothing leaves it.
* **`uml`, `uml-smp`: a power-off by SIGTERM or SIGINT could lose the last writes**,
  when the guest has no program `/sbin/poweroff` that works. Closed (T-113). With an
  older kernel, run `sync` in the guest first.
* **`uml`, `uml-smp`: a disk request could wait up to 18 s.** Closed (T-111).
* **`uml`, `uml-smp` on gVisor: a device could stand still for good**, because gVisor
  signals before the event is there. Closed (T-202, `linux-7.4/0126`).
* **`uml`, `uml-smp`: a program with threads could die with SIGSEGV, or get EFAULT from a
  system call, while one of its threads made a fork.** Closed (T-231).
* **`uml`, `uml-smp`: `ethtool -S` on the network device under traffic could stop the guest
  for good.** Closed.
* **`qemu-pcid` 11.1.3 could run old code after `INVLPG` of a large page**, and the
  user-mode emulators could crash when a thread ended while another one unmapped code.
  Closed in 11.2.0.
* **`pvm-host` is not in this release.** Do not run a guest that you do not trust on
  the `pvm-host` of an older one: it can stop the host (T-116).

### What you must change

| Before | Now |
| --- | --- |
| with no `hostfs=`, the guest could mount all | nothing is shared until the host names it: `hostfs.NAME=DIR` for each directory (the guest mounts `/NAME`), or `hostfs=DIR` for one tree. `hostfs=/` shares all |
| a shared directory with a symbolic link in its path, or one that leads out of the share | a full path with no link. A link out of the share fails with `Too many levels of symbolic links`. Give the target a share of its own |
| a reboot with `noreboot` ended with 0, a panic with 134 or a signal | 10 is a reboot, 11 a panic, 14 "the host refuses what this mode needs", 15 "the host has too little" (`kernels/HOSTS.md`). With 14 and 15 one line `um: host:` says what and why |
| tests of the host in a launcher, a formula for `ncpus=` and for `mem=` | `KERNEL --check-host` answers in less than a second. With no `ncpus=` the guest gets the CPUs that the host gives, also under a quota |
| `TMPDIR` had to be a tmpfs without `noexec` | the kernel looks for one, and else takes a memfd |
| a separate kernel or a patch for gVisor and for a GPU | `uml-smp` runs in a gVisor sandbox. `hostdev=` gives the guest an NVIDIA GPU of the host. Tested on one Tesla T4 (`vm/README.md`, T-153) |
| `seccomp=on` for `uml` | `uml` has ptrace mode only (T-160). Use `uml-smp` with `seccomp=on` |
| Linux 7.3.7 in file names and in `uname -r` | 7.4. LKL stays on 6.18. `uname -v` starts with `#1.MARK`, a digest of what podos puts into the build, and the version of a `.deb` ends with it: `7.4.0-podos-1.MARK` |
| `qemu-11.1.3-*`, `firecracker-1.18.0-*`, `r64m-0.2.0-alpha.1-*` | `qemu-11.2.0-*`, `firecracker-1.19.0-*`, `r64m-0.2.0-beta.2-*` |
| the schema `podos-artifact-1`. `pod-release` of podcrates and what uses it cannot read the new one yet (T-157) | `podos-artifact-2`, with `kind`: `kernel`, `library`, `build`, `image`, `set`, `wasm_bundle` or `vm_image` |
| `vcpus_max` and `uml.*` in a kernel manifest | `boot_requirements.modes[]` with `mode` (the first one is the default), `ncpus_max`, `log_line` and `trust_note` |
| the npm package `unkernel`, or an older SDK, with a new `unkernel.wasm` | `unkernel-sdk.tar.gz` of the same release: move both together |
| `kw.cache=build` | a size from 9 to 24, or no word |

### New

* `uml-smp`: `uml_threads=N` lets the threads of one program run side by side. It is
  experimental: read "Threads" in `kernels/README.md` before you use it.
* `uml-smp`: system calls and `fork` are 4 to 9 % faster, a pipe with more than one CPU up to
  29 % (T-217).
* Each kernel: a program under `memory.max` with room in the swap is no longer killed
  while the kernel makes a huge page (T-215). A real OOM kill of a cgroup comes up to
  0.32 s later.
* `uml`, `uml-smp`: a `sync` waits only for its own data, and not for what the host has
  collected: at most 15 s where it took 55 s, on a disk of 40 MB/s (T-202, `ubd.hold=`).
* `uml`, `uml-smp`: page cache goes back to the host when it gets short of memory
  (`um_host_free=`). A disk of the guest grows while the guest runs.
* The UML kernels have a tick of 4 ms, not 10: beside busy CPUs a login takes a third of
  the time.
* The heap and `.bss` of a program can no longer be run as code in the UML kernels, as on
  each x86 kernel (T-171).
* The guest kernels have the options that Docker, k3s, Incus, LVM and eBPF tools ask
  for (T-190).
* `agent-box-dev`: Node.js 26.14.0 has the API `Temporal`.
* The bundle for the browser has `unkernel64.wasm`, the image `web` with its snapshot,
  and Ubuntu, Arch and Alpine as systems.

## vm releases

Changes since `vm-20261218-b1258e1`. The kernel is Linux 7.4 now.

### Update for these faults

* **A program could see old or wrong contents in shared memory, in a mapped file and
  after huge pages** (T-168, T-169). A program that read a mapped program file
  and wrote it out again could store changed bytes (T-128): check binaries that were
  copied in such a machine. `echo deny >/sys/kernel/mm/transparent_hugepage/shmem_enabled` makes the
  fault rare in an older kernel, and does not close it.
* **Root in the machine could mount each directory of the host** that the user of the
  kernel can reach. Closed: see "podos releases".
* **The machine could stand still for a minute, or for good, while the host held back
  writes to its disk** (T-207). A host with a low `vm.dirty_ratio`, such as Google Colab,
  did that under a small database. Closed: no CPU of the guest waits for that disk.
* **The machine could stand still or end (exit 139) when many processes start and end**
  (T-099, T-120, T-122), and a program could end it with one instruction, a debugger with
  one step (T-129, T-193). Closed, but for one rare instruction (`kernels/README.md`).
* **Static programs with musl could die with exit 132 or 139** (T-127,
  PodUtils/podnet#1029). Closed: take `uml_patch=0` out again.
* **passt: a connection, such as a login, could stand still for a minute or more**
  beside busy CPUs. Take the new `passt-linux-*` also for an older machine: its command
  line is the same.

### What you must change

| Before | Now |
| --- | --- |
| `colab.seed=DIR` or `podos.hostseed=DIR` | the share `hostfs.seed=DIR` is the seed (`vm/SEED.md`) |
| `hostfs=DIR` and paths below it | `hostfs.NAME=DIR` for each directory: the machine mounts `/NAME`. `hostfs=DIR` still shares one tree |
| a share, a seed or its `rw/` that is a symbolic link | a real directory. Else the machine gives no sign of life in the seed |
| `modules/` of the seed from an older kernel | take `uml-inproc-modules.builtin*` of the same release, each time that you change the kernel file |
| `rw/alive`, `rw/end`, and their deletion before a start | `rw/state` with `time=` and `state=`. It is of this life when it is newer than the start of the kernel |
| a wait with no limit for the first sign of life | end the machine after 10 minutes with no `rw/state` of this life, and read the console |
| exit 137 after a panic or a lost process | 10 a reboot, 11 a panic, 12 a lost host process, 13 a guest CPU stood still, 14 and 15 the host (`vm/README.md`) |
| `shmem_enabled=deny` as a cure | leave it out |
| `e2fsck` and `resize2fs` after `truncate` | only `truncate`: `/` grows at boot and while the machine runs |
| names, keys, a proxy and a CA, set by SSH | `once/hostname`, `once/authorized_keys`, `proxy` and `ca/*.crt` of the seed |
| the host key, read from the disk with `debugfs` | `rw/ssh-host-keys` |
| `/usr/local/sbin/colab-firstboot`, `colab-tailnet.service`, `/etc/colab-machine` | `/usr/lib/podos/vm-seed`, `podos-vm-tailnet.service`, `/etc/podos-vm` |
| `GLIBC_TUNABLES=glibc.pthread.rseq=0`, `root=`, `rootflags=noinit_itable`, `sysctl.vm.dirty_*`, `sysctl.net.ipv4.ip_forward=1`, a drop-in for `docker.service` | leave them out: they are defaults now |
| `ssh.service`, `systemd-logind`, `dbus`, `tailscaled` below `system.slice` | they are in `login.slice` |
| the schema `podos-artifact-1`, `seed.version` 1 | `podos-artifact-2`, `kind` `vm_image`, `seed.version` 2 with `seed.share` |

### New

* `vm-state save --still MS` limits how long the machine stands still. Exit 3: nothing
  is saved, try again.
* A login beside 20 busy services takes about 1 s (it took 2.4 s, and more with the
  notice of Ubuntu).
* A watcher ends the machine with exit 13 when a guest CPU stands still for a minute, and
  says why on the console (T-208).
* A disk with a COW file opens in `uml-inproc` too.
* Against the last release `uml-inproc` starts programs 20 to 30 % faster and switches
  between them some 10 % faster. Builds are as fast or a little faster.
* The memory guard is new (T-162, T-163, GitHub #78): when the host gets short of memory,
  the program that has grown ends, and not a small service or the largest database. A
  shared file that has grown gets ENOSPC, or SIGBUS as the last means. The guard leaves an
  eighth of the memory of the host free, at most 900 MiB. A launcher reads the state in
  the file `UML_DIR/UMID/memory`, and not on the console.
* The price of the new disk threads, with no way yet to have both: SQLite with one commit
  for each insert is about 30 % slower on a fast disk (T-207), and `write()` of 4 KiB on a
  shared directory has about half its speed, less on a busy host (T-230). Large writes
  are faster.
* `read()` in a static glibc program costs 1.3 us more: the price of the cure of T-127.
