# images/

The userland images of podos (`docs/design.md`, section 4): Debian 13
(trixie) from `snapshot.debian.org` at the date of `pin.env`, for amd64 and
arm64.

| Image | Layers | Use |
| --- | --- | --- |
| `agent-box` | `base`, `build`, `agent` | the untrusted box of an agent: podvm's container and VM rungs, the throwaway machines of PodUtils/podvm#716, the box of PodUtils/podinit#6 |
| `agent-box-dev` | `base`, `build`, `agent`, `dev` | the dev profile of `agent-box` (GitHub #21): the check scripts of the PodUtils repositories run in it with no package installed at run time |
| `agent-box-browser` | `base`, `build`, `agent`, `browser` | `agent-box` with Chromium, for tests with a page (PodUtils/podinit#6, `+browser`) |
| `agent-box-dind` | `base`, `build`, `agent`, `dind` | `agent-box` with Docker for the box itself, also with no systemd and no root (PodUtils/podinit#6, `+dind`) |
| `web` | `base`, `web` | the system of the browser product: stock systemd on the unkernel bundle in a tab, or on another small engine ([web/README.md](web/README.md)) |
| `host` | `base`, `build`, `host` | the trusted host image of `podinit adopt` and `replace` (PodUtils/podinit#7) |

| Layer | Contents |
| --- | --- |
| `base` | `layers/base.list` (systemd, OpenSSH server, nftables, iptables, WireGuard tools, sudo, earlyoom, curl, git, PyYAML (`python3-yaml`), the apt lists) and `files/base/` (TCP defaults per network namespace, SSH host keys made at first boot) |
| `build` | `layers/build.list` (build-essential, CMake, Ninja, Python, Docker with `docker-cli`, shellcheck) and Rust from the pinned tarball in `/usr/local` |
| `agent` | the user `agent` (uid 1000, groups `sudo` and `docker`), `/workspace`, `files/agent/` (a sudoers rule, a swapfile in `/var/lib/podos` of RAM size, at most 4 GiB and half the free space, made at the first boot of a VM and ordered before `swap.target` without a cycle with `tmp.mount`; `vm.swappiness=100` and `vm.page-cluster=0`; `/tmp` a tmpfs of at most 25% of the RAM, so put the target directory of a large build in `/workspace`; a `docker.service.d` drop-in with the two `DOCKER-USER` rules of `incusbr0`, see Incus in the guest) |
| `web` | `layers/web.list` (resolved, the user D-Bus, some tools), `files/guest/` (the contract with the host, for each system with systemd), `files/web/`, `hooks/guest.sh` and `hooks/web.sh`: the user `user` (uid 1000) with sudo and no password, networkd, a console login, a persistent and small journal, SSH off, the package lists of the live archive |
| `host` | podssh from its pinned release in `/usr/local/bin` |
| `dev` | `layers/dev.list` (groff, mandoc, dash, busybox-static, cpio, clang, lld, musl-tools, openssl, tmux, qemu-utils for `qemu-img`, PyYAML), `files/dev/`, and the static programs of `pin.env` in `/usr/local` (below) |

The `dev` step of `hooks/customize.sh` installs these pins of `pin.env`.
`build.sh` checks the SHA-256 of each file before the step.

| Program | Version | Source |
| --- | --- | --- |
| rustup | 1.29.3 | `rustup-init` of `static.rust-lang.org` (the static musl build) |
| Rust | 1.99.1 (`clippy`, `rustfmt`, `rust-std` of the host, `x86_64-unknown-linux-musl`, `aarch64-unknown-linux-musl`) | the dist files of the pinned channel manifest (`tools/rustdist.py`) |
| zig | 0.17.1 | `PodUtils/static-pkgs` release `zig-0.17.1` (the archive: `bin/zig` and `lib/zig`) |
| cargo-zigbuild | 0.24.1 | `PodUtils/static-pkgs` release `cargo-zigbuild-0.24.1` |
| cargo-deny | 0.22.2 | `PodUtils/static-pkgs` release `cargo-deny-0.22.2.1` |
| actionlint | 1.7.12 | `PodUtils/static-pkgs` release `actionlint-1.7.12.1` |
| shellcheck | 0.12.0 | `PodUtils/static-pkgs` release `shellcheck-0.12.0` (before the Debian shellcheck of `build` in `PATH`) |
| node | 26.14.0 (with the Temporal API) | `PodUtils/static-pkgs` release `node-26.14.0.1` |

The Rust of the `build` layer goes away in `dev`: rustup takes its names
in `/usr/local/bin` (the proxies are links to `/usr/local/bin/rustup`).
rustup installs the toolchain from a local dist mirror of the pinned files
with no network (`RUSTUP_DIST_SERVER=file://...`, in a new network
namespace), so the first use in the guest needs no network for the pinned
version. A `rust-toolchain.toml` that names `1.99.1` with these components
and targets works offline; another version or component needs the
network. `RUSTUP_HOME` is `/usr/local/rustup`, owned by `agent` (uid
1000): `/etc/profile.d/podos-rust.sh` sets it, and the link `~/.rustup` of
`root`, `agent` and `/etc/skel` finds it for a shell that reads no
profile. `CARGO_HOME` is the default `~/.cargo` of each user.
cargo-nextest is not in the layer: no check script or workflow of
podcrates, podvm, podssh or podnet calls it (read on 2026-12-08).

## The variants with a browser and with Docker

A variant is `agent-box` and one more layer. The layers below have the same digests, so a
host that has `agent-box` downloads the last layer only.

**`agent-box-browser`** (`layers/browser.list`): `chromium`, `chromedriver` and fonts
(Liberation, DejaVu, colour emoji). Fonts for Chinese, Japanese and Korean are not in it
(90 MB): install `fonts-noto-cjk`. Chromium has its sandbox on. It needs a user namespace, or
the setuid helper of `chromium-sandbox`. A container engine with its default seccomp profile
gives neither: then give the container a profile that allows user namespaces, or start
Chromium with `--no-sandbox` and rely on the box. No file of the image switches the sandbox off.
A container has a `/dev/shm` of 64 MB: use `--shm-size=1g`, or `--disable-dev-shm-usage`.

**`agent-box-dind`** (`layers/dind.list`): `docker compose`, `docker buildx` and what Docker
without root needs. In a machine systemd starts Docker. In a container with no systemd, run

```sh
eval "$(podos-docker --env)"    # starts Docker, waits for it, sets DOCKER_HOST
docker run --rm hello-world
```

`podos-docker` takes the first way that this box allows, and says which one:

| The box | Docker runs |
| --- | --- |
| a machine, or a container with systemd | as root, by systemd |
| a privileged container | as root |
| a container that allows user namespaces | without root (rootlesskit, slirp4netns, fuse-overlayfs or overlay2) |
| a container with one id, or with no user namespace | not at all: exit code 69 and the reason |

For the third way an engine must allow `unshare`, `mount`, `/dev/net/tun` and `/dev/fuse`. For
Docker as the engine of the box: `--security-opt seccomp=unconfined --security-opt
apparmor=unconfined --security-opt systempaths=unconfined --device /dev/net/tun --device
/dev/fuse`. `NoNewPrivs` stops this way: `newuidmap` then gets no capability.

No image holds an SSH host key, a machine id, an `authorized_keys` file or
tailnet state. The `agent-box` and `agent-box-dev` images also hold no `AGENTS.md`, no
sudoers rule of the operator, no podssh or podnode, no fleet configuration
of podinit or podnode, no credential file of cargo, git, gh, docker or npm,
and no PEM private key outside the documentation and test data of packages
(`tools/trustcheck.py`).

## Incus in the guest

Keep the base `agent-box` root at its normal size. Use the optional
[Incus bundle](#the-incus-profile-opt-in) for system containers.
It installs the client, the container daemon and `dnsmasq-base` for an
opt-in bridge. It does not install QEMU. An Incus VM needs KVM; an Incus
system container does not.

For a **fresh guest**, mount a separate filesystem at `/var/lib/incus`
before the first install. For persistent state, use an existing formatted
data disk. Set its mount in the guest's `/etc/fstab` by UUID. For a
throwaway guest, a tmpfs is enough:

```sh
mkdir -p /var/lib/incus
mount -t tmpfs -o size=3G,mode=0711 tmpfs /var/lib/incus
mount -t erofs -o ro /dev/ubdb /mnt     # UML bundle disk; /dev/vdb on virtio
/mnt/podos-incus/incus-offline install-external
```

Choose the tmpfs limit for the guest RAM. The base root holds the
packages; the external filesystem holds **all** Incus state, including
the database, certificates, images and instances. A tmpfs loses this
state at shutdown. Do not mount over an existing Incus installation:
this command does not migrate it. `install-external` rejects a missing
or same-filesystem mount. It adds a guest systemd guard so the daemon
does not write to the base root if the mount is absent after a reboot.
Mount a new tmpfs and run `install-external` again to initialize a fresh
ephemeral store. Use `install` instead only if state on the root is wanted.

The default Incus profile has no NIC. For a networked container, create
a bridge named `incusbr0` and attach that bridge to its instance. Docker
sets the FORWARD policy to DROP. The image drop-in accepts traffic from
`incusbr0` and related or established traffic to it. It does not open
other bridges. See [the isolated UML test](#the-uml-test).

## Build

```sh
sudo images/build.sh agent-box amd64      # roots, layers, formats, check, smoke, dist
sudo images/build.sh agent-box-dev amd64  # also builds the root of agent-box; so do -browser and -dind
sudo images/build.sh host arm64           # on an arm64 host, or with qemu-user in binfmt_misc
```

Host packages: `mmdebstrap debian-archive-keyring erofs-utils e2fsprogs
python3 xz-utils zstd`. On a container host that refuses `mknod` (the root mode
of mmdebstrap fails there), set `PODOS_MMDEBSTRAP_MODE=unshare`. `.github/workflows/images.yml` builds each image on a
native runner of each architecture and, with input `release`, publishes a
release.

### In a container

`images/tools/container.sh ARCH COMMAND` runs a command as root in a
container with the tools of the build (`images/tools/Dockerfile`, from the
pinned snapshot):

```sh
images/tools/container.sh arm64 images/build.sh host arm64     # also on an x86_64 host
```

It needs docker (or `DOCKER=podman` as root) and Linux 6.7 or later on the
host. `images/tools/arch-ns.py` registers qemu-user in the binfmt_misc table
of a user namespace, so the table of the host does not change.

## Outputs

| File | Format |
| --- | --- |
| `IMAGE-ARCH.oci.tar` | an OCI image layout (one gzip layer per podos layer) in a tar; `docker load`, `podman load` and `skopeo copy oci-archive:IMAGE-ARCH.oci.tar ...` read it |
| `IMAGE-ARCH.erofs` | the root as erofs (lz4hc), for the machine, uml and unkernel rungs |
| `IMAGE-ARCH.ext4.zst` | the root as ext4 (zstd-compressed: a release asset is at most 2 GiB), for rungs without erofs and for the cross-rung check |
| `web-arm64.kwroot.erofs` | the root of `web` for the unkernel bundle (`web/kwroot.sh`): erofs with zstd, the label `kwroot` and the files of a boot first; `web-arm64.kwroot.json` describes it for a host |
| `IMAGE-ARCH.packages.txt` | each Debian package and its version |
| `IMAGE-ARCH.BUILDINFO.txt` | the pins, the hashes of the inputs, the OCI manifest digest and the smoke result |

The `publish` job of `release.yml` adds `IMAGE-ARCH-artifact.json`
(`images/artifact.py`; the fields are in `kernels/README.md`, "The
manifest of each image"): each file with its role and SHA-256, the trust
class, the OCI manifest digest, the size, SHA-256 and mtime of the unpacked
ext4 image, the EROFS algorithms and the rungs.

Each file is deterministic: `SOURCE_DATE_EPOCH` of `pin.env` for each time
stamp, a UUID derived from the name for each file system, sorted tars with
owner 0 and no owner names, gzip with no name and time. The bytes of
`IMAGE-ARCH.ext4.zst` depend on the zstd version of the build host;
`BUILDINFO.txt` gives the hash of the decompressed ext4, which does not.
The OCI tar, the erofs image and the decompressed ext4 are equal between
a GitHub runner and another Ubuntu 24.04 host.

## Prepare a read-only base for UML

Use the same unmodified release bytes on each host. The UML COW header
records the backing size, mtime (whole seconds), and path, not a hash of
the backing contents. Supply both paths in `ubd0=machine.cow,BASE` when
the path changes. Two different backing files can have the same size and
mtime. Do not rely on the header alone.

First authenticate `SHA256SUMS` for the release tag and commit with
`scripts/verify-release.sh TAG DIR`. Stop if it fails. Obtain the manifest
pin below from that verified file, not from a digest of a local download.
Put the release's image manifest, BUILDINFO and compressed image in `DIR`.
Use a directory controlled by your account for both inputs and output.
The repository helper needs Linux, Python 3.11 or later, and zstd.

```sh
image=agent-box-amd64
manifest="$image-artifact.json"
pin=$(awk -v name="$manifest" '$2 == name { print $1 }' "$DIR/SHA256SUMS")
python3 -I images/uml-base.py prepare "$DIR/$manifest" "$DIR/$image.ext4" --manifest-sha256 "$pin"
python3 -I images/uml-base.py verify "$DIR/$manifest" "$DIR/$image.ext4" --manifest-sha256 "$pin"
```

`prepare` verifies the manifest pin, its entries for BUILDINFO and the
compressed image, and the size and SHA-256 of the unpacked image (`ext4` in the
manifest). It sets the canonical mtime of the same field. It
exposes the file read-only (0444) after verification. It never replaces
an existing destination. Read-only permissions do not prevent the owner
from changing the file. Use `verify` before accepting a backed machine.
This mode reads the base without changing its bytes, mtime or mode. Both
commands print the raw size, SHA-256, mtime, manifest pin and release in
JSON. Neither command signs inputs.

Keep machine identity and SSH keys in the seed, not in the base.
Do not edit the base with `debugfs`, even if the edit uses a fixed time.
Keep a writable data disk separate from the system backing image and
the COW. To check a proposed `ubd1` file, add `--data-disk PATH`.
This checks that the path names a distinct, nonempty regular file; it
does not format, mount, validate its file system, or enable a guest
`podos.data` seed key. The existing `podos.seed=disk:LABEL` is a
read-only seed, not that writable disk. These checks establish base
identity only. They do not establish that the COW is consistent or that
a checkpoint is portable ([#45](https://github.com/PodUtils/podos/issues/45),
[#46](https://github.com/PodUtils/podos/issues/46)).

## Cross-rung check

`images/boot/check.sh IMAGE.ext4 ARCH RUNG KERNEL WORKDIR` boots the ext4
root on one rung and keeps the JSON line of `/usr/lib/podos/verify`
(`files/base/`) in `WORKDIR/RUNG.json`. The rungs are `container` (a
chroot in new PID and mount namespaces, root needed), `tcg` (a full systemd
boot under QEMU), `kvm` (QEMU with `/dev/kvm`), and `uml` (amd64 only). The
machine rungs use the kernels `native-ARCH` and `uml-smp` (`seccomp=never`), and the static QEMU of
a podos release (`kernels/linux/boot/qemu.sh`), not the QEMU of the host.
`images/boot/compare.py` checks that the lines of all rungs agree.

The line also holds the state of systemd: `cycles` (each `Found ordering
cycle` of `systemd-analyze verify default.target` as root and as the user
1000, and of the journal of the boot), `failed_mounts`, the type of `/tmp`,
`devpts` and the swap size. `check.sh` fails on a cycle on each rung, and
on a failed mount or a broken `/dev/pts` on a machine rung. `compare.py`
accepts a line with none of these fields (a release before T-042) with
the note `no systemd unit fields`.
`BOOT_FIXTURE=cycle` adds the cycle units of `boot/fixtures/` to the copy
of the image: the check must then fail. The `smoke` step of `build.sh`
runs `boot/units.sh` on the tree of the image (no ordering cycle, and its
self-test with the fixture), and requires that `bash -l -c true`,
`sh -c true` and `su - agent -c true` print nothing on stdout. The smoke
step runs with no network (a new network namespace). For `agent-box-dev`
it runs `boot/devsmoke.sh` as `agent`: each tool prints its version, the
pinned programs are static, and a test crate with a `rust-toolchain.toml`
builds to a static program with `cargo build`, `cargo zigbuild` and
`zig cc` for the musl target of the architecture. For `agent-box-browser` and
`agent-box-dind` it runs `boot/browsersmoke.sh` and `boot/dindsmoke.sh` with the tree as the root of
new namespaces (`boot/boxrun.sh`): the kernel gives a program in a chroot no user namespace.
`boot/smoke-uml.sh` runs the same tests in a booted guest, and `boot/dind-container.sh` runs
Docker in a container with no `--privileged`. A build host whose containers get no cgroup
needs `PODOS_SMOKE_LIMITED=1`: the output then says that no container ran.
`release.yml` runs the check for each image on amd64 (`container`, `tcg`,
`kvm` when the runner has KVM, `uml`) and on arm64 (`tcg`) and publishes each
line as `IMAGE-ARCH-RUNG.json`.

## A separate data disk for an agent-box UML guest

Give each machine its own trusted, writable ext4 data disk in slot
`ubd1`. Select it with `podos.data=disk:LABEL`. The system disk stays
in `ubd0`. This opt-in applies to `agent-box` and `agent-box-dev`, not
the host image. It is independent of the existing read-only
`podos.seed=disk:LABEL` identity seed and needs a different label.
Without `podos.data` the image uses its usual root-volume directories.

To make a new sparse file without replacing an existing file:

```sh
dir=$(mktemp -d) || exit 1
truncate -s 8G "$dir/data.ext4" && mkfs.ext4 -q -L PODOS_STATE "$dir/data.ext4"
# Add these arguments to the UML invocation:
# ubd1=/absolute/path/to/data.ext4 podos.data=disk:PODOS_STATE
```

The label must be unique on attached disks and at most 16 ASCII letters,
digits, dots, hyphens or underscores. The guest accepts only the whole
second UML disk (`/dev/ubdb`). It refuses a partition, another disk, a
disk already in use, a duplicate label, and a disk without ext4. It does
not format a disk, move existing root files, or resize an image.

On an empty filesystem the guest creates `home/agent`, `docker`, and
`workspace` with the image's numeric owners. It bind-mounts `home/`
on `/home`, `docker/` on `/var/lib/docker`, and `workspace/` on
`/workspace`. Existing top-level directories must be real directories
with the expected owner, not links. Home contents on the system root
are hidden rather than copied. Use the identity seed for new keys.
A requested disk is a requirement of Docker, SSH, user sessions, the
identity seed and local filesystems. A bad request must not silently
write new state onto the system disk. Inspect
`journalctl -u podos-data.service` to find the cause.

Attach the disk to **one** guest at a time. Treat its contents as trusted
machine state. This is not a backup of running containers or a guarantee
of a consistent live snapshot. Stop the guest before moving the disk.
The UML COW issue [#45](https://github.com/PodUtils/podos/issues/45)
is separate.

Use `images/boot/data-disk-boot.sh KERNEL KERNEL_SHA256 IMAGE.ext4
IMAGE_SHA256 NEW_DIR` on an amd64 Linux host with e2fsprogs and free
space for two disposable image copies. Start with an agent-box image
that contains the data-disk unit. The check verifies the input digests,
uses no root privileges on the host, and runs with no COW. It opens
fresh system-disk copies for each boot. It keeps the same independent
data disk to test persistence. Set `UML_MCONSOLE` to the absolute path
of the static client for an optional bounded, read-only version check.

## Run agent-box under UML with a network

`agent-box` and `agent-box-dev` hold one seed (GitHub #33). The caller gives
the identity and the network of a machine with two kernel command-line keys
and one seed directory. No `debugfs` edit is necessary.

Transport. The guest needs a vector interface (`vec0`) on a transport of the
UML kernel (`kernels/README.md`, "The network of a UML kernel"). Use `bess`
with `slirp4netns --target-type=bess` (no root), or `tap` (root or
`CAP_NET_ADMIN`; the kernels of T-053 and later). The kernel needs `rw` on
its command line: with a read-only root, sshd has no host keys.

Address. `etc/systemd/network/10-podos-vec.network` matches `Name=vec*` and
asks for DHCP and an IPv6 router advertisement. With `slirp4netns` the
guest gets 10.0.2.100/24 and the gateway 10.0.2.2. For a static address,
put a `network/*.network` file in the seed. `systemd-networkd` takes the
first file by name that matches a link, so name the seed file before
`10-podos-vec.network` (for example `05-seed.network`).

DNS. With no `resolv.conf` in the seed, the image keeps its default (one
comment line, no resolver), and DHCP does not set DNS (the image has no
`systemd-resolved`). The caller sets DNS with the seed. With `slirp4netns`
the resolver is `nameserver 10.0.2.3`.

Seed keys of the kernel command line (`/proc/cmdline`):

| Key | Value |
| --- | --- |
| `podos.seed=hostfs:PATH` | UML: a directory of the host, mounted with `mount -t hostfs -o ro,hostfs=PATH`. `PATH` is `/NAME` of a share `hostfs.NAME=DIR` of the kernel command line, or a directory below its `hostfs=DIR` |
| `podos.seed=9p:TAG` | a 9p share (`trans=virtio`, `version=9p2000.L`, read-only) |
| `podos.seed=virtiofs:TAG` | a virtiofs share, read-only |
| `podos.seed=disk:LABEL` | a file system with the label `LABEL`, read-only |
| `podos.hostname=NAME` | the host name: letters, digits, hyphens and dots, at most 64 characters, at most 63 a label. It wins over the file `hostname`. An invalid name is ignored with a journal line. |

Files of the seed directory (each one is optional):

| File | Action |
| --- | --- |
| `hostname` | the host name (first line); written to `/etc/hostname` and set with `hostname` |
| `authorized_keys` | installed for the user `agent` (`~/.ssh`, mode 700 and 600) |
| `authorized_keys.root` | installed for `root`; root has no key without this file |
| `resolv.conf` | copied to `/etc/resolv.conf` |
| `network/*.network` | copied to `/run/systemd/network/` |
| `run` | an executable, run once as root after the network is up (it waits at most 30 s for a default route), with a timeout of 300 s; its output goes to the journal. Use it for a join command. |

`podos-seed.service` reads the seed before `network-pre.target`,
`systemd-networkd`, `ssh` and `systemd-hostnamed`. It runs only with a
`podos.seed` or `podos.hostname` key, and not in a container.
`podos-seed-run.service` runs the file `run`. Each step writes one line to
the journal (`journalctl -u podos-seed -u podos-seed-run`). A missing seed
is not an error. A bad seed (a failed mount, an invalid host name) logs one
line and the boot goes on. The seed stays mounted at `/run/podos/seed`; a
`run` file can read other files of it. `nss-myhostname` resolves the host
name, so `/etc/hosts` needs no line for it.

An example. The seed directory holds `authorized_keys` and `run`:

```sh
mkdir -p /srv/seed && cp ~/.ssh/id_ed25519.pub /srv/seed/authorized_keys
slirp4netns --target-type=bess /srv/net.sock &
uml-smp-linux seccomp=on ncpus=4 mem=2G umid=box1 ubd0=box1.cow,agent-box-amd64.ext4 \
	root=/dev/ubda rw vec0:transport=bess,dst=/srv/net.sock,src=/srv/uml.sock \
	hostfs.seed=/srv/seed podos.seed=hostfs:/seed podos.hostname=box1
```

Memory. UML keeps `mem=` in a file. Keep that file on a tmpfs: on a disk
the host writes back the guest memory, and the guest can stall
(`kernels/README.md`, "The memory file of a UML kernel"). The kernels with
patch `0034` move the file to `/dev/shm` when `TMPDIR` is on a disk.

`images/boot/seed-test.sh` tests the parser of the command line and the
early steps (`scripts/check.sh seed`).

## Publishing

`release.yml` publishes the OCI images on `ghcr.io/podutils/podos/IMAGE` as
one index of both architectures. The tags are `debian13`, `debian13-ARCH`,
and the release tag. `agent-box-dev` goes to `ghcr.io/podutils/podos/agent-box`
with the tags `dev-debian13`, `dev-debian13-ARCH` and `dev-TAG`. `agent-box-browser` and
`agent-box-dind` have the same tags with `browser-` and `dind-`.

## The Incus profile (opt-in)

The Incus profile runs unprivileged Incus containers inside a podos guest
(GitHub #23). It is an add-on bundle for one base image and one
architecture. The default `agent-box` does not change: it holds no Incus
package and no script of the profile. podos builds no Incus (call C5 of
`docs/decisions.md`): the bundle holds the Debian package closure of the
pinned snapshot.

| File | Use |
| --- | --- |
| `incus/closure.sh` | the build side: resolve, download, check and bundle the closure |
| `incus/incus-offline` | the guest side: `verify`, `install`, `install-external`, `check`, `canary` |
| `incus/preseed.yaml` | in the bundle: a `dir` pool `default`, a `default` profile with a root disk and no NIC, no TCP address |
| `incus/chroot.sh` | runs `closure.sh` in a Debian 13 chroot of the pinned snapshot (for hosts such as Ubuntu 24.04, whose `sqv` has no `--cleartext`) |
| `incus/kvm-test.sh`, `incus/guest-test.sh` | the KVM test: the negative cases, install, check and canary in a guest with no NIC |

### Make a bundle

```sh
zstd -d agent-box-amd64.ext4.zst
sudo images/incus/closure.sh agent-box-amd64.ext4 agent-box amd64 out
```

`closure.sh` reads `/etc/podos-image`, `/var/lib/dpkg/status` and
`/usr/share/keyrings/debian-archive-keyring.pgp` of the base with
`debugfs` (no mount). It checks the `InRelease` of `trixie`,
`trixie-updates` and `trixie-security` at the snapshot of `pin.env` with
the keyring of the base (`sqv`), and each `Packages.xz` against its
`InRelease`. APT then resolves `incus-base`, `incus-client` and `dnsmasq-base` with the
dpkg status of the base and no recommends. Each `.deb` must have the size
and SHA-256 of the signed index. The outputs are
`incus-IMAGE-ARCH.erofs` (deterministic), `incus-IMAGE-ARCH.manifest`
and `SHA256SUMS`. Host packages: `apt sqv curl e2fsprogs xz-utils
erofs-utils`. On another host, as root with `mmdebstrap` and
`debian-archive-keyring`:

```sh
sudo images/incus/chroot.sh agent-box-amd64.ext4 agent-box amd64 out
```

The bundle (directory `podos-incus/`) holds `MANIFEST`, `incus-offline`,
`preseed.yaml`, `debs/`, `fixture/` (`busybox-static` for the canary) and
`index/NAME/` (`InRelease`, `Packages.xz`). `MANIFEST` has one record per
line:

| Line | Fields |
| --- | --- |
| `podos-incus-manifest 1` | the format |
| `image`, `arch` | the base image and its Debian architecture |
| `base-packages-sha256` | the SHA-256 of the sorted `PACKAGE VERSION` lines of the base: `packages_sha256` of `/usr/lib/podos/verify`, and the SHA-256 of `IMAGE-ARCH.packages.txt` |
| `base-ext4-sha256` | the SHA-256 of the decompressed ext4 (a record; a booted image changes) |
| `snapshot`, `roots` | the Debian snapshot and the root packages |
| `index NAME INRELEASE-SHA256 PACKAGES-SHA256` | one signed index |
| `deb PACKAGE VERSION ARCH SIZE SHA256 PATH INDEX` | one package of the closure, in APT order |
| `fixture PACKAGE VERSION ARCH SIZE SHA256 PATH INDEX` | a package of the canary that is not installed |
| `file SHA256 PATH` | a script of the bundle |

### Use a bundle in a guest

Attach the erofs file as a read-only disk, then as root:

```sh
mount -t erofs -o ro /dev/vdb /mnt
/mnt/podos-incus/incus-offline install   # verify, dpkg --unpack, dpkg --configure -a, preseed, check
/mnt/podos-incus/incus-offline check     # the readiness check and the versions
/mnt/podos-incus/incus-offline canary    # the BusyBox canary, then delete it
```

`verify` checks `/etc/podos-image`, `dpkg --print-architecture`, the
package set of the guest (until the closure is installed), the signature
of each `InRelease` with the keyring of the guest, and the size and
SHA-256 of each file against `MANIFEST` and the signed index. `install`
requires an empty `dpkg --audit` and `incus admin waitready
--timeout=20`. `check` requires the pool `default` with the driver `dir`,
a `default` profile with a disk and no NIC, no `core.https_address`, no
TCP listener of `incusd` and no managed network. `canary` imports a
tarball image (`metadata.yaml`, a static BusyBox `rootfs/`, a marker),
starts it with `security.privileged=false`, and requires the marker, an
`uid_map` from 0 to a nonzero outer UID with at least 65536 IDs, no
attached NIC, and the `uname -r` of the guest. A kernel can also create an
inactive `sit0` fallback. The canary checks its type, flags and addresses. The script never uses the network,
never calls APT and never makes a privileged container.

| Exit | Diagnostic |
| --- | --- |
| 10 | `no signed payload source: ...` (no bundle, no `MANIFEST`, no index, a bad signature) |
| 11 | `bad digest: ...` (a file is not as in `MANIFEST` or not in the signed index) |
| 12 | `image mismatch: ...` or `arch mismatch: ...` |
| 13 | `missing package: ...` |
| 14 | `dpkg failed: ...` |
| 15 | `not ready: ...` |
| 16 | `canary failed: ...` |
| 17 | Missing or invalid external state mount or guard |
| 64 | usage |

### The KVM test

```sh
images/incus/kvm-test.sh native-x86_64-bzImage agent-box-amd64.ext4 out/incus-agent-box-amd64.erofs work
```

It boots a copy of the base with the static QEMU of `qemu.env`, KVM,
1.5 GiB, `-nic none` and the bundle as a read-only disk. The guest runs
the negative cases first, then `verify`, `install`, `check`, `canary` and
a second `install`. The last line must be `PODOS-INCUS-RESULT pass`. The
profile is qualified on KVM amd64 only. TCG and arm64 are `unqualified`
until the same test passes on them.

### The UML test

Use the matching base and bundle. Verify the kernel and release assets
before the test. The kernel runs on the host. The container fixture is a
trusted BusyBox image made from the signed package in the bundle.

```sh
images/incus/uml-test.sh ./uml-smp-linux agent-box-amd64.ext4 incus-agent-box-amd64.erofs incus-uml.log
```

The test runs on x86_64 with no KVM and no host network interface. It
needs `debugfs`, room for a disposable copy of the base, and 2 GiB guest
RAM. It puts the source Docker drop-in on the copy. It does not change
the input root or host firewall. It checks the actual cgroup quota and
CPU set, increasing throttle counts under load, and removal of the quota.
It checks a real fanotify event and active bridge VLAN filtering.
The unprivileged container must get a DHCP lease, resolve a name and
complete a certificate-verified HTTPS request before and after a Docker
restart. A different bridge must fail to reach the same peer. A reboot
with the external state missing must not start Incus on the base root.
A run passes only on `PODOS-INCUS-UML RESULT 0` and guest poweroff.

### In a release

The job `incus` of `release.yml` makes one bundle for each of
`agent-box` and `agent-box-dev`, on `amd64` and `arm64`, from the images
of the same run, with `chroot.sh` on a native runner. `host` gets no
bundle: the profile is for the untrusted agent guest. On `amd64` with a
writable `/dev/kvm`, the job runs `kvm-test.sh` with the
`native-x86_64` kernel of the run, and a failed case stops the release.
Release assets for each pair:

| Asset | Content |
| --- | --- |
| `incus-IMAGE-ARCH.erofs` | the bundle |
| `incus-IMAGE-ARCH.manifest` | a copy of its `MANIFEST` |
| `incus-IMAGE-ARCH.kvm.txt` | the `PODOS-INCUS` lines of the KVM test, or `PODOS-INCUS-RESULT unqualified (REASON)` |

`SHA256SUMS` and its signature cover each asset.
