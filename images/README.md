# images/

The userland images of podos (`docs/design.md`, section 4): Debian 13
(trixie) from `snapshot.debian.org` at the date of `pin.env`, for amd64 and
arm64.

| Image | Layers | Use |
| --- | --- | --- |
| `agent-box` | `base`, `build`, `agent` | the untrusted box of an agent: podvm's container and VM rungs, the throwaway machines of PodUtils/podvm#716, the box of PodUtils/podinit#6 |
| `host` | `base`, `build`, `host` | the trusted host image of `podinit adopt` and `replace` (PodUtils/podinit#7) |

| Layer | Contents |
| --- | --- |
| `base` | `layers/base.list` (systemd, OpenSSH server, nftables, iptables, WireGuard tools, sudo, earlyoom, curl, git, PyYAML (`python3-yaml`), the apt lists) and `files/base/` (TCP defaults per network namespace, SSH host keys made at first boot) |
| `build` | `layers/build.list` (build-essential, CMake, Ninja, Python, Docker with `docker-cli`, shellcheck) and Rust from the pinned tarball in `/usr/local` |
| `agent` | the user `agent` (uid 1000, groups `sudo` and `docker`), `/workspace`, `files/agent/` (a sudoers rule, a swapfile in `/var/lib/podos` of RAM size, at most 4 GiB and half the free space, made at the first boot of a VM and ordered before `swap.target` without a cycle with `tmp.mount`; `vm.swappiness=100` and `vm.page-cluster=0`; `/tmp` a tmpfs of at most 25% of the RAM, so put the target directory of a large build in `/workspace`) |
| `host` | podssh from its pinned release in `/usr/local/bin` |

No image holds an SSH host key, a machine id, an `authorized_keys` file or
tailnet state. The `agent-box` image also holds no `AGENTS.md`, no sudoers
rule of the operator, no podssh or podnode, and no PEM private key outside
the documentation and test data of packages (`tools/trustcheck.py`).

## Build

```sh
sudo images/build.sh agent-box amd64      # roots, layers, formats, check, smoke, dist
sudo images/build.sh host arm64           # on an arm64 host, or with qemu-user in binfmt_misc
```

Host packages: `mmdebstrap debian-archive-keyring erofs-utils e2fsprogs
python3 xz-utils zstd`. `.github/workflows/images.yml` builds each image on a
native runner of each architecture and, with input `release`, publishes a
release.

## Outputs

| File | Format |
| --- | --- |
| `IMAGE-ARCH.oci.tar` | an OCI image layout (one gzip layer per podos layer) in a tar; `skopeo copy oci-archive:IMAGE-ARCH.oci.tar ...` or `podman load` reads it |
| `IMAGE-ARCH.erofs` | the root as erofs (lz4hc), for the machine, uml and unkernel rungs |
| `IMAGE-ARCH.ext4.zst` | the root as ext4 (zstd-compressed: a release asset is at most 2 GiB), for rungs without erofs and for the cross-rung check |
| `IMAGE-ARCH.packages.txt` | each Debian package and its version |
| `IMAGE-ARCH.BUILDINFO.txt` | the pins, the hashes of the inputs, the OCI manifest digest and the smoke result |

Each file is deterministic: `SOURCE_DATE_EPOCH` of `pin.env` for each time
stamp, a UUID derived from the name for each file system, sorted tars with
owner 0 and no owner names, gzip with no name and time. The bytes of
`IMAGE-ARCH.ext4.zst` depend on the zstd version of the build host;
`BUILDINFO.txt` gives the hash of the decompressed ext4, which does not.
The OCI tar, the erofs image and the decompressed ext4 are equal between
a GitHub runner and another Ubuntu 24.04 host.

## Cross-rung check

`images/boot/check.sh IMAGE.ext4 ARCH RUNG KERNEL WORKDIR` boots the ext4
root on one rung and keeps the JSON line of `/usr/lib/podos/verify`
(`files/base/`) in `WORKDIR/RUNG.json`. The rungs are `container` (a
chroot in new PID and mount namespaces, root needed), `tcg` (a full systemd
boot under QEMU), `kvm` (QEMU with `/dev/kvm`), and `uml` (amd64 only). The
machine rungs use the kernels `native-ARCH` and `uml`, and the static QEMU of
a podos release (`kernels/linux/boot/qemu.sh`), not the QEMU of the host.
`images/boot/compare.py` checks that the lines of all rungs agree.

The line also holds the state of systemd: `cycles` (each `Found ordering
cycle` of `systemd-analyze verify default.target` as root and as the user
1000, and of the journal of the boot), `failed_mounts`, the type of `/tmp`,
`devpts` and the swap size. `check.sh` fails on a cycle on each rung, and
on a failed mount or a broken `/dev/pts` on a machine rung.
`BOOT_FIXTURE=cycle` adds the cycle units of `boot/fixtures/` to the copy
of the image: the check must then fail. The `smoke` step of `build.sh`
runs `boot/units.sh` on the tree of the image (no ordering cycle, and its
self-test with the fixture), and requires that `bash -l -c true`,
`sh -c true` and `su - agent -c true` print nothing on stdout.
`release.yml` runs the check for each image on amd64 (`container`, `tcg`,
`kvm` when the runner has KVM, `uml`) and on arm64 (`tcg`) and publishes each
line as `IMAGE-ARCH-RUNG.json`.

## Publishing

`release.yml` publishes the OCI images on `ghcr.io/podutils/podos/IMAGE` as
one index of both architectures. The tags are `debian13`, `debian13-ARCH`,
and the release tag.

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
| `incus/incus-offline` | the guest side, in the bundle: `verify`, `install`, `check`, `canary` |
| `incus/preseed.yaml` | in the bundle: a `dir` pool `default`, a `default` profile with a root disk and no NIC, no TCP address |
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
`InRelease`. APT then resolves `incus-base` and `incus-client` with the
dpkg status of the base and no recommends. Each `.deb` must have the size
and SHA-256 of the signed index. The outputs are
`incus-IMAGE-ARCH.erofs` (deterministic), `incus-IMAGE-ARCH.manifest`
and `SHA256SUMS`. Host packages: `apt sqv curl e2fsprogs xz-utils
erofs-utils`.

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
`uid_map` from 0 to a nonzero outer UID with at least 65536 IDs, only
`lo`, and the `uname -r` of the guest. The script never uses the network,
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
