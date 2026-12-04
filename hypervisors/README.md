# hypervisors/

The hypervisors and emulators of PodUtils, built by podos (the ruling of
the owner of 2026-12-03, `docs/decisions.md`). Each is static, for amd64
and arm64 hosts. `.github/workflows/hypervisors.yml` builds each on a
native runner of each architecture and checks it there; `release.yml`
publishes it.

| Directory | What | Entry |
| --- | --- | --- |
| `qemu/` | QEMU 11.1.3, static-pie with musl: the system emulators of six guest architectures, the user-mode emulators of nine targets, `qemu-img`, the firmware data | T-021 |
| `qemu/variants/` | `qemu-pcache` (the user-mode emulators with podvm's persistent translation cache, amd64 hosts) and `qemu-pcid` (the x86_64 system emulator with PCID under TCG, amd64 and arm64 hosts), from podvm's patches | T-022 |
| `cloud-hypervisor/` | Cloud Hypervisor 55.0 from source, static musl: `cloud-hypervisor` and `ch-remote` | T-023 |
| `firecracker/` | Firecracker 1.18.0 from source, static musl: `firecracker` and `jailer` | T-024 |

## cloud-hypervisor/

```sh
hypervisors/cloud-hypervisor/build.sh amd64   # or arm64, on an x86_64 host
hypervisors/cloud-hypervisor/check.sh DIR ARCH  # on a host of ARCH
```

`build.sh` fetches the tag of `pin.env` and checks its commit, and builds
it with the Rust of `pin.env` (rustup) for `ARCH-unknown-linux-musl` with
the features of the static release of upstream. Rust brings its own musl
crt and `libc.a`; the C code of the crates (ring) compiles with the pinned
clang against `musl-dev` of the pinned Debian snapshot; the pinned
`ld.lld` links; rustc strips the symbols and maps the host paths away.
The pinned LLVM is an x86_64 build, so arm64 is a cross build. `check.sh`
runs on a host of ARCH: both binaries are static and report the version,
and on amd64 with a writable `/dev/kvm` `cloud-hypervisor` boots
`pvm-guest-vmlinux` of a podos release (by its SHA-256) to the root mount.

Assets: `cloud-hypervisor-55.0-linux-ARCH.tar.gz` (`./bin/cloud-hypervisor`,
`./bin/ch-remote`), `cloud-hypervisor-55.0.tar.xz` (the source at the tag).
Cloud Hypervisor is Apache-2.0 AND BSD-3-Clause.

## firecracker/

As `cloud-hypervisor/`, with the Rust of the tag's `rust-toolchain.toml`
(1.97.0). The C code of `aws-lc-sys` and `userfaultfd-sys` compiles against
the musl sysroot with the uapi headers (`ensure_musl_sysroot` of
`kernels/lib.sh`), and bindgen loads the libclang of the pinned LLVM with
that sysroot. The build script compiles the seccomp filters of Firecracker
with the static `libseccomp` of the pinned Debian snapshot (a host tool, not
in the binaries). `check.sh` boots `pvm-guest-vmlinux` with `--no-api` and a
config file on amd64 with KVM. Assets: `firecracker-1.18.0-linux-ARCH.tar.gz`
(`./bin/firecracker`, `./bin/jailer`), `firecracker-1.18.0.tar.xz`.
Firecracker is Apache-2.0.

## qemu/

The recipe comes from `pkgs/qemu` of PodUtils/static-pkgs at `abb0387`
(0BSD), which comes from `hermeticbuild/qemu-prebuilt` (MIT; its notice is
in `qemu/LICENSE.hermeticbuild`). The asset names are those of the
static-pkgs releases, so a consumer changes only the release URL.

```sh
hypervisors/qemu/build.sh amd64      # on an amd64 host with docker
```

`build.sh` runs `container.sh` in the Alpine image of `pin.env` (pinned by
digest) and then `check.sh` on the host. `container.sh`:

1. installs the build packages of Alpine. Alpine keeps only the newest
   build of a package, so they cannot be pinned by version; the asset
   `qemu-RELEASE-linux-ARCH.components.txt` records each package and its
   version;
2. downloads the release tarball and checks its SHA-256 and its signature
   (`qemu/keys/`), and that each file of the pinned commit is in it with
   the same bytes;
3. builds glib, libslirp and libaio from pinned sources (the `DEP_*` pins);
4. configures QEMU `--static` with KVM, curses, linux-aio, io_uring and
   slirp, and with no GUI, audio, VNC, SPICE, docs or guest agent;
5. strips each binary, checks that it is static and reports the version,
   writes the archives, and writes `qemu-RELEASE-linux-ARCH.linked.txt`:
   each input file of each static link, its owner, its licence and its
   source asset.

`check.sh` checks each archive and binary (static, `--version`), KVM in
`-accel help`, a run of the static `qemu-img` under the user-mode emulator
of the host, a boot of each system emulator with the firmware of the data
archive, and `linked.py`: each copyleft file of the link has its source
asset (the GCC runtime exception covers `libgcc` and the crt objects).

### Assets

For each host ARCH (`amd64`, `arm64`) and RELEASE (`11.1.3`, or `11.1.3.N`):

| Asset | Member |
| --- | --- |
| `qemu-system-GUEST-RELEASE-linux-ARCH.tar.gz` | `./bin/qemu-system-GUEST`, GUEST: `x86_64`, `aarch64`, `riscv64`, `loongarch64`, `ppc64`, `s390x` |
| `qemu-TARGET-RELEASE-linux-ARCH.tar.gz` | `./bin/qemu-TARGET`, TARGET: `aarch64`, `arm`, `riscv64`, `loongarch64`, `ppc64le`, `ppc64`, `s390x`, `i386`, `x86_64` |
| `qemu-img-RELEASE-linux-ARCH.tar.gz` | `./bin/qemu-img` |
| `qemu-data-RELEASE-linux-ARCH.tar.gz` | `./share/qemu/...`: the firmware, option ROMs and keymaps |
| `qemu-RELEASE-linux-ARCH.components.txt`, `qemu-RELEASE-linux-ARCH.linked.txt` | the packages of the build; the inputs of each link |
| `qemu-11.1.3.tar.xz` and `.sig`, `qemu-11.1.3-subprojects.tar.xz`, `libslirp-4.9.7.tar.xz`, `glib-2.88.4.tar.xz`, `libaio-0.3.113.tar.xz` | the source of each part of the binaries |

Unpack the binary archives and the data archive into one directory: each
emulator finds its data at `bin/../share/qemu`.

The boot checks of podos use these assets, not the QEMU of the host:
`kernels/linux/boot/qemu.sh` fetches the system emulator of a guest and the
data archive for the host by the pins of `kernels/linux/boot/qemu.env`, for
the checks of the kernel targets (`kernels/linux/boot/check.sh`) and the
cross-rung check of the images (`images/boot/check.sh`).

### Variants

`PODOS_QEMU_VARIANT=NAME hypervisors/qemu/build.sh ARCH` builds the variant
of `qemu/variants/NAME.env`: its targets and the patches of
`qemu/variants/NAME/` (from PodUtils/podvm branch `wip/qemu-patches` at
`48dc84f1`, the same bytes as the recipes of static-pkgs), checked by
`check.sh` and by `variants/check-NAME.sh`. Its archives are named
`qemu-NAME-REST` in place of `qemu-REST`, as
`qemu-pcache-riscv64-11.1.3-linux-amd64.tar.gz` (member `./bin/qemu-riscv64`)
and `qemu-pcid-system-x86_64-11.1.3-linux-ARCH.tar.gz`; each patch is a
source asset.

- `qemu-pcache`: `QEMU_PCACHE=DIR` keeps the translations of qemu-user in
  DIR across processes; `QEMU_PCACHE_VERIFY=1` translates again and
  compares. x86_64 hosts only (patch 0010). The check runs `qemu-img` under
  `qemu-x86_64` and `qemu-aarch64` with no cache, an empty cache, the warm
  cache and the verify mode: the same output each time.
- `qemu-pcid`: the CPU model `max` under TCG has `pcid` (the control build
  has not); q35 with 4 CPUs runs with SeaBIOS, qboot and `-cpu max`.

### Licence

QEMU is GPL-2.0-only as a whole (parts are GPL-2.0-or-later,
LGPL-2.1-or-later, BSD or MIT); libslirp is BSD-3-Clause; glib and libaio
are LGPL-2.1-or-later. Each release carries their source. The recipe files
of podos are 0BSD.

## Manifests

`hypervisors/artifact.py DIR RELEASE` (in the publish job of `release.yml`,
after `release-assets.sh`) writes `NAME-ARCH-artifact.json` for each build:
NAME `qemu`, `qemu-pcache`, `qemu-pcid`, `cloud-hypervisor` or
`firecracker`, ARCH the host architecture. The schema is
`podos-artifact-1` of the kernel targets (`kernels/README.md`), with
`version` and the host `arch`, and `linking` always `static`. Each file
has `role`, `asset`, `size` and `sha256`. Roles: `binary` (an archive of
executables; `members` lists its files), `data` (the firmware archive),
`components` and `linked` (the inputs of the link), `buildinfo`, and
`source` (a source archive, its signature, or a patch of a variant; the
same in each manifest of a NAME). `SHA256SUMS` holds the sum of each
manifest.
