# hypervisors/

The hypervisors and emulators of PodUtils, built by podos (the ruling of
the owner of 2026-12-03, `docs/decisions.md`). Each is static, for amd64
and arm64 hosts (r64m for arm64 hosts only).
`.github/workflows/hypervisors.yml` builds each (QEMU on a native runner of
each architecture, the others on x86_64) and checks each build on a runner
of its host architecture; `release.yml` publishes it.

| Directory | What | Entry |
| --- | --- | --- |
| `qemu/` | QEMU 11.2.0, static-pie with musl: the system emulators of six guest architectures, the user-mode emulators of nine targets, `qemu-img`, `qemu-nbd`, `qemu-storage-daemon`, the firmware data | T-021 |
| `qemu/patches/` | the patches of each QEMU build and its variants (`PKG_BASE_PATCHES`): the ls7a RTC of the LoongArch virt machine (0001), the option `host-loopback` of `-netdev user` (0002), the list of export types (0003), the variable store of the x86_64 edk2 firmware (0004), the end of a guest thread in user mode (0005) | T-039, T-052 |
| `qemu/variants/` | `qemu-pcache` (the user-mode emulators with podvm's persistent translation cache, amd64 hosts) and `qemu-pcid` (the x86_64 system emulator with PCID under TCG, amd64 and arm64 hosts), from podvm's patches | T-022 |
| `cloud-hypervisor/` | Cloud Hypervisor 55.0 from source, static musl: `cloud-hypervisor` and `ch-remote` | T-023 |
| `firecracker/` | Firecracker 1.19.0 from source, static musl: `firecracker` and `jailer` | T-024 |
| `r64m/` | r64m 0.2.0-beta.2 from source, static musl: a user-mode emulator of x86-64 programs, for arm64 hosts | T-029 |
| `arm64emu-user/` | arm64emu-user at `90fe88c` from source, static musl: `arm64chroot`, a user-mode emulator of arm64 programs | T-030 |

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
(1.100.1). The C code of `aws-lc-sys` and `userfaultfd-sys` compiles against
the musl sysroot with the uapi headers (`ensure_musl_sysroot` of
`kernels/lib.sh`), and bindgen loads the libclang of the pinned LLVM with
that sysroot. The build script compiles the seccomp filters of Firecracker
with the static `libseccomp` of the pinned Debian snapshot (a host tool, not
in the binaries). `check.sh` boots `pvm-guest-vmlinux` with `--no-api` and a
config file on amd64 with KVM. Assets: `firecracker-1.19.0-linux-ARCH.tar.gz`
(`./bin/firecracker`, `./bin/jailer`), `firecracker-1.19.0.tar.xz`.
Firecracker is Apache-2.0.

## r64m/

```sh
hypervisors/r64m/build.sh arm64      # on an x86_64 host
hypervisors/r64m/check.sh DIR arm64  # on an arm64 host
```

r64m (`y6ui3i/r64m`, Rust) translates x86-64 programs on arm64 hosts. It
is a choice of the emulate and userns rungs of PodUtils/podvm in place of
`qemu-x86_64` (PodUtils/podvm#750). `pin.env` pins the newest tag
(`v0.2.0-beta.2`; r64m 0.2 has no stable release yet) and its
commit, and the Rust of its `rust-toolchain.toml` (1.97.1). `build.sh`
fetches the tag by git and checks the commit, runs `cargo fetch --locked`
(`Cargo.lock` of the tag pins each crate), and builds offline for
`aarch64-unknown-linux-musl` with the Rust musl crt and `libc.a` and the
pinned `ld.lld` (a cross build). The crates have no C code. rustc strips
the symbols and maps the host paths away.

`check.sh` runs on an arm64 host: r64m is static, and r64m runs the static
x86-64 `qemu-img` of a podos release (`guest.sh`, by its SHA-256) by its
interpreter and by its JIT. The output of the workload (create, info,
convert, compress, check, the sum of the raw image) must be that of the
arm64 `qemu-img` on the host. `R64M_CHECK_EMULATOR=PATH` runs r64m and the
reference under a static `qemu-aarch64` on another host: a proof of the
build only.

Assets: `r64m-0.2.0-beta.2-linux-arm64.tar.gz` (`./bin/r64m`,
`./share/licenses/r64m/LICENSE`), `r64m-0.2.0-beta.2.tar.xz` (the source
at the tag). r64m is MIT.

## arm64emu-user/

```sh
hypervisors/arm64emu-user/build.sh amd64      # or arm64, on an x86_64 host
hypervisors/arm64emu-user/check.sh DIR ARCH   # on a host of ARCH
```

arm64emu-user (`sylirre/arm64emu-user`, C11, the program `arm64chroot`)
runs arm64 programs in a root directory with its own containment of paths.
podvm uses it on a host that denies both syscall user dispatch and user
namespaces. `pin.env` pins the commit that podvm measured (`90fe88c`, 178
commits after the tag `v1.6.0`); the version is that of `git describe`,
`1.6.0-178-g90fe88c`. `build.sh` fetches the commit by git and runs the
Makefile of upstream (`make arm64chroot`, `-O2`, `-static`):

Both architectures use the pinned clang and `ld.lld` with the musl
sysroot of `ensure_musl_sysroot` and the compiler-rt builtins and crtbegin
objects of `ensure_compiler_rt` (`kernels/lib.sh`, as `kernels/lkl`):

- amd64: compiler-rt is that of the LLVM release. The JIT for x86_64 asks
  for `__builtin_cpu_supports`, which compiler-rt serves. `-mcx16` makes
  the 16-byte atomics of the guest (CASP) `CMPXCHG16B` in line: musl has
  no libatomic. A host CPU must have CX16.
- arm64: the LLVM release has no compiler-rt for aarch64.
  `ensure_compiler_rt` builds `compiler-rt/lib/builtins` (with the crt
  objects) once per cache from llvm-project at the commit of the tag of
  the pinned LLVM (`LLVM_COMMIT`, a sparse git fetch), with the pinned
  clang and the aarch64 musl sysroot. It needs `cmake` and `ninja`.
  BUILDINFO.txt holds the SHA-256 of each compiler-rt file.

`check.sh` runs on a host of ARCH: `arm64chroot` is static and reports
1.6.0, and it runs the static arm64 `qemu-img` of a podos release
(`guest.sh`) in a root directory, by the interpreter and by the JIT
(`-j`). The output of the workload must be that of the `qemu-img` of the
host.

Assets: `arm64emu-user-1.6.0-178-g90fe88c-linux-ARCH.tar.gz`
(`./bin/arm64chroot`, `./share/licenses/arm64emu-user/LICENSE` and
`NOTICE`), `arm64emu-user-1.6.0-178-g90fe88c.tar.xz` (the source at the
commit). arm64emu-user is Apache-2.0.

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
3. builds glib, libslirp, libaio, and (base QEMU only) libfuse3 from pinned sources (the `DEP_*` pins);
4. configures QEMU `--static` with KVM, curses, linux-aio, io_uring and
   slirp, and with no GUI, audio, VNC, SPICE, docs or guest agent;
5. strips each binary, checks that it is static and reports the version,
   writes the archives, and writes `qemu-RELEASE-linux-ARCH.linked.txt`:
   each input file of each static link, its owner, its licence and its
   source asset.

`check.sh` checks each archive and binary (static, `--version`), KVM in
`-accel help`, a run of the static `qemu-img` under the user-mode emulator
of the host, a boot of each system emulator with the firmware of the data
archive, that the data archive has each file that a firmware descriptor
names, that the x86_64 edk2 firmware writes its variable store, and `linked.py`: each copyleft file of the link has its source
asset (the GCC runtime exception covers `libgcc` and the crt objects).

### The option host-loopback

Patch 0002 adds the bool option `host-loopback` to `-netdev user` (and
`-nic user`), default `on`. `host-loopback=off` sets
`SlirpConfig.disable_host_loopback` of libslirp: the guest cannot connect
to the loopback interface of the host (`127.0.0.1`, `::1`) through the
address of the host (`10.0.2.2`, `fec0::2`). The forwarding rules and the
other addresses of the host do not change. Each build links libslirp
4.9.9 (`DEP_LIBSLIRP_*` of `pin.env`, `libslirp-4.9.9.tar.xz` in the
linked list); the field is in `SlirpConfig` version 1, and QEMU gives
version 6 with libslirp 4.9.

```sh
qemu-system-x86_64 ... -netdev user,id=n0,host-loopback=off -device virtio-net-pci,netdev=n0
```

`check.sh` runs `loopback-check.sh DIST RELEASE ARCH` when the build has
`qemu-system-x86_64` (`qemu` and `qemu-pcid`), on amd64 hosts. It boots the
`native-x86_64` kernel of a podos release (pinned by its SHA-256) under TCG
with a static `/init` (`loopback-init.c`, built with `gcc -static` in the
Alpine image of `pin.env`, or with `LOOPBACK_CC`) three times: with
`host-loopback=off`, with `host-loopback=on`, and with no option.
`loopback-peer.py` listens on `127.0.0.1:P1` of the host and connects
through the rule `hostfwd=tcp:127.0.0.1:P2-:8080`. With `off`, the connect
of the guest to `10.0.2.2:P1` must fail and the host must accept no
connection; with `on` and with no option, the connect must pass. The
hostfwd connection must pass each time (a control that the network works).
The check needs docker (or `LOOPBACK_CC`), python3 and the network.

### Changes of 11.2.0 for a consumer

- `-accel help` marks an accelerator that is a security boundary: the line
  is `kvm (secure)`, not `kvm`. `tcg` has no mark. `-machine help` marks the
  machine types in the same way.
- `-compat insecure-input=reject|warn|accept|crash` selects what QEMU does
  with a device, machine or accelerator that is no security boundary. TCG is
  not one: with `reject`, use KVM.
- `-cpu max` of `qemu-system-aarch64` under TCG is `max-v9`, with AArch32
  only at EL0. Use `-cpu max-v8` for AArch32 at EL1 or above.
- `qemu-nbd --all-bitmaps` exports each dirty bitmap of the image.
- The data archive has no `edk2-arm-*` and `edk2-i386-*`. Thus the variable
  stores have other names: `edk2-aarch64-vars.fd` in place of
  `edk2-arm-vars.fd`; `edk2-riscv64-code.fd` and `edk2-riscv64-vars.fd` in
  place of `edk2-riscv-*`. `edk2-i386-vars.fd` stays: patch 0004 installs the
  store of the x86_64 firmware, which 11.2.0 names and does not have.

### Assets

For each host ARCH (`amd64`, `arm64`) and RELEASE (`11.2.0`, or `11.2.0.N`):

| Asset | Member |
| --- | --- |
| `qemu-system-GUEST-RELEASE-linux-ARCH.tar.gz` | `./bin/qemu-system-GUEST`, GUEST: `x86_64`, `aarch64`, `riscv64`, `loongarch64`, `ppc64`, `s390x` |
| `qemu-TARGET-RELEASE-linux-ARCH.tar.gz` | `./bin/qemu-TARGET`, TARGET: `aarch64`, `arm`, `riscv64`, `loongarch64`, `ppc64le`, `ppc64`, `s390x`, `i386`, `x86_64` |
| `qemu-img-RELEASE-linux-ARCH.tar.gz` | `./bin/qemu-img` |
| `qemu-nbd-RELEASE-linux-ARCH.tar.gz`, `qemu-storage-daemon-RELEASE-linux-ARCH.tar.gz` | `./bin/qemu-nbd`, `./bin/qemu-storage-daemon` (base QEMU only) |
| `qemu-data-RELEASE-linux-ARCH.tar.gz` | `./share/qemu/...`: the firmware, option ROMs and keymaps |
| `qemu-RELEASE-linux-ARCH.components.txt`, `qemu-RELEASE-linux-ARCH.linked.txt` | the packages of the build; the inputs of each link |
| `qemu-11.2.0.tar.xz` and `.sig`, `qemu-11.2.0-subprojects.tar.xz`, `libslirp-4.9.9.tar.xz`, `glib-2.88.4.tar.xz`, `libaio-0.3.113.tar.xz`, `libfuse-3.18.3.tar.xz` (base QEMU only) | the source of each part of the binaries |

Use `qemu-nbd -k SOCKET` to serve a disk or a raw range over a private Unix
socket. No kernel NBD or loop device is needed. Use `qemu-storage-daemon`
with a `type=fuse` export to expose the same bytes as a regular file. The
host must permit access to `/dev/fuse`. Non-root callers need a working
`fusermount3` on PATH or in /usr/bin. Root can mount directly when the host
permits it. Set `allow-other=off` for owner-only access; this does not need
`user_allow_other`. `--export help` lists the supported export types.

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
`48dc84f1`, made for 11.1.3 and ported to 11.2.0 here), checked by
`check.sh` and by `variants/check-NAME.sh`. Its archives are named
`qemu-NAME-REST` in place of `qemu-REST`, as
`qemu-pcache-riscv64-11.2.0-linux-amd64.tar.gz` (member `./bin/qemu-riscv64`)
and `qemu-pcid-system-x86_64-11.2.0-linux-ARCH.tar.gz`; each patch is a
source asset.

- `qemu-pcache`: `QEMU_PCACHE=DIR` keeps the translations of qemu-user in
  DIR across processes; `QEMU_PCACHE_VERIFY=1` translates again and
  compares. x86_64 hosts only (patch 0010). The check runs `qemu-img` under
  `qemu-x86_64` and `qemu-aarch64` with no cache, an empty cache, the warm
  cache and the verify mode: the same output each time, no block that
  differs from a new translation, and more than 90% of the blocks from the
  warm cache. `pcache-tcg.sh` then runs the TCG tests of upstream for each
  guest, with the same demand: no block may differ. A run with a gdbstub (`-g`) has its own
  cache file: qemu 11.2 chains blocks across pages only without one. Patch
  0005 of the series is in 11.2.0 (`5be0222e0c`), so there is no 0005.
- `qemu-pcid`: the CPU model `max` under TCG has `pcid` (the control build
  has not); q35 with 4 CPUs runs with SeaBIOS, qboot and `-cpu max`. A guest
  with no OS (`pcid-test.S`) checks the saved TLB contexts: each has its own
  mappings, and INVLPG of a global large page removes its old code from each.

### Licence

QEMU is GPL-2.0-only as a whole (parts are GPL-2.0-or-later,
LGPL-2.1-or-later, BSD or MIT); libslirp is BSD-3-Clause; glib and libaio
are LGPL-2.1-or-later. Each release carries their source. The recipe files
of podos are 0BSD.

## Manifests

`hypervisors/artifact.py DIR RELEASE` (in the publish job of `release.yml`,
after `release-assets.sh`) writes `NAME-ARCH-artifact.json` for each build:
NAME `qemu`, `qemu-pcache`, `qemu-pcid`, `cloud-hypervisor`,
`firecracker`, `r64m` or `arm64emu-user`, ARCH the host architecture. The schema is
`podos-artifact-2` of the kernel targets (`kernels/README.md`), with `kind` `build`,
`version` and the host `arch`, and `linking` always `static`. Each file
has `role`, `asset`, `size` and `sha256`. Roles: `binary` (an archive of
executables; `members` lists its files), `data` (the firmware archive),
`components` and `linked` (the inputs of the link), `buildinfo`, and
`source` (a source archive, its signature, or a patch of a variant; the
same in each manifest of a NAME). The manifests of `r64m` and
`arm64emu-user` have also `upstream` (the repository), `commit` (the
upstream commit of `pin.env`) and `build_flags` (the `build-flags:` line of
the BUILDINFO, with the host paths as `LLVM`, `SYSROOT`, `RESOURCE`,
`SRC` and `CARGO_HOME`). `SHA256SUMS` holds the sum of each manifest.
