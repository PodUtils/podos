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
