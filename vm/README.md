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
zstd -d --long=27 ubuntu-vm-amd64.ext4.zst -o disk && truncate -s 100G disk && e2fsck -fp disk; resize2fs disk
passt-linux-amd64 -f -s net.sock --seqpacket --no-namespaces --fence -4 -a 192.168.127.2 -n 255.255.255.0 \
  -g 192.168.127.1 --no-map-gw --no-dhcp --dns-forward 192.168.127.1 -m 65520 -t 127.0.0.1/2022:22 &
GLIBC_TUNABLES=glibc.pthread.rseq=0 uml-inproc-linux mem=4G ncpus=4 seccomp=on ubd0=disk root=/dev/ubda rw rootflags=noinit_itable con0=null,fd:1 con=null \
  vec0:transport=bess,dst=$PWD/net.sock,mac=5a:94:ef:e4:0c:ee,mtu=65520 hostfs=$PWD podos.hostseed=/seed
ssh -p 2022 agent@127.0.0.1
```

`seed/authorized_keys` must hold a key: the image has no password and no key.

`uml-smp-linux` starts in the same way. `GLIBC_TUNABLES` is for `uml-inproc-linux`:
the C library in it then registers no `rseq` area with the host. The kernel gives
such an area back by itself, so this is a second guard. The guest does not see the
variable.

The exit code of `uml-inproc-linux`:

| Code | Meaning |
| --- | --- |
| 0 | the guest is off |
| 1 | the kernel cannot start here, or a power-off for a host signal took more than 30 s |
| 10 | the guest wants a reboot: start it again |
| 11 | the kernel of the guest has panicked |
| 12 | a host process of the guest was lost, or its state was wrong. The last `um:` line on stderr says why |
| 137 | `SIGKILL` to the first process: from outside, or from the guest itself when its first process did not end in 8 s |

When the first process ends, the host ends all other processes of the guest.

On a host with a slow disk (some 10 MB/s), add these words to the command line:

```text
sysctl.vm.dirty_bytes=209715200 sysctl.vm.dirty_background_bytes=52428800
```

Without them, one program that writes a gigabyte makes all others wait until it is
on the disk. Measured on a hosted notebook: a login fell from 16 s to half a
second, `docker stop` from 30 s to 5 to 10 s. Builds took the same time.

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

`vm/passt/check.py PASST` plays the guest and checks these cases, with no
network and no privilege. The program is one static file (musl, the pinned
Zig). Two builds give the same bytes.

## The disk (`vm/image/`)

Ubuntu 24.04 server from a pinned point in time of `snapshot.ubuntu.com`
(`pin.env`, `packages.list`), with Docker, Tailscale and Node.js from their
own archives, each package pinned by SHA-256. One ext4 file system with no
partition table, 8 GiB, sparse; `resize2fs` makes it larger. Two build hosts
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

### The seed

`podos.hostseed=DIR` on the kernel command line names a directory of the
host (below `hostfs=`). `/usr/lib/podos/vm-seed` reads it at each boot,
before the network and SSH. Only `rw/` is written. Each file is optional.

| File | What |
| --- | --- |
| `hostname` | the name of the machine |
| `authorized_keys` | each line is added one time for root and agent |
| `mounts` | lines `DIRECTORY PLACE`: hostfs mounts of the host |
| `mirror` | the package mirror, one time for each machine |
| `modules/modules.builtin*` | what is built into the kernel, so that `modprobe NAME` succeeds |
| `expires` | the time at which the machine ends, as `date -d` reads it: the login shows how long it has left |
| `notice` | more text for the login |
| `rw/expires`, `rw/notice` | the same, read at each login: the host can change them at any moment |
| `rw/saved` | one line for the login: what the host saved last (`STATE.md`) |
| `rw/ts-key` | a Tailscale key: the machine joins the tailnet, then deletes the file |
| `rw/tailnet-ip` | written: the address on the tailnet. It is moved into place, so it is never half a file |
| `rw/alive` | written every 10 s: a supervisor can restart a machine that hangs |
| `rw/end` | written last in a shutdown: `reboot`, `poweroff` or `halt` |

`colab.seed=DIR`, `colab-firstboot` and `colab-tailnet.service` are other
names of the same, for a supervisor that uses them.

## A machine that moves between hosts

`vm-state` keeps the state of the disk in a directory while the machine runs,
and puts it back on a fresh image on another host (`STATE.md`, GitHub #46).
To save a running machine, its kernel needs `ubd.dirty=` (patch 0049):
`uml-inproc-linux` of `vm-20261218-b15ffec` and later. A machine that is off
needs no such kernel.

## The boot test (`vm/boot/`)

`check.sh KERNEL PASST IMAGE WORKDIR` boots the machine as uid 1000 with no
capability and logs in with SSH. `guest.sh` checks in the guest: systemd with
no failed unit, the seed, the capabilities of files, DNS, HTTPS, the fence,
Docker and Podman with an image made in the guest, a compiler, Python and
Node.js. Then the machine powers off, and the host checks its file system.
