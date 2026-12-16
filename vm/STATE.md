# The state of a VM that moves between hosts (GitHub #46, T-088)

A host of a hosted notebook ends after some hours, often with no warning.
The machine of a person must go on at another host, with its files, its
packages and its containers. This page is the design for `vm/`. It replaces
the COW file of the first report for this machine.

The design is written. No part of it is built yet.

## What must hold

1. After any end of a host, the next host has the state of the last
   checkpoint: at most five minutes old, and as after a power cut. The
   journal of ext4 repairs the rest.
2. A checkpoint costs what changed, not what the disk holds, and stops the
   machine for less than a second.
3. A half-written or damaged checkpoint is never taken for a good one.
4. Two hosts never go on from the same state without somebody seeing it.
5. The store can be read by others: the state is encrypted before it leaves
   the host. It holds the keys of the machine.
6. It needs no kernel block device, no FUSE, no root and no reflink.

## Why not a COW file

`ubd0=COW,BASE` keeps the changes in one file. But the file has no history:
a checkpoint copies all changes each time. Its bitmap is one more thing that
must be right (#45), each request of a disk with a COW file goes through one
helper thread, and the header pins the mtime of the base. A disk with no COW
file is faster and simpler, and the base can be recognised by content.

## The design

**The disk** is the unpacked image, a sparse file, as today.

**Chunks.** The disk is cut into chunks of 1 MiB. The name of a chunk is a
keyed BLAKE3 hash of its contents. A chunk of zeros has no object. A chunk
that the published image holds at any place has no object either: the list of
the hashes of the image is part of the image release, and each host has the
image. So a new machine stores nothing but its own changes.

**Dirty chunks.** The ubd driver sets one bit for each chunk that it writes,
discards or zeroes, in a file that the host maps too: `ubd.dirty=FILE`. It
sets the bit before it starts the write. A request costs one atomic
operation. With no such file (another kernel) the tool hashes every allocated
chunk: about 5 s for 10 GB.

**A checkpoint** (`vm-state save`):

1. Take the bits and clear them. Read, hash, compress, encrypt and upload
   these chunks while the machine runs.
2. Stop all host processes of the machine (SIGSTOP). A finished write is in
   the file; the disk is now as after a power cut at this moment.
3. Take the bits again: what was written since step 1, some hundred chunks at
   most. Copy these chunks to a local file. Let the machine go on (SIGCONT).
   This is the whole pause.
4. Upload them. Then write the manifest: the list of chunks, the size, the
   image it builds on, the number of the generation, the hash of the manifest
   before it, the name of the host.
5. Read the manifest back, then move `current` to it. Only now the
   checkpoint counts.

When a step fails, the bits of its chunks are set again, and `current` stays.

**A restore** (`vm-state restore`): read `current`, check the manifest and
its chain, unpack the image, write the chunks over it, check each hash. The
machine can start before all chunks are there only with a kernel that waits
for them: not in the first version.

**One owner at a time.** A lease in the store names the host and an end time.
A save renews it. A restore with a lease that is still valid stops and says
who has it; `--take-over` goes on. A save of a host that has lost its lease
writes its generation beside `current` and does not move it: nothing is
overwritten, and a person decides.

**The store** is a directory with whole files that are written one time and
then renamed: a mounted drive, or any remote that `rclone` serves. Nothing in
it is changed in place but `current` and the lease. Old generations stay: the
last 12, then one for each hour of a day, then one for each day of a week.
A chunk that no manifest names goes after two days.

**Encryption.** One key for each machine, made at its first save and kept by
its owner, not in the store. XChaCha20-Poly1305 for each object; the hash of
a chunk is keyed, so that the names tell nothing about the contents.

## What is whose

* podos: the bitmap in the ubd driver, the hash list in the image release, the
  static program `vm-state`, and the test across two hosts.
* The supervisor of a host: when to save (a timer, and the moment that the
  host says that it ends), where the store is, and the key.

The generic part (chunks, manifest, lease) belongs into a crate of
`PodUtils/podcrates` when podvm wants the same for its other tiers.

## Order of work

1. `ubd.dirty=` in `uml-inproc`, with a check: write, zero and discard at
   random, and compare the bits with the chunks that differ.
2. `vm-state save|restore|verify|list` with a directory as the store.
3. The hash list of the image as a release asset.
4. The test in `vm.yml`: one runner boots, installs a package, pulls an image
   into Docker, writes a database under load, and is cut off after a save. A
   second runner restores, boots, and checks every file, the database, the
   packages and Docker. Then the same with a damaged chunk, a missing chunk,
   an old `current`, and two hosts at once: each must be refused.
5. The supervisor calls it.

## Numbers to check it against

Measured on 2026-12-08 by the report of #46 with a COW file: 193 to 202 MiB
of changes after `apt-get install`, a `docker pull`, a repository and a
database; 53 to 75 MB packed; a pause of 0.13 to 0.85 s; 23 s for a restore.
