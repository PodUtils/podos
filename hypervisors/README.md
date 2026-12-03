# hypervisors/

The hypervisors and emulators of PodUtils, built by podos (the ruling of
the owner of 2026-12-03, `docs/decisions.md`). Each is static, for amd64
and arm64 hosts. `.github/workflows/hypervisors.yml` builds each on a
native runner of each architecture and checks it there; `release.yml`
publishes it.

| Directory | What | Entry |
| --- | --- | --- |
| `qemu/` | QEMU 11.1.3, static-pie with musl: the system emulators of six guest architectures, the user-mode emulators of nine targets, `qemu-img`, the firmware data | T-021 |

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

### Licence

QEMU is GPL-2.0-only as a whole (parts are GPL-2.0-or-later,
LGPL-2.1-or-later, BSD or MIT); libslirp is BSD-3-Clause; glib and libaio
are LGPL-2.1-or-later. Each release carries their source. The recipe files
of podos are 0BSD.
