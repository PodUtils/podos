# vm/

The parts of a VM that is an ordinary process. It needs no `/dev/kvm`, no
root, no namespace, no tap and no capability: a UML kernel, one disk and one
network program. It is for hosts that refuse all of these, such as a
container of a hosted notebook.

| Part | Asset | Source |
| --- | --- | --- |
| the kernel | `uml-inproc-linux`, first in `vm-20261218-b15ffec`, version 10 in `vm-20261218-b1258e1`, or `uml-smp-linux` of a podos release (`kernels/README.md`) | `kernels/linux/` |
| the disk | `ubuntu-vm-amd64.ext4.zst` | `vm/image/` |
| the network | `passt-linux-amd64`, `passt-linux-arm64` | `vm/passt/` |
| the state on another host | `vm-state-linux-amd64`, `vm-state-linux-arm64` | `crates/vm-state/`, `vm/state/` |

`.github/workflows/vm.yml` builds the disk and the network program, boots
them together (`vm/boot/check.sh`) and, with the input `release`, publishes
the release `vm-DATE-SHA` with `SHA256SUMS` and its signature. The asset
names do not change: a consumer pins a tag and the sums.

## Use

```sh
zstd -d --long=27 ubuntu-vm-amd64.ext4.zst -o disk && truncate -s 100G disk
passt-linux-amd64 -f -s net.sock --seqpacket --no-namespaces --fence -4 -a 192.168.127.2 -n 255.255.255.0 \
  -g 192.168.127.1 --no-map-gw --no-dhcp --dns-forward 192.168.127.1 -m 65520 -t 127.0.0.1/2022:22 &
GLIBC_TUNABLES=glibc.pthread.rseq=0 uml-smp-linux mem=4G ncpus=4 seccomp=on ubd0=disk root=/dev/ubda rw rootflags=noinit_itable con0=null,fd:1 con=null \
  vec0:transport=bess,dst=$PWD/net.sock,mac=5a:94:ef:e4:0c:ee,mtu=65520 hostfs.seed=$PWD/seed podos.hostseed=/seed
ssh -p 2022 agent@127.0.0.1
```

`seed/authorized_keys` must hold a key: the image has no password and no key.
`SEED.md` has all files of the seed.

`hostfs.NAME=DIR` shares a directory of the host, and the machine mounts it as
`/NAME`. More directories: `hostfs.work=/home/me/work` and the line
`/work /home/agent/work` in the file `mounts` of the seed. For a machine that
runs, `uml_mconsole` does `config hostfs.NAME=DIR` and `remove hostfs.NAME`.
`DIR` exists, is a full path with no symbolic link, and is in no other share.
Find it out one time, before the first start, and store it.

Never share the directory with the disk, the kernel, `uml_dir`, the file of
`ubd.dirty=` or a private key. And do not take the shares for a wall:

* With `uml-smp` and `uml-inproc` each program in the machine, not only root, can
  take over the guest kernel. It then acts on the host as the user of the kernel.
  So run the kernel as a user who can reach nothing else that matters.

`truncate -s 200G disk` on the host gives the machine more room at each moment.
The host needs no `resize2fs`. A machine that runs looks at the size of the file
each 10 s and lets `/` grow. A machine with no seed does it at its next boot, or
when the host calls `vm-seed grow`. A disk cannot get smaller.

`uml-smp-linux` also starts in a gVisor sandbox, where `uml-inproc-linux` cannot
run.

`GLIBC_TUNABLES` is for each of the UML kernels: the C library in it then
registers no `rseq` area with the host. `uml-inproc-linux` gives such an area
back by itself, so there it is a second guard. The guest does not see the
variable.

IPv6: leave `-4` out, add `-a ADDRESS -g fe80::1`, and write
`ADDRESS/64 fe80::1` to the file `ipv6` of the seed. passt then opens IPv6
connections as the host does. With `--fence` only global addresses are open.
Services of the host at its own global addresses are not closed, as with IPv4.

## What a launcher must do

A launcher is the program that starts the machine again after a reboot. These
things depend on the host, so no file of a release can do them.

**The words of the command line, for each kernel**

| Word | `uml-inproc` | `uml-smp`, `uml` |
| --- | --- | --- |
| `noreboot` | not needed | the kernel ends at a reboot. Without it, it starts again in place, and `passt` keeps the network (patch `0008`) |
| `page_reporting.page_reporting_order=4` | no: it has its own guard | free memory goes back to the host in pieces of 64 KiB, not of 2 MiB. After hours of work few pieces of 2 MiB are left |
| `um_host_free=MB` | no: it has its own guard | not needed: the guest leaves memory for the host by itself, also in a container with a limit (`kernels/README.md`). The word sets how much, 0 is off |
| `ncpus=N` | the CPUs that the host gives | at most 8; `uml` has one CPU |
| `uml_threads=N` | no effect | `uml-smp`: turn it on (N = `ncpus`) when the threads of a program compute or make system calls: 4 threads did 4 times the computing and 2.3 to 5 times the calls. Leave it off (the default) when they map and unmap memory all the time: that was 2 times slower on one of two hosts (`kernels/README.md`, "Threads") |
| `seccomp=on` | no effect | `uml-smp` needs it |
| `rootflags=...,barrier=0` | when the host and its disk go away together: a flush does not wait for the disk of the host | the same |
| `hostfs_owner=1000` | files of the host belong to `agent` | the same |
| `fb_tunnels=none dummy.numdummies=0 ifb.numifbs=0 bonding.max_bonds=0` | no `bond0`, `dummy0`, `ifb0`, `ifb1`, `tunl0` and eight more unused interfaces. A program can still make each of them (T-146) | not needed: this is their default. `ip tunnel add` needs `fb_tunnels=initns`; `ip link add NAME type ipip` does not |
| `um.oom_score_adj=N` | what a program with the score 0 has on the host (default 500) | no effect |

`sysctl.NAME=VALUE` wins over `/usr/lib/sysctl.d/60-podos-vm.conf` of the
image (`vm.dirty_bytes`, `net.ipv4.ip_forward`). `/etc/sysctl.d` in the machine
wins over both.

**The size of `mem=`.** Too much takes the host down with the guest. Take what is
free on the host (in a container: at most its own limit), and leave out:

* 150 MB for the kernel, and 18 MB for each GB of `mem=`;
* a reserve for programs that take memory faster than the guard can stop them:
  512 MB for each CPU, at most a quarter of the memory of the host, and never
  less than 1.3 GB. With 1 GB on 8 CPUs, a thousand small programs
  emptied a host in 18 s;
* 1 GB more for a `uml-smp` or `uml` of a release before `um_host_free=` worked by
  itself (GitHub #74): they give no page cache back.

As a formula in MB: `mem = (free - 150 - reserve) * 1000 / 1018`. Do not start a
machine while less than 1.5 GB are free. The numbers are of launchers on
hosted notebooks (GitHub #76); podos has not measured them again.

**The process on the host**

* `TMPDIR` on a tmpfs without `noexec` and with room for `mem=`, with
  `huge=always` when the host allows it (`kernels/README.md`).
* No core file (`ulimit -c 0`): it is as large as `mem=`.
* An `oom_score_adj` that ends other programs of the host first or last, as you
  want it. Programs of the guest have a higher one than the kernel.
* `sysctl.kernel.threads-max=N` when the host limits processes: each thread of
  the guest can take one thread of the host for each CPU. 4/5 of the limit of
  the host, divided by `ncpus`, is safe. At the limit the machine stands still
  (T-099).
* Room on the disk of the host. When it is full, each write of the guest waits.

**The end of a life.** Read the exit code, then `rw/end` of the seed:

| Exit code | `rw/end` | What to do |
| --- | --- | --- |
| 10 | `reboot` | start passt and the kernel again (`uml-inproc`) |
| 0 | `reboot` | the same (`uml-smp` and `uml` with `noreboot`) |
| 0 | `poweroff`, `halt` | stay off |
| 11 (`uml-inproc`) | none | the kernel of the guest has panicked: start it again, later each time |
| 12 (`uml-inproc`) | none | a host process of the guest was lost, or its state was wrong. The last `um:` line on stderr says why. Start it again, later each time |
| 1 | none | the kernel cannot start on this host, and the last line on stderr says why. Or a power-off for a host signal took more than 30 s |
| other, such as 137 or 139 | none | the machine did not shut down: start it again, later each time. `uml-inproc` ends itself with 137 when its first process did not end in 8 s |

* Delete `rw/end`, `rw/alive`, `rw/tailnet-ip`, `rw/ssh-host-keys` and
  `rw/problems` before each start.
* A machine hangs when `rw/alive` is older than two minutes and port 22 does not
  answer. One of the two alone can be a busy machine.
* After `Kernel panic - not syncing` on the console, end the process of `uml-smp`
  and `uml`: it can stay (T-103). `uml-inproc` ends with 11, and the host ends its
  other processes with the first one.
* End what is left of the kernel program before the next start.
* A power-off from outside: `systemctl poweroff` through SSH, or SIGTERM to the
  kernel process.

**The memory of the host.** `uml-inproc` writes one line to
`UML_DIR/UMID/memory` (the words `uml_dir=` and `umid=`), one second after a
change, and some seconds after it when the host is very busy or its disk slow:

```text
state=short host_mib=512 reserve_mib=900 guest_mib=2100 ended=1 last=213:python3
```

| `state` | What to tell the person |
| --- | --- |
| `ok` | nothing |
| `short` | other programs on the host have the memory. The machine has given its page cache back and is slower |
| `grown` | programs in the machine, or files in its `/dev/shm`, take more than the host has. The program that has grown can be ended, and `/dev/shm` can be full |
| `full` | the machine has used all of its `mem=` |

* Read the line when you want to know, for example each ten seconds. It has 128
  characters and a line end. Read again when it is shorter or empty: the kernel
  writes it at that moment.
* When `ended` is larger than before, the guard has ended a program: `last` has
  its PID in the guest and its name. The number begins at 0 with each start.
* Before the start there is no file, or an old one after a hard end: delete it.
* `uml-smp` and `uml` write no such file. The text of `um-memory:` on the console
  can change: do not search for it.

**The host that refuses things.** `uml-inproc` needs memory that is writable and
executable, a `memfd` that programs run from, one more seccomp filter, syscall
user dispatch, `sched_setaffinity()` and some hundred processes. `uml-smp` needs
the same without syscall user dispatch, and `uml` (`seccomp=off`) no seccomp.
Do not run a kernel as root of the host.

## The network program (`vm/passt/`)

passt turns the frames of the guest into sockets of the host. The patches of
`vm/passt/patches/` add what a UML guest on a locked-down host needs:

| Patch | What |
| --- | --- |
| `0001` | `--seqpacket`: one frame for each message, as the vector driver of UML sends them (`transport=bess`) |
| `0002` | `--no-namespaces`: run where `unshare()` is refused. The seccomp filter and the drop of all capabilities stay |
| `0003` | `traceroute -I`: the TTL of an echo request, and the ICMP errors of the routers |
| `0004` | a reset acknowledges the SYN, so that a refused connection ends at once |
| `0005` | `--fence`: no way to private, shared, link-local, loopback and multicast addresses. Only the resolver of `--dns-forward` answers |
| `0006` | gVisor: some versions accept `SO_PEEK_OFF` for TCP and ignore it, and then data goes over two times. passt asks whether the option reads back |
| `0007` | with `--no-namespaces` only: a host that refuses seccomp filters or `close_range()` gives a warning, not an end. `--fence` is not a part of the filter |
| `0008` | a UML kernel that restarts in place connects again and never closed its old socket: the new connection takes its place. Only the same process can do that |

`vm/passt/check.py PASST` plays the guest and checks these cases, with no
network and no privilege. The program is one static file (musl, the pinned
Zig). Two builds give the same bytes.

## The disk (`vm/image/`)

Ubuntu 24.04 server from a pinned point in time of `snapshot.ubuntu.com`
(`pin.env`, `packages.list`), with Docker, Tailscale and Node.js from their
own archives, each package pinned by SHA-256. One ext4 file system with no
partition table, 8 GiB, sparse; it grows at boot ("Use"). Two build hosts
give the same root (`root.tar`, its SHA-256 is in the log of the build), and with
the same `mke2fs` the same ext4. `ubuntu-vm-amd64-artifact.json` holds the SHA-256, the size
and the mtime of the unpacked disk: a COW file is valid against exactly
these bytes.

* The account is `agent` (uid 1000, sudo without a password, the group
  `docker`). Passwords are off. OpenSSH listens on 22 and 8022.
* The network is fixed: `192.168.127.2/24` behind `192.168.127.1`, for the
  interface with the MAC address `5a:94:ef:e4:0c:ee`. There is no DHCP.
* `/etc/fstab` sets no `barrier=`: the host chooses with `rootflags=`. With
  `barrier=0` a flush of the guest does not wait for the disk of the host.
  Then a crash of the host, not of the guest, can damage the file system.
  Without it each flush is an `fdatasync()` of the disk file. `nobarrier` in
  `/proc/mounts` shows that flushes do not wait. `barrier=1` in `/etc/fstab`,
  or `mount -o remount,barrier=1 /`, wins over the command line (measured
  2026-12-17 with `uml-inproc`).
* `mount -t hostfs` also works where the kernel has no hostfs, such as in
  QEMU: `/usr/sbin/mount.hostfs` then takes the directory over 9p, from the
  share with the tag of its first name (`/seed/rw` is `rw` in the share
  `seed`). With a UML kernel it changes nothing.
* It has no package lists: run `apt-get update` before the first `apt install`.
* Docker asks `mirror.gcr.io` before Docker Hub (`/etc/docker/daemon.json`).
* No unattended upgrade and no package timer runs.
* No earlyoom and no systemd-oomd, and `audit.sh` refuses them. `MemAvailable`
  of the guest is what the host has left. When others on the host take it, such
  a program ends one program of the guest after the other and gets nothing.

`vm/image/audit.sh` stops the build when the root holds an SSH key, a
machine id, a password, a log, a token, a tailnet address, or state of
Tailscale, Docker, containerd or snapd. It looks at each file that no
package brought and at each file that the build changed. `AUDIT_WORDS`
names a file of words that must not occur either.

* `docker.service` has the OOM score -10 and no start limit. With the -500 of
  the package, each step of `docker build` is ended after the small programs of
  the machine. With 0, a crowd of small programs outlives `dockerd`.
* Forwarding is on before Docker starts (`/usr/lib/sysctl.d/60-podos-vm.conf`).
  Docker then leaves the policy of `FORWARD` at `ACCEPT`, and Incus, LXD and
  libvirt have a network beside it.
* Writers wait when 200 MB are not on the disk yet (`vm.dirty_bytes`, the same
  file). On a slow disk of the host (some 10 MB/s) a login fell from 16 s to half
  a second, `docker stop` from 30 s to 5 to 10 s, and builds took the same time.

### The seed

`SEED.md`: what the host tells the machine, and what the machine tells the host.

## A GPU of the host (`vm/gpu/`)

`uml-smp-linux` gives the guest an NVIDIA GPU of the host (no other maker) with `hostdev=`
(`kernels/README.md`, read the limits there). The host user needs the right to
open the devices, and nothing else: no root, no `/dev/kvm`. A gVisor sandbox
with a GPU works in the same way.

| File | What |
| --- | --- |
| `devices.sh` | prints the value of `hostdev=`: each NVIDIA device that this user can open |
| `driver-files.sh DIR` | copies the user-space part of the driver of the host. The programs of the guest need it in exactly the version of the kernel module of the host |
| `cuda.py` | a CUDA test with the library of the driver alone |
| `pins.env` | the versions and digests of what the test downloads |

`kernels/linux/boot/gpu-test.sh KERNEL PASST IMAGE WORKDIR [MINUTES]` is the whole
test with no person in it: PASS or FAIL as the last line, each step in
`WORKDIR/result.tsv`.

The steps, as that test does them:

1. Host: `hostdev=$(sh vm/gpu/devices.sh)` goes to the command line of the kernel,
   with `seccomp=on`. `uml_threads=8` lets the threads of a program run side by
   side, which a loader of training data needs (`kernels/README.md`, "Threads").
2. Host: `sh vm/gpu/driver-files.sh driver`, at each start: the driver of a hosted
   machine can change between two starts.
3. Guest: `driver/` goes to `/usr/local/nvidia`, its `lib` into
   `/etc/ld.so.conf.d/`, then `ldconfig`.
4. Guest, for containers: the NVIDIA container toolkit, `nvidia-ctk cdi generate
   --library-search-path /usr/local/nvidia/lib`, then
   `docker run --device nvidia.com/gpu=all`.

For a start with no step by hand, the disk still needs two parts, which podos
does not ship yet (T-153): the toolkit as a pinned package in the image, and a
unit that takes `driver/` from the seed at each boot and writes the CDI file.
The start of the kernel itself with the right words is the work of the launcher
of the consumer.

## A machine that moves between hosts

`vm-state` keeps the state of the disk in a directory while the machine runs,
and puts it back on a fresh image on another host (`STATE.md`, GitHub #46).
To save a running machine, its kernel needs `ubd.dirty=` (patch 0049):
`uml-inproc-linux` of `vm-20261218-b15ffec` and later. A machine that is off
needs no such kernel.

## The boot test (`vm/boot/`)

`check.sh KERNEL PASST IMAGE WORKDIR` boots the machine as uid 1000 with no
capability and logs in with SSH. `guest.sh` checks in the guest: systemd with
no failed unit, the seed and its names, the capabilities of files, DNS, HTTPS,
the fence, Docker and Podman with an image made in the guest, a compiler, Python
and Node.js. Two more lives check the reboot, the proxy, a full disk that grows
and IPv6 (`VM_IPV6`). `VM_INCUS=1` checks Incus beside Docker (`guest-incus.sh`).
Then the machine powers off, and the host checks its file system.

`vm.yml` runs it with `uml-smp`, with `uml-inproc`, and with `uml-inproc` on a
host with no network. With `image_run=RUN` it takes the image of an earlier run
that had the same `vm/image/` (`earlier-image.sh`).
