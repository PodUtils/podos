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
host page. `web-arm64.kwroot.json` tells the host how to start it.

## What the leaf does

| Part | Where | What |
| --- | --- | --- |
| Packages | `images/layers/web.list`, `drop.list` | adds resolved, `libnss-systemd`, the user D-Bus, bash completion and some tools; purges earlyoom |
| Units that cannot work, or that cost a process for nothing | `masks.list` | each line has the reason; `systemctl unmask` brings a unit back |
| Generators | `/usr/lib/systemd/system-generators/guest-generator` | runs the generators for `/etc/rc.local`, `/etc/init.d`, offline updates and `systemd.*` of the kernel command line only when there is one |
| Presets | `/etc/systemd/system-preset/`, `user-preset/` | networkd and resolved on; SSH, the seed of podos, background downloads and the sockets of gpg off |
| Network | `/etc/systemd/network/10-guest-eth.network` | DHCP and IPv6 router advertisements on `eth*` and `en*` |
| Journal | `/etc/systemd/journald.conf.d/` | persistent, at most 64 MiB |
| Console | `/etc/systemd/system/serial-getty@.service.d/` | the terminal of the host logs `user` in; `console=` on the kernel command line picks the terminal |
| User | `settings.env`, `images/hooks/web.sh`, `/etc/sudoers.d/guest-user` | `user` (uid 1000) with sudo and no password; name, uid and language have one place |
| Disks | `/usr/lib/udev/rules.d/61-guest-kwblk.rules`, `62-guest-role.rules` | `/dev/disk/by-*` links for the disks of the unkernel host (`wd*`), so `LABEL=` works in `/etc/fstab`; `/dev/disk/by-role/` on each engine |
| Power off | `guest-clean-disk.service` | unmounts the root from an initramfs, so the persistent disk is clean |
| Host sessions | `guest-sessions.service` | the session server of the base initramfs (`vm.exec` of the SDK), on vsock from the host only |
| apt | `images/hooks/web.sh` | the live archive of Debian, with the package lists of the snapshot and the parsed cache of apt, so that the first `apt install` needs no `apt update` |
| Containers | `/usr/lib/tmpfiles.d/guest-state.conf` | the stores of podman, docker and containerd are on the persistent disk, not on the overlay |
| Swap | `cmdline` | `kw.zram=50%`: the base initramfs swaps on zram before systemd starts |

The files are in `images/files/web/` (this Debian) and `images/files/guest/` (what
each system with systemd can use; `images/hooks/guest.sh` installs them). No file of systemd changes: drop-ins,
masks, presets and rules are the interfaces that systemd gives a distribution
for this. The leaf takes a first boot from 27 starts of `systemd-executor` to
15, and from 1,836 to 1,469 million user instructions up to the prompt.

`kwroot.sh record` boots the image and writes `boot-files.arm64` again, the
files that a boot and `guest settings` read. Do it after a change of what they run: a list
that is behind costs a few more requests, nothing else.

Address space layout randomisation is off in the guest by default, a choice
of the base initramfs (`kernels/unkernel/OPTIONS.md` has the cost).

## The descriptions

A host must have no name and no number of this image in its code. Three JSON
files tell it what it needs:

| File | Schema | From | What |
| --- | --- | --- | --- |
| `unkernel-artifact.json` | `podos-artifact-2` | `kernels/unkernel/artifact.py` | the variants of the kernel bundle: width and limit of the memory, the most CPUs, SHA-256 |
| `web-arm64.kwroot.json` | `podos-machine-1` | `kwroot.sh` | the engine, the guest CPU, the root with its SHA-256, the label of each disk role, the kernel command line, the console, the account, the place for folders of the PC (`folders`), the path, the version and the time limits of the guest program, the parts of the checks |
| `web-set.json` | `podos-set-1` | `describe.py` | the two above, and the abilities of the kernel, the packs, and each golden snapshot with its kernel, memory, CPUs, devices and restore ABI |

A name like `web-arm64` is a label. The SHA-256 is the identity.

These are a part of the disk of a user, and must not change:

* `root.name` (`debian`): the changes of a machine are in
  `/data/distros/NAME/` of its disk.
* The labels `kwroot` and `kwdata`: the base initramfs finds the disks by
  label, not by their order. In the guest `/dev/disk/by-role/` has `base`,
  `changes` and `packages`.
* The layers of a machine: each erofs with the label `kwlayer-NN` that the host
  attaches lies between the image and the changes. With other layers than those
  that a machine was made with, it starts without its changes (safe mode).
* The image of a machine. The upper layer of the disk has the package database
  of that image, so a machine keeps the image that it started with, by
  SHA-256, and gets new packages with `apt`. A new image is for new machines.
  The kernel bundle can change at each cold boot. Check 14 upgrades an old
  machine that its user has changed.

## Snapshots

The host stores a machine with `vm.snapshot()` of the SDK and starts it again
later. The guest side is one program, `agent.path` of the descriptor. The host
runs it as root (`vm.exec(PATH, ["--limit", SECONDS, OPERATION], { user:
"root" })`), waits for its end, and reads the last line of the output:

```json
{"op":"suspend","ok":false,"ms":812,"faults":[{"step":"sleep/backup","code":"exit","exit":1}]}
```

| Operation | When | What | After a fault |
| --- | --- | --- | --- |
| `ready` | after a cold start | waits for the end of the boot; the result has `state` (of systemd), `kernel`, `cpus` and `memoryMiB`: what really started | `degraded`: a unit has failed, the machine runs |
| `checkpoint` | before a snapshot after which the machine goes on | `guest-checkpoint.target`, sync of the journal, the disk and the folders of the PC (`"folders":"late"`: a folder did not take all in 3 s) | the machine goes on; do not store |
| `suspend` | before a snapshot after which the machine stops | the `system-sleep` programs with `pre hibernate`, `guest-suspend.target`, sync | the program has undone its steps; the machine goes on; do not store |
| `resume` | after each restore, and after a `suspend` when the machine goes on after all (then with `--same-network`: no new lease). With `--new-link` (`agent.abilities` has `new-link`) it ends each TCP connection through the network of the host, and `ended` is their number: for a machine that goes on in another page or worker. With `new-link-ms` in the abilities, `--new-link=MS` spares the connections since the return: MS is how long Linux has been running again, and must not be more than the real time | a new lease, an empty DNS cache, `guest-resume.target`, the `system-sleep` programs with `post hibernate` | the machine runs; tell the user |
| `identity` | after the first restore of a copy of the golden snapshot | a new machine id, boot id, host name and SSH host keys (when SSH is on), with `--mac ADDRESS` another address of the Ethernet link, `guest-identity.target`; then the console, a new journal and what `resume` does. The network goes on with its address, and networkd asks for a lease with the new address of the link | there is no console: throw the copy away and boot cold, or try again |
| `space FREE` | when the host has a limit for the disk | programs can use FREE more bytes, then they get "no space left", root too; `none` ends the limit; at a boot `bunix.free=BYTES` on the kernel command line does it before the login. The result has `avail` and `used`. It writes nothing to the disk | the limit of the host itself holds |
| `serve` | while the machine runs | stays, and answers each line of the input with a line of JSON: `m` the memory in bytes, `s` the stopped programs, `j` the work of the user that must not stop (`{"jobs":[{"pid":9,"name":"make","why":"running"}]}`; the others are `network` and `timer`), `d` drops the clean page cache, `c MS` sets the clock (ms since 1970), `f FREE` as `space` | start it again |
| `settings`, `install`, `remove`, `check`, `try` | the setup of a machine | `guest-settings` (host name, full name, time zone, language, keyboard) and `guest-packages` (apt), which print a line of progress `{"at":40,"of":100,"what":"python3"}` before the result. Their limit in the descriptor is the longest silence, not the whole time | the code of the fault is `network`, `full`, `name` or `exit`; `remove` leaves the packages of the image alone and names them in `kept`; a second `install` repairs what a cut left |
| `maintain` | a boot and a resume call it | the work of each day (cleaning, the backup of the package database), if it is due. `guest-maintenance.target` has it, in place of timers: a write at another time makes a stored machine old | the next boot or resume tries again |
| `stop` | at the end | unmounts the folders of the PC (9p; some seconds at most for each), then a power off, with a clean disk | stop the machine from outside |
| `template` | once, in the build of the golden snapshot | refuses a machine with a failed unit; stops the console and the sessions; removes the machine id, the SSH host keys, the host name and the journal, and starts PID 1 and networkd again with no machine id in their memory; at the end it checks that nothing came back, and the disk has the mark of a template | the build stops |

Two machines never share an identity in silence. `identity` ends with a fault
(step `identity`, exit 2 or 3) on a disk without the mark of a template, and
when the template still has a machine id. `guest-identity blank` names what is
left of an identity: the machine id, the host name, the random seed, SSH host
keys, state of DHCP, the journal. `template` and `golden.mjs` both ask it, and a
host must not store a template whose result is not `"ok":true`.

The descriptor has a limit for each operation that the system knows. An
operation with no limit there is not an ability of the system, and a host must
work without it. The limit of `serve` is 0: it stays.

A fault has the code `exit` or `timeout`. The limit is for all steps of the
operation; the undo of `suspend` has 30 s more. The host must have a limit of
its own on top, because a guest can hang.

A unit joins with `WantedBy=` one of the targets (its fault does not count) or
`RequiredBy=` (it does). The kernel does the rest of a restore by itself: it
sets the clock, gives new random numbers, wipes the random state of programs
(`MADV_WIPEONFORK`) and resets connections.

`golden.mjs` makes the golden snapshot and its disk from a bundle and a
`kwroot` image. Rules for the host:

1. Store the golden snapshot and its disk together, and give each user a copy
   of both. Show the terminal only after `identity` ends with `"ok":true`. The
   result has the new host name (`host`).
2. A snapshot is valid only with the generation of the disk that it was made
   with. The SDK refuses another one. Then delete the snapshot and boot from
   the disk.
3. Any write after a restore makes the stored snapshot stale. So a crash is a
   cold boot; the journal of ext4 brings the disk back.
4. Store the restore ABI (`restore-abi.mjs`) with each snapshot: one id for the
   kernel bundle, the state that the SDK stores of its devices, and the set of
   devices. With another id, boot cold. Compare memory size, CPU count and
   disks one by one.
5. Take the kernel, the SDK (`unkernel-sdk.tar.gz`), the image and the snapshot of
   one release. `fit.mjs` checks that they fit, and each run of `web.yml` runs it.
6. A snapshot is a cache, never the only way to start. Make one golden snapshot
   for each profile that the host offers (`golden.mjs --name`), and start any
   other profile cold.

The memory layout of the services that `template` does not stop is the same in
each copy of the golden snapshot.
