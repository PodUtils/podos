# images/systems/

Systems beside the image web, for the same kernel bundle and the same host:
Ubuntu, Arch Linux ARM and Alpine. And the features of each system, as read-only
layers. The host knows no system: it reads `NAME.kwroot.json` (images/web/README.md,
"The descriptions") and calls one program in the guest ("Snapshots").

```sh
images/systems/build.sh alpine                      # packages, root, image
images/systems/build.sh alpine record unkernel.wasm # the files that a boot reads
images/systems/features.sh debian FEATURES code desktop desktop+code
images/web/system/run.mjs --image alpine-arm64.kwroot.erofs ...   # the checks
images/systems/features-test.mjs SRC unkernel.wasm IMAGE.erofs code.json   # a selection, in a machine
images/systems/terminal.mjs SRC unkernel.wasm IMAGE.erofs OUT   # what a new user sees
```

## A system

| File | What |
| --- | --- |
| `SYSTEM/system.env` | the pin, the version, the parts of the checks that it must pass |
| `SYSTEM/packages.list`, `packages.sh` | the packages as a root tar, from pinned files only |
| `SYSTEM/leaf.sh`, `files/` | the user, the services, the guest program |
| `SYSTEM/cmdline`, `boot-files.arm64` | the kernel command line; the files that a boot reads, first in the image |

`lib/systemd.sh` is the leaf that each system with systemd has: the guest program of
`images/files/guest`, the masks and the presets of the image web without the lines
for units that the system does not have. Alpine has OpenRC, so it has its own guest
program with the same operations. A package of Alpine joins an operation with a
program in `/etc/podos/OPERATION.d/`. The package operations follow the package
tool, not the init: `images/files/packages/` has one common part and a file each
for apt, pacman and apk.

## Pins and updates

| System | Pin | A build next year |
| --- | --- | --- |
| Ubuntu | a day of snapshot.ubuntu.com | works, the service keeps old days |
| Arch | `packages.lock`: each file with its SHA-256 | works with the files that a release keeps: the mirror drops old versions |
| Alpine | the same | the same |

Each release has `arch-packages-ID.tar` and `alpine-packages-ID.tar`: each file of the
locks, some 830 MiB, with a SHA-256 list in a `.txt` (`kept.sh`; ID is a hash of the
locks). The files are those of the distribution, unchanged and with its signatures in the
apk files; each has the licence that its own metadata names (`apk info --license`,
`pacman -Qi`), and the build recipes are in the repositories of Alpine and Arch Linux ARM. `ci.sh` takes them from the newest release
before a build, or from the release `KEPT_TAG` for an old commit. Without them the files
come from the mirror, which drops a version some days after the next one comes. The
workflow also has a cache of the files of its last good build.

A new pin: `relock.sh arch OUT` or `relock.sh alpine OUT` writes the locks of today and the
tar of their files. Then build, and run the checks. `locks.yml` does it on GitHub: its
artifact `locks-SYSTEM` is a patch for the locks, and `packages-SYSTEM` has the tar. `fetch` takes a file from `$PODOS_DL` before it asks
the mirror. The new image is for new machines. A machine keeps its
image, and updates with its own package manager (`pacman -Syu` for Arch, which does
not support the update of a part).

Arch: a package key counts when a key of the machine has signed it. That key is a
secret, so an image cannot have it. The build key of Arch Linux ARM is trusted
directly, and a hook makes the key of the machine before a new keyring needs it.

## Features

The build installs each selection that a host offers with the real package
manager. That root is the reference. From it come:

* one erofs for each feature, label `kwlayer-NN`: the paths that it adds to a system
  that has only what the feature needs;
* one small erofs for the selection, `kwlayer-99`: all that depends on the whole of
  it (package database, triggers, caches, users), and whiteouts.

`layers.py` merges them in its own model and compares each path with the reference;
`layers-mount.sh` does the same with the finished files and the overlayfs of a real
kernel. A selection that was not built is not offered.

NN is the number in `feature.json`: two digits, below 99, higher than that of each
feature it needs. The initramfs sorts by it, so the order of the disks says nothing.
A machine keeps its layers for ever. With other ones, the initramfs leaves the
changes of the user unmounted (safe mode). So a new selection is a new machine, and
"one more package" is for the package manager of the guest.

In the guest a layer is like the image: `apt purge` of a package of a layer hides its
files and frees no space. Two names of one file in a layer are one file until a
program writes to one of them.

## Names and what is in an image

A system has the name of its project: `bunix-ubuntu-26.04-terminal`. Beside it a
host says in one line that the packages come from the project, and that bunix is not
made by it. An image has all parts of the archive that a normal installation has
(Ubuntu: main, restricted, universe, multiverse), and the documents and languages of
its packages. What an image does not have is in its `packages.list`, with the reason.
