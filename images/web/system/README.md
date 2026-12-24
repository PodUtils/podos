# The system checks of the image web

Checks on a booted machine, the same in Node and in Chromium, against any
kernel bundle and image. bunix (`PodUtils/bunix`) runs the same checks on its
page. The descriptor of the image (`web-arm64.kwroot.json`) says which parts
it must pass, and gives the account, the console and the guest program:

| Part | Checks | For |
| --- | --- | --- |
| `general` | g1 to g10: start and stop, disk, network, save and resume, identity, a limit for the disk, no write of a machine with nobody at the keyboard (12 minutes), the work of the user, many saves, the sizes that an installation says | each system. It needs a POSIX shell, `ip` and the guest program, and knows no systemd |
| `systemd` | 1 to 10, 13 and 16 | each system with systemd: the proof that it is a real one |
| `debian` | 11, 12, 14, 15, 17, 18, 20, 21: containers, apt, an upgrade of an old machine, a full disk, the setup of a machine, the engines, a torn package, the volumes of another Linux | Debian and its relatives |

The checks 3, 4, 6, 7, 10 and 13 need `python3` in the image.

A script of a check has the words `@USER@`, `@UID@`, `@HOME@` and
`@CONSOLE@`; `lib/machine.mjs` fills them in.

```sh
. images/web/system/env.sh; web_env .work/web           # the pinned node, and SRC
images/web/system/packages.sh arm64 .work/images/arm64/root-web.tar webpkgs.ext4   # once: the package disk
images/web/system/run.mjs --list
images/web/system/run.mjs --src SRC --bundle unkernel.wasm --image web-arm64.kwroot.erofs \
    --packages webpkgs.ext4 --golden golden/golden.json [--cpus 2] [--parts general] [--only g4,6] [--json out.json]
CHROMIUM=/path/to/chrome images/web/system/run.mjs --host chromium ...
```

`SRC` is the upstream checkout of `kernels/unkernel/build.sh source` (its
`js/` is the SDK).
The Chromium host needs no bundler: `lib/server.mjs` strips the types of the
SDK. Each machine has a tab of its own, its disk is in OPFS, and a killed
machine is a closed tab. The network of a page has no server behind it: the
lease, the DNS answers and the loopback work, and the packages of the checks
11, 12, 14, 15 and 17 come from the package disk. The checks g10 and 21
need the Internet: run them in Node.

## States

| State | Meaning |
| --- | --- |
| pass | the test holds |
| fail | it does not hold: the exit code is 1 |
| limit | the kernel does not have the feature, and the check file says so with the reason |
| info | a number or a version, no test |

A check file names each limit (`t.limit`), and the test runs all the same: on
a kernel that has the feature, the line is a pass. A test that fails never becomes a
limit by itself.

## Measurements

`bench.mjs` boots a machine many times and prints medians: a first boot, a
later boot, and a start from the golden snapshot. `--compare TEXT` and
`--bundle2 FILE` boot two variants in turns. `profile.mjs` shows which
programs and files run the user instructions of a boot. `insns.c` reads the
count of the instructions in the guest.
