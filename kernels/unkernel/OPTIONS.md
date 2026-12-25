# The options of the unkernel bundle

`fragments/podos.config` adds the options that a container host and a
distribution with systemd need to the configuration of upstream. The one-CPU
kernel lacks most of them. `measure.sh` builds and boots each group alone:

```sh
kernels/unkernel/build.sh bundle     # first: the toolchain, the tree and the objects
kernels/unkernel/measure.sh build
kernels/unkernel/measure.sh boot 11 && kernels/unkernel/measure.sh table
```

## What each group costs

The one-CPU kernel with 32-bit memory; the base is `kw_defconfig` of
upstream (2026-12-23, LLVM 22.1.8, Node 24.22.3). Medians of 9 to 11 boots in
turns to an answered command in the base shell (about 0.3 s), 512 MiB, on a
shared x86_64 host. The boot times of all groups are inside the noise of that
host (about 35 ms): no group has a boot cost that this test can see.

| Group | Options | raw bytes | gzip -9 | MemAvailable |
| --- | --- | ---: | ---: | ---: |
| base | | 9,783,523 | 3,194,818 | 494,348 KiB |
| memcg | `MEMCG` | +87,549 | +31,090 | -1,356 KiB |
| cpu | `CGROUP_SCHED`, `CFS_BANDWIDTH` | +39,389 | +12,652 | -8 |
| cpuset | `CPUSETS` | +33,622 | +10,613 | -20 |
| keys | `KEYS` | +58,424 | +23,712 | 0 |
| ipv6 | `IPV6`, its routing tables, nft `inet` and `ip6` | +424,896 | +157,930 | -140 |
| qdisc | `NET_SCHED`, `fq_codel` as the default | +35,005 | +13,262 | +4 |
| zswap | the shrinker on by default | 0 | +62 | +12 |
| netfilter | what Docker, podman, ufw and kube-proxy ask for | +72,043 | +26,976 | -20 |
| hid | `HID`, `HIDRAW`, `UHID` | +87,911 | +31,925 | -28 |
| bpf | `BPF_SYSCALL`, `CGROUP_BPF` | +932,044 | +332,465 | -144 |
| blkcg | `BLK_CGROUP`, `BLK_DEV_THROTTLING` | +47,988 | +15,775 | -28 |
| **all of the above** | the kernel of the bundle | +1,863,152 | +665,052 | -1,844 |
| containers and netdev | what netavark, Docker, compose, swarm, kube-proxy and fail2ban ask for; macvlan, ipvlan, vxlan, VLAN, WireGuard | +1,047,517 | +331,890 | -124 |

Measured and left out (`options/`):

| Option | raw bytes | gzip -9 | Why not |
| --- | ---: | ---: | --- |
| `BPF_CGDEV_ONLY` | +13,188 | +4,684 | `BPF_SYSCALL` excludes it, see below |
| `IOSCHED_BFQ` with groups | +60,743 | +21,707 | `IOWeight=` has no effect with it either: two units with the weights 800 and 100 got 604 and 594 parts of the disk in Node, 422 and 442 in Chrome. The host answers each request at once, so none waits |
| `IO_URING` | +225,950 | +86,285 | each program that uses it has another way; it is a large part of the kernel to expose to a program |

The row `containers and netdev` is the difference of two bundles of CI (runs
51326775944 and 51382368216), not a run of `measure.sh`. Not measured yet:
ip6tables, `SYN_COOKIES` and `INET_DIAG_DESTROY`.

## The input and scheduler patches

Medians of 14 rounds in turns on one runner (run 51686821752); the
bundle was in each round twice, and the two differ by some 5 %.

| Without it | the bundle | gzip -9 | What the bundle has with it |
| --- | ---: | ---: | --- |
| `linux/0013` (the choice of a CPU) | -119 | +25 | 200 starts of a program, one after the other: 105 ms, not 126 ms, with 2 CPUs; 95 ms, not 128 ms, with 4. With 1 CPU, 4 shells at once, pipes and `md5sum`: no difference |
| `linux/0012` (the wheel) and `HID_MULTITOUCH`, together | -23,843 | -10,410 | small steps of the wheel, and several fingers. No difference in boot, speed or memory |

The park patches `linux/0014` to `0016` are not measured (T-188).

## BPF

`BPF_SYSCALL` is the largest option, and it is on. It gives the units of
systemd `IPAddressDeny=`, `SocketBindDeny=`, `RestrictNetworkInterfaces=` and
IP accounting; journald, logind, udevd and others set `IPAddressDeny=any` for
themselves. `BPF_CGDEV_ONLY`, a patch of upstream, loads the device filters
of runc, crun and systemd only. The full `bpf(2)` costs 328 KB more of the
download, once, and 140 KiB of guest memory. A boot of the image `web` to the
state `running` takes the same time (6 boots of each in turns, first boot:
4.83 s with it and 4.86 s without; 10 million more instructions of 1,760
million). A program without privileges cannot load a program.

## zswap

zswap is in the kernel and off (`zswap.enabled=1` turns it on). Use zram, or
a plain swap file. With zswap a memory cgroup at `memory.max` gets an OOM kill
while the swap device is empty (T-081): 6 of 6 runs without its shrinker, 2 of
7 with it, 0 of 20 with zswap off and zram (a program of 96 MiB, half of it
random, under `MemoryMax=64M`).

## Address space layout randomisation

`kw.aslr=1` on the kernel command line turns it on. Off is the default of the
base initramfs, because kwemu finds decoded and compiled code again by its
address. In turns, 5 boots each: `running` after 5.19 s off and 6.66 s on (first
boot), 4.48 s and 7.13 s (later boot). Off, an attacker who controls the input
of a faulty program knows its addresses.

`IPV6_SIT` is off: it puts a `sit0` link in each network namespace, so a unit
with `PrivateNetwork=yes` would not have only `lo`.
