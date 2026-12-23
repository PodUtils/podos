# The image web

Debian 13 (trixie) with the stock systemd of Debian as PID 1, for one person
at one terminal: the system that the browser product of PodUtils
(`PodUtils/bunix`) runs on the unkernel bundle in a tab. It is the `base`
layer of podos plus the leaf `web`. Nothing in the recipe depends on the
architecture: amd64 is the same system for a native engine.

```sh
sudo images/build.sh web arm64                                  # on an arm64 host
images/tools/container.sh arm64 images/build.sh web arm64       # on any host with docker
```

`web-arm64.kwroot.erofs` is the root for the unkernel bundle
(`kernels/unkernel/`): the base initramfs of the bundle mounts it read-only
under a writable overlay, whose upper layer is on the persistent disk of the
host page. `web-arm64.kwroot.cmdline` is the kernel command line.

## What the leaf does

| Part | Where | What |
| --- | --- | --- |
| Packages | `images/layers/web.list`, `drop.list` | adds resolved, `libnss-systemd`, the user D-Bus, bash completion and some tools; purges earlyoom |
| Units that cannot work, or that cost a process for nothing | `masks.list` | each line has the reason; `systemctl unmask` brings a unit back |
| Generators | `/usr/lib/systemd/system-generators/web-generator` | runs the generators for `/etc/rc.local`, `/etc/init.d`, offline updates and `systemd.*` of the kernel command line only when there is one |
| Presets | `/etc/systemd/system-preset/`, `user-preset/` | networkd and resolved on; SSH, the seed of podos, background downloads and the sockets of gpg off |
| Network | `/etc/systemd/network/10-web-eth.network` | DHCP and IPv6 router advertisements on `eth*` and `en*` |
| Journal | `/etc/systemd/journald.conf.d/` | persistent, at most 64 MiB |
| Console | `/etc/systemd/system/serial-getty@.service.d/` | the terminal of the host logs `user` in; `console=` on the kernel command line picks the terminal |
| User | `images/hooks/web.sh`, `/etc/sudoers.d/web-user` | `user` (uid 1000) with sudo and no password |
| Disks | `/usr/lib/udev/rules.d/61-web-kwblk.rules` | `/dev/disk/by-*` links for the disks of the unkernel host (`wd*`), so `LABEL=` works in `/etc/fstab` |
| Power off | `web-clean-disk.service` | unmounts the root from an initramfs, so the persistent disk is clean |
| Host sessions | `web-host-sessions.service` | the session server of the base initramfs (`vm.exec` of the SDK), on vsock from the host only |
| apt | `images/hooks/web.sh` | the live archive of Debian, with the package lists of the snapshot and the parsed cache of apt, so that the first `apt install` needs no `apt update` |
| Containers | `/usr/lib/tmpfiles.d/web-state.conf` | the stores of podman, docker and containerd are on the persistent disk, not on the overlay |
| Swap | `cmdline` | `kw.zram=50%`: the base initramfs swaps on zram before systemd starts |

The files are in `images/files/web/`. No file of systemd changes: drop-ins,
masks, presets and rules are the interfaces that systemd gives a distribution
for this. The leaf takes a first boot from 27 starts of `systemd-executor` to
15, and from 1,836 to 1,469 million user instructions up to the prompt.

`kwroot.sh record` boots the image and writes `boot-files.arm64` again, the
files that a boot reads. Do it after a change of what a boot runs: a list
that is behind costs a few more requests, nothing else.

Address space layout randomisation is off in the guest by default, a choice
of the base initramfs (`kernels/unkernel/OPTIONS.md` has the cost).

## The descriptor

`web-arm64.kwroot.json` (schema `podos-machine-1`) tells a host what it needs,
so that no name or number of this image is in the code of the host: the
engine, the architecture, the file of the root with its SHA-256, the labels of
the two disks, the kernel command line, the console, the user (uid 1000), and
the path, the version and the verbs of the snapshot program in the guest.

Three things are a part of the disk of a user, and must not change:

* `root.name` (`web`): the changes of a machine are in
  `/data/distros/NAME/` of its disk.
* The labels `kwroot` and `kwdata`: the base initramfs finds the disks by
  label, not by their order.
* The image of a machine. The upper layer of the disk has the package database
  of that image, so a machine keeps the image that it started with, by
  SHA-256, and gets new packages with `apt upgrade`. A new image is for new
  machines. The kernel bundle can change at each cold boot.

## Snapshots

The host stores a machine with `vm.snapshot()` of the SDK and starts it again
later. The guest side is `/usr/lib/podos/web-snapshot`, which the host runs
as root (`vm.exec("/usr/lib/podos/web-snapshot", [VERB], { user: "root" })`)
and waits for:

| Verb | When | What |
| --- | --- | --- |
| `pre` | before each snapshot | the `system-sleep` programs with `pre hibernate`, `web-presnapshot.target`, sync of the journal and the disk |
| `post` | after each restore | a new lease, an empty DNS cache, `web-restored.target`, the `system-sleep` programs with `post hibernate` |
| `golden` | once, in the build of the golden snapshot | stops the console, the sessions and networkd; removes the machine id, the SSH host keys, the host name and the journal, and starts PID 1 again with no machine id in its memory |
| `new` | after the first restore of the golden snapshot | a new machine id, boot id, host name and SSH host keys (when SSH is on), then the console, a new journal and networkd, `web-restored.target` and the `system-sleep` programs with `post hibernate` |

A unit joins with `WantedBy=web-presnapshot.target` or
`WantedBy=web-restored.target`. The kernel does the rest of a restore by
itself: it sets the clock, gives new random numbers, wipes the random state
of programs (`MADV_WIPEONFORK`) and resets connections.

`golden.mjs` makes the golden snapshot and its disk from a bundle and a
`kwroot` image. Rules for the host:

1. Store the golden snapshot and its disk together, and give each user a copy
   of both. Show the terminal only after `new` ends with 0.
2. A snapshot is valid only with the generation of the disk that it was made
   with. The SDK refuses another one. Then delete the snapshot and boot from
   the disk.
3. Any write after a restore makes the stored snapshot stale. So a crash is a
   cold boot; the journal of ext4 brings the disk back.
4. The snapshot belongs to one kernel build, image, memory size, CPU count and
   device set (`golden.json` names them). A new kernel is a cold boot. Make one
   golden snapshot for each set that the host offers (`golden.mjs --name`), and
   start any other set cold: a snapshot is a cache, never the only way to
   start.

The memory layout of the services that `golden` does not stop is the same in
each copy of the golden snapshot. So is the boot id of the kernel: `new`
mounts another one over `/proc/sys/kernel/random/boot_id`, and a program with
a `/proc` of its own (a container) sees that of the kernel.
