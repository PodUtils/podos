# x86-64 Linux programs on Debian arm64

The optional `x86` feature installs Debian Box64 and the x86-64 C and C++
runtime libraries. Use it for a Linux command-line tool that has no arm64
build. For example, the x86-64 RAR 7.11 tool created an archive in the browser.
As the normal login user it produced the same 55,737 archive bytes as native
x86-64 RAR for two test files. It extracted both files and returned checksum
error 3 for a truncated archive. A separate libarchive 3.7.2 reader
rejected a block header in the native reference archive. Use RAR 7.11
for the verified round trip.

## Run a program

On a machine built with the feature, give the program execute permission and
start it by name. Keep the program's own libraries with it.

```sh
chmod +x ./tool
./tool
```

Debian supplies the rule in `/usr/lib/binfmt.d/box64.conf`. At boot,
systemd registers it with the kernel. The rule selects little-endian 64-bit
x86 ELF executables, including position-independent executables. To check
the active rule, run `cat /proc/sys/fs/binfmt_misc/box64`. The first two
lines must show `enabled` and `interpreter /usr/bin/box64`.

If a program fails at startup, run `BOX64_LOG=1 box64 ./tool` to see the
loader messages. Supply any missing x86-64 libraries from the program or its
distribution. For a private library directory, use
`BOX64_LD_LIBRARY_PATH=./lib box64 ./tool`. In the test, a program loaded its
library from the directory of the executable. Copying only the executable
to a new directory made Box64 report the missing library and exit with 255.
FEX and QEMU reported the same library and exited with 127. Supplying the
library directory to Box64 restored the expected result.

The tests cover Linux command-line programs and the extracted editor below.
Use an arm64 build when one is available. Desktop graphics, printer hardware,
Windows executables and 32-bit x86 programs have no coverage here.

## Neovim AppImage

The Neovim 0.11.5 x86-64 AppImage exited with status 139 on a direct launch
and with `--appimage-extract` in the set5 Node guest. Its editor runs after a
one-time extraction with Debian's arm64 `unsquashfs`. The offset below is
specific to this release file. Check the digest before using it.

```sh
sudo apt-get install squashfs-tools
echo "7a4adf657f0b775ee4f4de6c94353b4a0548a3c6b31049a20538e05d4eea411a  nvim-linux-x86_64.appimage" |
    sha256sum -c - &&
    unsquashfs -processors 1 -offset 944632 -d nvim-app nvim-linux-x86_64.appimage &&
    ./nvim-app/AppRun --headless -u NONE -i NONE -n note.txt '+call append(0, "hello")' '+wq'
```

In the test, the login user edited and saved a file three times on one boot
per host. Each run produced the expected two lines. The arm64 release of
this AppImage has a 32-bit ARM launcher and an arm64 editor. The trial used
native extraction for both archives.

| Host | Unpack x86-64 once | Median edit on arm64 | Median edit with Box64 | Peak KiB for edit, arm64 / Box64 |
| --- | ---: | ---: | ---: | ---: |
| Node | 1.67 s | 0.22 s | 7.55 s | 9,092 / 55,928 |
| Chromium | 2.89 s | 0.16 s | 7.05 s | 9,088 / 55,928 |

The edit time includes starting the editor. These results support batch
editing. Interactive typing and redraw speed still need measurements.

A second test ran the same extracted x86-64 editor binary with each
translator. FEX and QEMU used the amd64 runtime on the comparison disk.
Three edits per translator produced the expected bytes on each host.

| Translator | Median edit, Node / Chromium (s) | Median peak, Node / Chromium (KiB) |
| --- | ---: | ---: |
| Box64 | 7.21 / 8.34 | 55,752 / 55,684 |
| FEX | 8.54 / 7.97 | 29,920 / 30,136 |
| QEMU user mode | 12.53 / 17.72 | 29,444 / 29,340 |

Box64 and FEX traded places between hosts on this test. FEX used less
guest process memory on both. For frequent short editor commands, the
arm64 executable has a much lower startup cost.

## Translator trial

The guest was set5 Debian 13.8 with one CPU, 512 MiB of RAM and 4 KiB
pages. The kernel reported arm64 atomics and supported `binfmt_misc`.
Box64 0.3.4 and QEMU user mode 10.0.13 came from Debian 13.
The Debian indexes examined had no FEX-Emu arm64 package. The trial used
the upstream Ubuntu Noble armv8.0 package of FEX 2612.1 inside Debian.
The feature installs only the Debian translator and its dependencies.

Each time is the median elapsed time in seconds from three fresh guest
boots per host. Each cell gives **Node / Chromium**. The timed command
includes translator startup. The RAR column measures archive creation.
A separate extraction checked every byte. The installed-feature test also
compares an archive with one made by the pinned RAR on a native x86-64
machine. The two members are the trial input and the Debian amd64 gzip
executable named `tool copy`. Both have mode 0644. The test normalizes
the file times and uses `-cfg- -ep -m1 -mt1 -ts-`. The same Debian version of gzip
compressed the same 1,048,678 bytes on both architectures. All runs produced
the same compressed bytes. The static loop did 500,000 updates and returned
42 only for the expected result.

| Execution | Static loop (s) | gzip (s) | gzip / arm64 time | RAR (s) |
| --- | ---: | ---: | ---: | ---: |
| arm64 control | 0.01 / 0.05 | 0.17 / 0.31 | 1.0 / 1.0 | unavailable |
| Box64, default | 0.42 / 1.14 | 0.80 / 0.62 | 4.7 / 2.0 | 2.70 / 2.40 |
| Box64, interpreter | 0.40 / 0.60 | 9.46 / 10.97 | 55.6 / 35.4 | 8.24 / 9.36 |
| FEX | 0.24 / 0.26 | 1.24 / 1.34 | 7.3 / 4.3 | 2.06 / 2.00 |
| QEMU user mode | 0.06 / 0.22 | 1.51 / 1.36 | 8.9 / 4.4 | 2.96 / 2.72 |

GNU time measured the peak resident memory of each timed command in the
guest. Values below are median KiB, rounded to the nearest KiB. The two
hosts gave the same rounded values except where two numbers appear.
Browser memory, kernel memory and a separate FEX server are outside this
measurement.

| Execution | Static loop (KiB) | gzip (KiB) | RAR (KiB) |
| --- | ---: | ---: | ---: |
| arm64 control | 800 | 1,456 | unavailable |
| Box64, default | 18,272 | 23,980 | 67,192 |
| Box64, interpreter | 6,924 | 8,620 | 44,120 |
| FEX | 6,840 | 11,292 | 48,292 |
| QEMU user mode | 7,832 | 11,020 / 11,024 | 48,172 |

The arm64 Debian non-free index had no RAR package. There is no arm64 RAR
time or memory ratio. The host was shared. For example, Box64 gzip in
Chromium took 0.47 to 1.73 s. The smallest arm64 loop time rounded to zero
at the timer's 0.01 s resolution.

Box64 is the feature choice. It had the lowest translated gzip time on both
hosts, passed the proprietary tool test and supplies a Debian boot rule.
The interpreter switch `BOX64_DYNAREC=0` reduced peak memory at a large
cost in gzip time. FEX had the lowest RAR time. QEMU had the lowest
translated loop time. Neither comparison establishes a speed for an
untested program.

## Cost of selecting the feature

On set5 the local test build added 9,162,752 bytes for layer 85 and
81,920 bytes for layer 99. Together they added 8.82 MiB, or 5.64% of the
base EROFS size. The published selection can have a different compressed
size. An unselected machine loads neither layer. The base control ran arm64
gzip and returned an executable-format error for the x86-64 loop.

Four fresh machines per configuration ran on each shared host. The order
of base and feature boots alternated. The time below starts before the
test host starts the VM and ends at the guest ready response. It includes
browser launch for Chromium. Guest memory is MemTotal minus MemAvailable
at that response. Neither value measures a saved machine returning to the
product page.

| Host | Time to ready, base / feature | Guest memory, base / feature | First arm64 gzip, base / feature |
| --- | ---: | ---: | ---: |
| Node | 10.73 / 11.37 s | 37,960 / 38,268 KiB | 0.150 / 0.195 s |
| Chromium | 13.39 / 14.19 s | 38,430 / 39,606 KiB | 0.365 / 0.505 s |

The first gzip timings are short. For example, base Chromium ranged from
0.30 to 0.66 s across the four boots. A second comparison restricted each
host to the same two host CPUs and kept one guest CPU. It used 16 copies of
the input and ran arm64 gzip three times per boot. Each result below is
the median of four boot medians. Both configurations produced the same
compressed bytes. Peak gzip RSS was 1,596 KiB in all 48 runs.

| Host | Elapsed time, base / feature | Guest CPU time, base / feature |
| --- | ---: | ---: |
| Node | 0.980 / 1.005 s | 0.420 / 0.430 s |
| Chromium | 0.990 / 1.050 s | 0.480 / 0.505 s |

The longer native workload took 2.6% more elapsed time in Node and 6.1%
more in Chromium in this sample. Add `--measure` to either layer command
to collect these longer timings. The short native check also runs without
that option.

A final control kept both layers on one guest and switched the Box64 rule
on and off between native gzip commands. Each state had six runs per host.
Median elapsed time with the rule enabled and disabled was 0.405 and 0.525 s
in Node, and 0.530 and 0.420 s in Chromium. The direction changed between
hosts. These measurements cannot assign a fixed native gzip penalty to the
rule.

## A decoder in kwemu

A direct decoder could remove the translation from x86-64 to arm64. Some
parts of kwemu could serve both architectures, including the page-table
walker and the block cache in `src/emu/kwemu.zig`. The current run loop
and register layout in `src/a64/run.zig` are specific to arm64. The kernel
ELF loader checks for `EM_AARCH64`.

An x86-64 implementation also needs variable-length instruction decoding,
flags, vector state, the x86-64 syscall ABI, thread-local storage and signal
frames. Programs can start children and receive signals across those paths.
Keep the guest translator for this feature. The direct design has no
implementation or measured time in this trial.

## Build and check

Build the Debian selection with `images/systems/ci.sh debian-features x86`.
Layer 85 contains the feature. Layer 99 contains the selection state.
The package list uses Debian cross libraries so apt can resolve all packages
on arm64 without adding a foreign architecture. The test disk holds RAR.
The feature layers do not distribute it. The optional AppImage check uses
a 160 MiB fixture disk in place of the 128 MiB CLI fixture. It adds no
packages to the feature recipe.

The following commands use a Node 24 SDK host with the set5 code-pack
imports and a Chromium binary in `CHROMIUM`. Set `SDK`, `KERNEL`, `IMAGE`
and `WORK` to the SDK directory, kernel bundle, EROFS image and scratch
directory. Keep the machine JSON beside the EROFS image. The disk build
uses Clang, LLD, the Debian package tools, Python 3 and mke2fs. The Chromium
layer check also uses the Node package `playwright-core` (tested with 1.66.1).

```sh
checks=images/web/system/checks/x86
"$checks/disk.sh" "$WORK"
for host in node chromium; do
    for mode in compare feature; do
        node --experimental-wasm-jspi "$checks/trial.mjs" "$host" "$SDK" \
            "$KERNEL" "$IMAGE" "$WORK/trial.ext4" "$mode" || exit 1
    done
done
for host in node chromium; do
    node --experimental-wasm-jspi "$checks/layers.mjs" --host "$host" "$SDK" "$KERNEL" \
        "$IMAGE" "$WORK/trial.ext4" --base || exit 1
    node --experimental-wasm-jspi "$checks/layers.mjs" --host "$host" "$SDK" "$KERNEL" \
        "$IMAGE" "$WORK/trial.ext4" "$LAYERS/debian-x86.erofs" "$LAYERS/debian-x86.select.erofs" || exit 1
done
```

Set `LAYERS` to the build output directory. The comparison runs the
translators explicitly. The feature check installs the recipe with apt,
shuts down the guest and runs the binaries directly after a cold boot.
The layer check boots a fresh disk with both EROFS layers. It checks the
layer IDs, package database and active rule. It copies the programs to a
directory with spaces in the login user's home, then unmounts the test disk.
The installed libraries must suffice. The base control checks that arm64
gzip works and the x86-64 executable gets an executable-format error.

For the Neovim check, build the extended fixture with
`"$checks/disk.sh" "$WORK" --appimages`. Add `--appimages` to the layer
command that names the two EROFS files. The check installs the two native
extraction packages in the test guest. It copies the pinned AppImages into
the user's home, unmounts the fixture disk, then extracts and runs both
editors.
