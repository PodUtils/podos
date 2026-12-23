# The system checks of the image web

The proof that the web system is a real systemd: 13 checks on a booted
machine, the same in Node and in Chromium, against any kernel bundle and
image. bunix (`PodUtils/bunix`) runs the same checks on its page.

```sh
. images/web/system/env.sh; web_env .work/web           # the pinned node, and SRC
images/web/system/packages.sh arm64 .work/images/arm64/root-web.tar webpkgs.ext4   # once: the package disk
images/web/system/run.mjs --list
images/web/system/run.mjs --src SRC --bundle unkernel.wasm --image web-arm64.kwroot.erofs \
    --packages webpkgs.ext4 --golden golden/ [--cpus 2] [--only 6,7] [--json out.json]
CHROMIUM=/path/to/chrome images/web/system/run.mjs --host chromium ...
```

`SRC` is the upstream checkout of `kernels/unkernel/build.sh source` (its
`js/` is the SDK).
The Chromium host needs no bundler: `lib/server.mjs` strips the types of the
SDK. Each machine has a tab of its own, its disk is in OPFS, and a killed
machine is a closed tab. The network of a page has no server behind it: the
lease, the DNS answers and the loopback work, and the packages of the checks
11 and 12 come from the package disk.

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
