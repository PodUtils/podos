# The state of a VM that moves between hosts (GitHub #46, T-088)

A host of a hosted notebook ends after some hours, often with no warning.
The machine of a person must go on at another host, with its files, its
packages and its containers.

`vm-state` (`crates/vm-state`, one static program for each architecture)
keeps the state of the disk in a directory of the host while the machine
runs, and puts it back on a fresh image. Who runs the machine copies this
directory to a store, with a tool for backups such as restic.

## What holds

1. The directory holds one complete state at each moment: the last save,
   as after a power cut. The journal of ext4 repairs the rest.
2. A save costs what changed. The machine stands still only while the last
   changed parts are read, and no longer than 20 s, or `--still MS`.
3. A save that was cut off leaves the state before it. A damaged part is
   found, and a disk made from it cannot start.
4. It needs no kernel block device, no FUSE, no root and no reflink.

## Use

```sh
zstd -d --long=27 --sparse ubuntu-vm-amd64.ext4.zst -o disk
vm-state init disk STATE vm-20261218-b1258e1   # before anything writes to the disk
truncate -s 30G disk && e2fsck -fp disk && resize2fs disk
./linux ubd0=disk ubd.dirty=RUN/dirty ...      # the machine
vm-state save disk STATE --map RUN/dirty --program ./linux   # each few minutes
restic backup STATE                            # or another tool

# on another host
restic restore latest --target .
zstd -d --long=27 --sparse ubuntu-vm-amd64.ext4.zst -o disk  # the image that "vm-state show STATE" names
vm-state restore STATE disk                    # sets the size too: no resize2fs
```

* A save while the machine runs needs a kernel with `ubd.dirty=`:
  `uml-inproc-linux` of `vm-20261218-b15ffec` and later. `uml-smp` and `uml`
  have it from Linux 7.4 on, and `check.sh` passes with both (#65). They have
  it in no release yet.
* `init` takes a name for the image: the release tag. A restore needs the
  same image and refuses each other disk.
* `save` without `--map` and `--program` reads the whole disk. Use it after
  the machine has powered off, and for a kernel with no `ubd.dirty=`, but
  then only while the machine does not run.
* The first save after each start of the kernel also reads the whole disk:
  a new map knows nothing of the writes before it. Two seconds for some GB.
* The disk can grow while the machine runs (`kernels/README.md`, patch `0086`).
  The save after that reads the whole disk. A save takes the size that the guest
  knows, not that of the file.
* `--still MS` limits how long the machine stands still (#64). `save` knows how
  long a part took in the pass before. When the rest would take longer, or when
  the time is over, it saves nothing: the state is that of the save before, and
  the next save copies what this one left. The exit code is 3. Try again with a
  larger limit, or with none: a machine that is always busy has to be saved some
  time.
* One `vm-state` works on a directory at a time. Copy the directory when no
  save runs.
* A save prints one line for people: the time, what changed, what the directory
  holds, how long the machine stood still. Write it to `rw/saved` of the seed,
  and each login shows it.
* `vm-state` runs as the user of the machine. It stops each process that runs
  the file `--program`, so each machine needs its own copy of the kernel.

| Exit code | What |
| --- | --- |
| 0 | done |
| 1 | a fault, for example no guest runs with this map |
| 2 | the state is damaged, or the disk is not the unmodified image |
| 3 | nothing is saved: the machine would stand still for longer than `--still` |
| 64 | usage |

## How it works

**Parts.** The disk is cut into parts of 1 MiB. The directory has one file for
each part that differs from the image, and a manifest with the BLAKE3 hash of
each. So a new machine holds only its own changes. A part of zeros has no
file. `fstrim` in the guest makes freed space zeros.

**The map.** The kernel sets a byte for each part before and after it writes,
discards or zeroes (`ubd.dirty=`, patch 0049 of the UML series). The map is in
guest memory, so a mark is no system call. The driver writes its place to the
file. The comment in `arch/um/drivers/ubd_dirty.c` says why no write is lost.

**A save:**

1. Take the marks and copy these parts while the machine runs. Repeat while
   that makes the rest smaller.
2. Stop all host processes of the machine, and look again until no new one is
   there. Take the last marks, read these parts into memory, let the machine
   go on. A second process lets it go on when `vm-state` is killed.
3. Write the manifest, then rename the new parts into place. A rename of one
   directory decides: before it the old state holds, after it the new one,
   and the next command finishes the work.

**Why not a COW file.** A COW file has no history, so each copy has all
changes. Its bitmap is one more thing that must be right (#45), and each
request goes through one helper thread.

## The store

`vm-state` has no store, no encryption and no lease: a tool for backups has
them, and one tool can serve machines of other kinds too. Do not give it the
disk file itself. Measured with restic 0.20.0 on 8 CPUs, a disk of 30 GB with
1.8 GB in it, a store on the same host:

| | the disk file | the directory |
| --- | --- | --- |
| first save | 32 s | 6 s |
| again | 34 s | 1 s |
| the machine stands still | all the time, or the copy is of no one moment | not at all |

The state holds the keys of the machine. Encrypt it before it leaves the host.
Two hosts must not go on from the same state: whoever runs the machines claims
its name in the store first.

## The checks

* `vm/state/check.py VM-STATE`: no guest. Random changes, 80 saves that are
  killed, damage, another image, two programs at once.
* `vm/state/check.sh KERNEL PASST IMAGE VM-STATE WORKDIR`: host A runs a
  database, files and a container under load while it saves ten times. All its
  processes are killed and its disk is deleted. Host B restores and boots:
  each transfer that was done before the save is there, the sum of the
  accounts is right, each synced file is right, the container goes on.
  With `save` as the last word it stops after host A and leaves `state` and
  `ack` in WORKDIR. With `restore` it does the part of host B from them: so
  the two hosts can be two machines.

Measured with them on 8 CPUs, the disk on an SSD: a save of about 100 changed
parts takes 110 ms, and the machine stands still for 4 to 25 ms. A restore
takes 0.5 s after the image is unpacked.

## Open

* The same test across two real hosts of a notebook service.
* The machine can start only after all parts are there. A part that is not
  there yet would read as that of the image, which is wrong data and not a
  wait. An early start needs a disk driver that lets a read wait for its part.
