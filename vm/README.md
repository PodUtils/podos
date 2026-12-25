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
zstd -d --long=27 --sparse ubuntu-vm-amd64.ext4.zst -o disk && truncate -s 100G disk
mkdir -p seed/rw && cp ~/.ssh/id_ed25519.pub seed/authorized_keys
passt-linux-amd64 -f -s net.sock --seqpacket --no-namespaces --fence -4 -a 192.168.127.2 -n 255.255.255.0 \
  -g 192.168.127.1 --no-map-gw --no-dhcp --dns-forward 192.168.127.1 -m 65520 -t 127.0.0.1/2022:22 &
uml-smp-linux mem=4G ncpus=4 seccomp=on ubd0=disk rw con0=null,fd:1 con=null hostfs.seed=$PWD/seed \
  vec0:transport=bess,dst=$PWD/net.sock,mac=5a:94:ef:e4:0c:ee,mtu=65520 >console 2>&1 &
ssh -p 2022 agent@127.0.0.1
```

The kernel must know `hostfs.NAME=` (patch `0084` of `linux-7.4`): each release
after `vm-20261218-b1258e1` and `podos-20261216-ad0aa94`. An older one ignores the
word: the machine then has no seed and no login, and root in it can mount each
directory of the host. So a launcher looks first, and starts no other kernel:

```sh
uml-smp-linux --help | grep -F 'hostfs.<name>=' >/dev/null || echo "this kernel is too old" >&2
```

`seed/authorized_keys` must hold a key: the image has no password and no key.
`SEED.md` has all files of the seed.

`hostfs.NAME=DIR` shares a directory of the host, and the machine mounts it as
`/NAME`. The share `seed` is the seed. More directories:
`hostfs.work=/home/me/work` and the line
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

IPv6: leave `-4` out, add `-a ADDRESS -g fe80::1`, and write
`ADDRESS/64 fe80::1` to the file `ipv6` of the seed. passt then opens IPv6
connections as the host does. With `--fence` only global addresses are open.
Services of the host at its own global addresses are not closed, as with IPv4.

## What a launcher does

A launcher needs the kernel, the disk, passt, a seed directory and the command
line of "Use". With each new kernel file it also renews `modules/` in the seed
(`SEED.md`) from `TARGET-modules.builtin*` of the same release: the machine cannot
know what is built into its kernel (T-203). It starts passt and the kernel, and it
starts them again when the exit code says so. All else is in the image, the kernel or passt. podos has no
launcher: `PodUtils/podvm` starts machines.

### The words of the command line

| Word | Kernel | Why | Without the word |
| --- | --- | --- | --- |
| `mem=N` | all | the memory of the machine ("The size of `mem=`") | 64 MB: too little for this disk |
| `ncpus=N` | `uml-inproc`, `uml-smp` | fewer CPUs than the host gives | the CPUs that the host gives (`kernels/HOSTS.md`), for `uml-smp` with `seccomp=on` at most 8. `uml` always has one |
| `seccomp=on` | `uml-smp` | the mode of this kernel | one CPU, and a slower mode. `uml-inproc` ignores the word. Never give it to `uml` (T-160): that is the kernel for a host that refuses one more filter |
| `ubd0=FILE rw` | all | the disk | no root file system: a panic |
| `con0=null,fd:1 con=null` | all | the console goes to the standard output, and nothing reads the standard input | the console reads the standard input too, and each more console takes a terminal of the host |
| `vec0:transport=bess,dst=SOCKET,mac=5a:94:ef:e4:0c:ee,mtu=65520` | all | the network. The image knows the interface by this address | no network |
| `hostfs.seed=DIR` | all that name `hostfs.<name>=` in `--help` | the seed (`SEED.md`) | no key of a person: no login |

These words change a default:

| Word | Kernel | Why | Without the word |
| --- | --- | --- | --- |
| `hostfs.NAME=DIR` | all | one more directory of the host | no other share |
| `hostfs_owner=1000` | all | files of the shares belong to `agent` | they have the owner that they have on the host |
| `rootflags=barrier=0` | all | the host and its disk go away together: a flush does not wait for the disk of the host | each flush of the machine is an `fdatasync()` of the disk file |
| `ubd.dirty=FILE` | all | `vm-state` saves a machine that runs (`STATE.md`) | a save only after a power-off |
| `noreboot` | `uml-smp`, `uml` | the kernel ends at a reboot, for a launcher that wants other words then | it starts again in place, and passt keeps the network. `uml-inproc` always ends |
| `page_reporting.page_reporting_order=4` | `uml-smp`, `uml` | free memory goes back to the host in pieces of 64 KiB. After hours of work few pieces of 2 MiB are left | pieces of 2 MiB. `uml-inproc` has its own guard |
| `fb_tunnels=initns` | all | `ip tunnel add` needs it. `ip link add NAME type ipip` does not | no `bond0`, `ifb0`, `tunl0` and ten more that nobody asked for: the default of these kernels (T-146) |
| `um_host_free=MB` | `uml-smp`, `uml` | how much memory the machine leaves for the host, 0 is off | it chooses by itself, also in a container with a limit (`kernels/README.md`). `uml-inproc` has its own guard |
| `uml_threads=N` | `uml-smp` | N = `ncpus` when the threads of a program compute or make system calls: 4 threads did 4 times the computing and 2.3 to 5 times the calls | off. Leave it off when threads map and unmap memory all the time: that was 2 times slower on one of two hosts (`kernels/README.md`, "Threads") |
| `um.oom_score_adj=N` | `uml-inproc` | the score on the host of a program that has 0 in the machine | 500 |
| `sysctl.kernel.threads-max=N` | `uml-inproc` | the host limits processes. At the limit a `fork()` or an `exec` fails, and programs with threads get slower on `uml-inproc` (T-099). With 4/5 of the limit, divided by `ncpus`, no program comes there | a value from the size of the memory. The machine goes on at the limit |
| `sysctl.NAME=VALUE` | all | wins over `/usr/lib/sysctl.d/60-podos-vm.conf` of the image. `/etc/sysctl.d` in the machine wins over both | the image: `vm.dirty_bytes` 200 MB, forwarding on |
| `uml_dir=DIR umid=NAME` | all | the place of the socket for `uml_mconsole` | `~/.uml/` and a name by chance |

The environment: `TMPDIR` names a tmpfs without `noexec` and with room for
`mem=`. Without it the kernel takes `/dev/shm`, then `/tmp`, when they are so.
A tmpfs with `huge=always` makes the machine faster (`kernels/README.md`). No
other variable is needed.

### The size of `mem=`

```text
mem = 0.98 * (free - reserve)
reserve = the larger one of 1300 MB and min(512 MB * ncpus, 1/4 of the memory of the host)
```

`free` is `MemAvailable` of the host, and in a container at most what its cgroup has
left. Start no machine while the result is below 1 GB.

* A machine takes at most `mem=` from the host, and some MB more. Measured with
  `mem=1G` and `mem=3G`, all of it in use by 1 and by 40 programs: at most 8 MB more,
  for each of the three kernels. The host then has 4 to 14 MB of page tables for it,
  and more when many programs share memory. For these are the 2 %.
* The reserve is for the other programs of the host, and for the time until
  `uml-inproc` has given memory back when they take it. With a reserve of 1 GB on 8
  CPUs, a thousand small programs emptied a host in 18 s (GitHub #76, not measured
  again).
* Each kernel gives memory back when the host gets short: `uml-inproc` by its
  guard, `uml-smp` and `uml` by `um_host_free=`. A `uml-smp` or `uml` of a release
  before that word gives no page cache back (GitHub #74): take 1 GB more off `free`
  there.

### The memory of the host

`uml-inproc` writes one line to `UML_DIR/UMID/memory` (the words `uml_dir=` and
`umid=`), one second after a change, and some seconds after it when the host is
very busy or its disk slow:

```text
state=short host_mib=512 reserve_mib=900 guest_mib=2100 ended=1 last=213:python3
```

| `state` | What to tell the person |
| --- | --- |
| `ok` | nothing |
| `short` | other programs on the host have the memory. The machine has given its page cache back and is slower |
| `grown` | programs in the machine, or files in its `/dev/shm`, take more than the host has. The program that has grown can be ended |
| `full` | the machine has used all of its `mem=` |

* Read the line when you want to know, for example each ten seconds. It has 128
  characters and a line end. Read again when it is shorter or empty: the kernel
  writes it at that moment.
* When `ended` is larger than before, the guard has ended a program: `last` has
  its PID in the guest and its name. The number begins at 0 with each start.
* Before the start there is no file, or an old one after a hard end: delete it.
* `reserve_mib` is what the machine leaves to others: an eighth of the memory of
  the host, or of its limit, and at most 900 MiB. Below it the state is not `ok`.
* On a short host only the file or the shared memory that has grown gets no more
  room: its writer gets `ENOSPC`, or `SIGBUS` at a touch. This begins when less than
  half of the reserve is left and page cache cannot help, and always when less than
  a quarter is left. The kernel log of the machine says `um-memory: the host is
  short of memory: no more room for a file in shared memory (inode N) ...
  NAME[PID] gets ENOSPC or SIGBUS`. A database beside it that touches some new pages
  of its buffers goes on, up to 16 MiB of them. When the file is removed, there is
  room for new files again.
* `uml-smp` and `uml` write no such file. The text of `um-memory:` on the console
  can change: do not search for it.

### The end of a life

| What happened | `uml-inproc` | `uml-smp`, `uml` | What to do |
| --- | --- | --- | --- |
| `reboot` | 10 | it goes on in place. With `noreboot`: 10 | start passt and the kernel again |
| `poweroff`, `halt`, SIGTERM or SIGINT to the kernel | 0 | 0 | stay off |
| a panic of the guest kernel | 11 | 11 | start again, later each time |
| a host process of the machine was lost, or its state was wrong | 12 | - | the same. The last `um:` line on the console says why |
| the host killed it | 137, also when its first process did not end in 8 s | 137 | the same |
| no disk at `ubd0=` | 11 | 11 | a panic: the console says `Unable to mount root fs` |
| a guest CPU stood still for a minute, and the watcher ended the machine (`um.stuck_end=SECONDS`, 0: never) | 13 | - | keep the `um:` lines of the console, and start again |
| the host refuses what this kernel needs | 14 | 14 | take the next kernel: a new start ends the same way. The line `um: host:` says what is refused and what to do |
| the host has too little: processes (for `uml-inproc` also while it runs), or room for the memory | 15 | 15 | the same line: raise the limit or give less with `mem=` |
| the kernel refuses a word, or a power-off for a signal took more than 30 s | 1 | 1 | read the last lines of the console |

`rw/state` of the seed says the rest (`SEED.md`): `state=starting`, `running` or
`degraded` with the units that failed, the time of the last sign of life, how the
life before ended, and, with `uml-inproc`, whether the host is short of memory.

* `rw/state` belongs to this life when it is newer than the start of the kernel.
  Delete nothing before a start.
* A machine did not start when `rw/state` of this life is not there after 10
  minutes. End it, read the console and start it again: a supervisor that waits
  for the first sign with no limit waits for ever. When the machine cannot use the
  seed, the console has a line `vm-seed: ` with the reason.
* A machine hangs when `time=` is older than two minutes, or ten while
  `state=starting`, and port 22 does not answer. One of the two alone can be a busy machine.
* To power off: SIGTERM to the kernel process, or `systemctl poweroff` by SSH.
* End what is left of the kernel program before the next start.

### The host

* No core file (`ulimit -c 0`): it is as large as `mem=`, and a panic gives 134 with one.
* An `oom_score_adj` that ends other programs of the host first or last, as you
  want it. Programs of the guest have a higher one than the kernel.
* Room on the disk of the host. When it is full, each write of the machine waits.
  A file `rw/notice` shows the people in it a text at the next login.
* Which kernel: the fastest one that the host allows, in the order `uml-inproc`,
  `uml-smp`, `uml`. `KERNEL --check-host` of any of them says which can run here
  (`mode inproc ok`), and why not (`kernels/HOSTS.md`). A launcher needs no tests of
  its own.
* Do not run a kernel as root of the host. No UML kernel starts in a machine of
  `uml-inproc` (T-200).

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
| `0009` | an ACK for the guest got lost, and the guest sends the data again: it gets the ACK again. Before, one login of some 700 beside busy CPUs stood still for a minute or more |
| `0010` | the window for the guest fits the free send buffer of the socket. Before, passt offered more, threw away what did not fit, and an upload to a program on the same host could fall to less than 1 MiB/s; and with an MTU of 1500 the window stood below one segment, so an upload to a far server ran at a third of the line |
| `0011` | a program of the host that read nothing for a moment left a window of less than one segment behind, and no update followed: the guest found the room with its probe timer only, after 200 ms and more |
| `0012` | a program of the guest that reads nothing keeps its connection as long as its kernel answers the probes. Before, passt reset it after 246 s (T-331) |
| `0013` | the window leaves room for what the kernel keeps beside the data. Before, some uploads with segments of 1460 bytes lost data inside the window that passt had offered |
| `0014` | data for the guest that got lost comes again also while a server reads nothing from the guest. And such a server costs no CPU: it was 11 % of one for each connection |
| `0015` | data of the guest that comes after a gap is kept until the gap is closed, for 16 connections at a time with 4 MiB each (64 MiB of memory at most, only while there are gaps). Before, passt threw it away, and after a stop of passt most TCP connections of a container hung (T-330) |

passt can be updated under a running guest, with a kernel that has patch
`linux-7.4/0127` (T-233): end it, and start the new one with the same words on the same
socket path. The guest has no carrier meanwhile, and connects again within about a second.
The TCP connections through passt are lost: passt has them in its memory. The first
`ip link set eth0 up`, and so the start of the guest, needs a passt that listens.

`vm/passt/check.py PASST` plays the guest and checks these cases, with no
network and no privilege, with IPv4 and IPv6. Only the case of a far server (`remote.py`) wants a network
namespace of its own; without one it is skipped. The program is one static file (musl, the pinned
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
* Docker takes up to 60 s to stop its containers (`shutdown-timeout`). With the 15 s
  of Docker, a slow machine left a container that ignores SIGTERM behind, and the
  power-off then waited 90 s more for it. `finalrd` is off: it has nothing to do
  here, and took up to 30 s of each power-off.
* Forwarding is on before Docker starts (`/usr/lib/sysctl.d/60-podos-vm.conf`).
  Docker then leaves the policy of `FORWARD` at `ACCEPT`, and Incus, LXD and
  libvirt have a network beside it.
* The interface has the queue `fq` (`net.core.default_qdisc`, the same file). The
  `fq_codel` of Ubuntu drops packets by their age: after passt stood still for 5 s
  under full load, 10 of 36 TCP connections hung for a minute or more, and 0 of 44
  with `fq` (T-330).
  Its limit for one flow is 10000 packets, for `eth0` only
  (`/etc/systemd/network/10-netplan-eth0.network.d/50-podos-vm.conf`): with the
  default of 100, bursts of UDP lost most of their packets.
* Writers wait when 200 MB are not on the disk yet (`vm.dirty_bytes`, the same
  file). On a slow disk of the host (some 10 MB/s) a login fell from 16 s to half
  a second, `docker stop` from 30 s to 5 to 10 s, and builds took the same time.
* SSH, logind, D-Bus, tailscaled and the state for the host are in `login.slice`,
  with 10 times the share of the CPUs that `system.slice` with all containers has.
  A login prints a finished notice and starts no program for it: `vm-seed` runs
  `/etc/update-motd.d` once a minute ("A busy machine").

### A busy machine

`vm/boot/latency.sh KERNEL PASST IMAGE WORKDIR` logs in once a second and measures
`sync`, while the machine writes 4 GB, while 20 services keep all CPUs busy, and
during both. A fault is: a login of more than 2 s beside the write, a login beside
both that takes half as long again as the longest one beside the services alone,
and a `sync` of more than 30 s.

Measured on GitHub runners with `uml-smp`, 3 CPUs and a disk with 40 MB/s: 5 rounds
in alternation, run 51641287119. "Before" is the image with no `login.slice` and
with the notice of Ubuntu.

| | before | now |
| --- | --- | --- |
| a login, nothing else runs, median of a round | 0.27 to 0.37 s | 0.23 to 0.31 s |
| beside 20 busy services, median | 4.4 to 5.9 s | 2.5 to 3.1 s |
| the same and a write of 4 GB, median | 4.9 to 6.6 s | 2.6 to 2.9 s |
| the same, the longest of all | 33 s | 8.9 s |
| beside a write of 4 GB, median | 0.27 to 0.37 s | 0.22 to 0.31 s |
| the same, the longest of all | 10.1 s | 9.7 s |
| `sync` beside a write of 4 GB, the longest of a round | 43 to 63 s | 46 to 58 s |

Nearly all of that time is waiting: a woken task waits for the next tick of 10 ms,
some hundred times in a login. So SSH, logind, D-Bus and systemd have a slice of
1 ms in place of 3 ms (`vm-seed quick`), and stay normal tasks with their share. A
login beside the 20 services then takes 0.9 to 1.0 s and at most 1.8 s, where it
took 2.3 to 2.4 s and at most 3.5 s (run 51687761095, 3 rounds on each of 2
runners). This can go when the kernel lets a woken task run before the tick.

The last two rows do not come from the image: a `sync` waits for the page cache of
the host (T-202).

### The seed

`SEED.md`: what the host tells the machine, and what the machine tells the host.

## A GPU of the host (`vm/gpu/`)

`uml-smp-linux` gives the guest an NVIDIA GPU of the host (no other maker) with `hostdev=`
(`kernels/README.md`, read the limits there). The host user needs the right to
open the devices, and nothing else: no root, no `/dev/kvm`.

How to get a GPU into the machine:

```sh
sh devices.sh                       # /dev/nvidiactl,/dev/nvidia-uvm,/dev/nvidia0
sh driver-files.sh seed/driver      # at each start: 0.8 GB, the driver of this host
# the command line of "Use", and: hostdev=$(sh devices.sh) uml_threads=8
ssh -p 2022 agent@127.0.0.1 nvidia-smi -L
ssh -p 2022 agent@127.0.0.1 docker run --rm --device nvidia.com/gpu=all IMAGE PROGRAM
```

Nothing is done by hand in the machine. The three scripts are files of the `vm-*`
release, `vm-gpu-NAME`.

Measured on two hosts with a Tesla T4, 2 CPUs and the driver 580.82.07 (2026-12-25):

* The whole test below passes, with this disk and no step by hand.
* Two machines used the GPU at the same time. `kill -9` of a program, or of one machine in
  the middle of its work, did not disturb the other one, and the host had its GPU back
  after 1.2 s.
* CUDA also ran in a machine in a gVisor sandbox. That was a test build of `runsc`, because
  the released one does not start on that host. The first start took 6 minutes there.

* Copies of pinned memory ran at 10.5 to 11.6 GB/s, on the host at 12.1 to 13.0. A
  program that sleeps until the GPU is ready copies at 2.7 GB/s, and one that makes many short calls does
  a third of the work of the host (T-310). So keep the default of CUDA, which does not sleep.

Not tested: other models, two GPUs, graphics, a released `runsc` with a GPU, a container with
the GPU in a gVisor sandbox (T-153).

| File | What |
| --- | --- |
| `devices.sh` | prints the value of `hostdev=`: each NVIDIA device that this user can open |
| `driver-files.sh DIR` | copies the user-space part of the driver of the host. The programs of the guest need it in exactly the version of the kernel module of the host |
| `cuda.py` | a CUDA test with the library of the driver alone |
| `pins.env` | the image that the test downloads, by its digest |

`kernels/linux/boot/gpu-test.sh KERNEL PASST IMAGE WORKDIR [MINUTES]` is the whole
test with no person in it: PASS or FAIL as the last line, each step in
`WORKDIR/result.tsv`.

`uml_threads=8` lets the threads of a program run side by side, which a loader of training
data needs (`kernels/README.md`, "Threads"). The driver of a hosted machine can change
between two starts, so copy it at each start.

What the disk does at each boot (`podos-vm-gpu.service`), before Docker starts: `driver/`
goes to `/usr/local/nvidia` when it is new, its programs into the `PATH`, its libraries into
the cache of `ldconfig`. The NVIDIA container toolkit is in the disk, and writes the CDI file for the
devices that are there. Then `docker run --device nvidia.com/gpu=all` works. The disk
does not make NVIDIA the runtime of Docker. `/` needs room for the driver (0.5 to 1 GB).

When a part is missing, `rw/problems` of the seed has a line `driver: ` with the reason,
and the machine boots all the same.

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
and IPv6 (`VM_IPV6`). The last one follows an end with no shutdown. `VM_INCUS=1`
checks Incus beside Docker (`guest-incus.sh`).
Then the machine powers off, and the host checks its file system. `latency.sh`
measures logins ("A busy machine").

`vm.yml` runs it with `uml-smp`, with `uml-inproc`, and with `uml-inproc` on a
host with no network. With `image_run=RUN` it takes the image of an earlier run
that had the same `vm/image/` (`earlier-image.sh`).
