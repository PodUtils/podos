# The unkernel patch series of podos

The series applies on `pithings/unkernel` at the commit of `../pin.env`.
`../build.sh source` applies it. Third-party patches keep their licence
(the Linux patches are GPL-2.0; the patches of upstream files keep the
licence of each file).

## patches/unkernel/ (on the upstream repository, `git am`)

| Patch | Origin | Licence | Reproducer |
| --- | --- | --- | --- |
| `0001-kw9p-mount-with-negtimeout-0.patch` | podos, for PodUtils/podvm#717 | GPL-2.0-or-later (the file's licence) | In a guest with a host directory on kw9p, run `ls /mnt/x` (absent), make `x` on the host, and run `ls /mnt/x` at once. Without the patch the guest reports no file for up to 1 s. |
| `0002-kernel-build.sh-merge-the-fragments-of-KW_EXTRA_FRAG.patch` | podos; the same hook as `0001-build-extra-frags.patch` of `johnhenry/unkernel-kernels` `vad23026` | GPL-2.0-or-later | `KW_EXTRA_FRAGS=$PWD/kernels/unkernel/fragments/podos.config kernel/build.sh kernel`; without the patch the kernel has no `-podos` in `uname -r`. |
| `0003-kwemu-ignore-the-top-byte-of-a-data-address-TBI0.patch` | `PycKamil/undroid` at `af35b0a`, `patches/unkernel/0001-kwemu-top-byte-ignore.patch`, unmodified (asked in PodUtils/podvm#717) | MIT | A static aarch64 program that loads `x` through its address with the top byte set to 0x2a gets SIGSEGV without the patch and reads `x` with it. |
| `0004-alpine-a-fixed-time-in-the-apk-log-of-the-image.patch` | podos: the Alpine image of CI run 46837883647 and a local build of the same pins differed in `var/log/apk.log` (the time of the build-time `apk add`) only | GPL-2.0-or-later | Build the Alpine image twice (`kernel/build.sh distro alpine`), one minute apart, and compare `alpine.id`; without the patch the ids differ. |
| `0005-image.sh-build-the-erofs-images-with-one-compression.patch` | podos (T-011): the threaded compression of the patched `mkfs.erofs` (erofs-utils 1.9.4) crashes with SIGSEGV on a loaded host; one worker gives the same bytes | GPL-2.0-or-later | Run the two `mkfs.erofs` passes of `distro_erofs` on the kept `vendor/build/distro/alpine.tar` in four parallel loops of 25: 43 of 100 runs crash with four workers, none with `--workers=1`. |
| `0006-kernel-build.sh-build-lld-without-the-git-revision-i.patch` | podos (T-015): upstream applies its lld patches with `git am` (new commits with the build time), and `LLVM_APPEND_VC_REV` puts that commit in the lld version of the kernel banner | GPL-2.0-or-later | Build `unkernel.wasm` twice with a fresh `vendor/build/lld22` and compare: without the patch the banner strings `LLD 22.1.8 (... HASH)` differ (178 bytes between `kernels-20261202-656c3b3` and `podos-20261202-3faa81e`). |
| `0007-kwemu-block-table-op-arena-and-tenured-ring-sizes-as.patch` | PodUtils/podvm branch `wip/qemu-patches`, `patches/unkernel/0002` (asked in PodUtils/podvm#717, phase 2), unmodified: the cache sizes of kwemu as build options, defaults unchanged | GPL-2.0-or-later | Needed by `0008`; it keeps the default sizes (podvm measured -7 to +0.5 % with both patches and no `kw.cache=`). |
| `0008-kwemu-cache-sizes-chosen-at-boot-kw_cpu_init_cache-k.patch` | PodUtils/podvm branch `wip/qemu-patches`, `patches/unkernel/0004` (the ask of PodUtils/podvm#717, phase 2): `kw.cache=` chooses the cache sizes of kwemu at boot (ABI 5), with its kernel patch. podos removed one hunk: a `vendor` symbolic link to a path of the podvm host | GPL-2.0-or-later | Boot the bundle with `kw.cache=build` added to the command line: the kernel prints `kwemu: caches of 2^15 sets, 896K ops, 256K tenured` (`smoke/smoke.sh` checks it). podvm measured an xz 5.8.4 configure and make at 650 s with the defaults and 511 s with `kw.cache=build`. |
| `0009-kernel-tools-env.sh-try-a-failed-download-again-also.patch` | podos: release run 47254201053 failed when snapshot.debian.org answered a transient HTTP 404 for a pinned package list; `curl --retry` retries no 404, so `fetch_verified` now tries the whole download 5 times | GPL-2.0-or-later | Source `fetch_verified` of `kernel/tools/env.sh` and call it with a URL that answers 404 (`https://snapshot.debian.org/archive/debian/20261116T000000Z/dists/trixie/NOPE`): with the patch it prints `try 1 of 5` to `try 4 of 5` and returns 1; without it, one 404 ends the build. Drop the patch when upstream retries a 404. |
| `0010-debian-take-xwayland-satellite-from-the-Fedora-43-up.patch` | podos: release run 47254201053 (both attempts) failed because Koji removed the signed copy of `xwayland-satellite-0.8.3-1.fc43.aarch64.rpm` (HTTP 404). The Fedora 43 updates repository and its archive keep the same bytes; the SHA-256 pin is unchanged | GPL-2.0-or-later | `curl -fsSLI https://kojipkgs.fedoraproject.org/packages/xwayland-satellite/0.8.3/1.fc43/data/signed/31645531/aarch64/xwayland-satellite-0.8.3-1.fc43.aarch64.rpm` answers 404; without the patch `kernel/build.sh distro debian` stops there. Drop the patch when upstream moves the pin to a URL that answers. |
| `0011-base-busybox-static-1.37.0-r32.patch` | podos: release run 47493668576 failed because Alpine replaced `busybox-static-1.37.0-r31.apk` in `v3.24/main` with r32 (HTTP 404); the CDN of Alpine keeps the newest revision only. The patch pins r32 by its SHA-256 | GPL-2.0-or-later | `curl -fsSLI https://dl-cdn.alpinelinux.org/alpine/v3.24/main/aarch64/busybox-static-1.37.0-r31.apk` answers 404; without the patch the base initramfs step stops there. Drop the patch when upstream pins a revision that answers. |
| `0012-kernel-tools-env.sh-try-a-download-again-after-an-empty-or-wrong-file.patch` | podos: release run 48118087158 failed because git.kernel.org answered the snapshot `erofs-utils-1.9.4.tar.gz` with HTTP 200 and an empty body (SHA-256 `e3b0c442...`); a second fetch gives the right bytes. `fetch_verified` now deletes an empty or wrong file and tries the download 5 times | GPL-2.0-or-later | Source `fetch_verified` of `kernel/tools/env.sh`, serve a directory with an empty file by `python3 -m http.server`, and call it with that URL and the SHA-256 of the real file; replace the empty file during the first pause. With the patch it prints `checksum mismatch`, then fetches the real file and returns 0 (a file that stays wrong ends with the same error after try 5); without it, the first mismatch ends the build. Drop the patch when upstream retries a wrong checksum. |

## patches/linux/ (added to upstream's Linux series)

| Patch | Origin | Licence | Reproducer |
| --- | --- | --- | --- |
| `0001-kconfig-allow-CPUSETS-on-uniprocessor-kernels.patch` | `johnhenry/unkernel-kernels` `vad23026` (from `gregbell/linux-wasm-unk8s` commit 44faf65f), unmodified | GPL-2.0 | Build the UP kernel with `CONFIG_CPUSETS=y`; without the patch `check_config` reports that `.config` lacks it. |
| `0002-cpuset-define-the-UP-no-op-dl_rebuild_rd_accounting.patch` | `johnhenry/unkernel-kernels` `vad23026` (half of `gregbell/linux-wasm-unk8s` commit e0b28909), unmodified | GPL-2.0 | With 0001 and without 0002, `dl_rebuild_rd_accounting` is an import of the kernel module (the import list of `wasm-objdump -x vmlinux`). |
| `0003-wasm-poll-the-timer-tick-once-per-32-calls-of-cond_resched.patch` | `johnhenry/unkernel-kernels` `vad23026-poll32`, which supersedes `vad23026` for the OOM-reclaim case, unmodified | GPL-2.0 | `docs/oom-hang-repro.mjs` of `johnhenry/unkernel-kernels` (a 256 MiB guest near its memory limit): 3 of 128 attempts unhealthy with 128 polls, 0 of 180 with 32. |
| `0004-wasm-select-HAVE_EFFICIENT_UNALIGNED_ACCESS.patch` | the `HAVE_EFFICIENT_UNALIGNED_ACCESS` part of `PycKamil/undroid` at `af35b0a`, `patches/kernel/0003-wasm-compat-mmap-entropy-and-efficient-unaligned-acc.patch` (asked in PodUtils/podvm#717); the mmap compat entropy part is left out | GPL-2.0-only | `grep CONFIG_HAVE_EFFICIENT_UNALIGNED_ACCESS=y` in the kernel `.config`; the A/B read time of an erofs image is in T-007. |

## fragments/podos.config

The `net.config` and `netfilter.config` fragments of
`johnhenry/unkernel-kernels` `vad23026` in one file: cgroup v2 controllers
(memory, cpu, cpuset), `BPF_CGDEV_ONLY`, keyrings, legacy iptables,
`REDIRECT` and bridge netfilter. `LOCALVERSION` is `-podos`. The SMP kernel
(`kw_smp.config`) gets the same fragment.

## A patch from podvm

podvm sends each kwemu (JIT) patch through PodUtils/podvm#717 or a COORD
issue of podos, with its measurement. Add it to `patches/unkernel/` with
the next number, add its row here, and rebuild.

## Drop rule

Drop a patch only when a newer upstream commit passes its reproducer
(the vendoring ruling, `docs/decisions.md`).
