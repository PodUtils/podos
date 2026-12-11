# Incus kernel prerequisites in the arm64 TCG guest

This is a workload test for the shared guest controls from
[#42](https://github.com/PodUtils/podos/issues/42). It tests what the built
`tcg-arm64` kernel does, not which options appear in its config. It is not an
Incus daemon, container lifecycle, native KVM or arm64 UML test. The x86 UML
Incus lifecycle is covered separately in [#57](https://github.com/PodUtils/podos/pull/57).

| Guest workload | Required observation |
| --- | --- |
| Child in a cgroup v2 CPU set with a 20 ms/100 ms quota | Its allowed CPU is 1, an attempt to choose the excluded CPU fails, and a runnable child increments `nr_throttled`. On reconfiguration, a fresh child sees CPU 0 and the controller reports an unlimited quota. |
| Fanotify on one ordinary file | Opening an unmarked neighbor produces no event. Opening the marked file yields an open event with the correct PID and inode. |
| Two veth ports on a VLAN-filtering bridge | Ping works with both untagged ingress ports in VLAN 10; moving the second port to VLAN 20 stops it; moving it back restores it. |

## Run

On a Linux amd64 or arm64 host, use the PodOS QEMU pinned by this checkout,
a raw arm64 kernel Image (not a compressed archive), and an unpacked PodOS
`agent-box-arm64.ext4`. Verify release assets with the signed release sums
before use. To test a new kernel, use the Image from its **own** build:

```bash
# From the repository root. PODOS_WORK and PODOS_DL, when set, must be absolute.
work=$(mktemp -d)
qemu=$(kernels/linux/boot/qemu.sh aarch64 "$work")
bash images/incus/kernel-controls/arm64.sh "$qemu" /path/to/Image /path/to/agent-box-arm64.ext4
```

The launcher runs without root, KVM, tap, network access or host namespace
changes. (Fetching QEMU, unlike running the test, needs network access on a
cold cache.) QEMU gets two CPUs and 512 MiB. The ext4 disk is read-only with
journal replay disabled; the second read-only disk carries the probe. Runtime
state is in guest memory. A pass requires the exact console success marker
and guest poweroff, with a 90-second host timeout. The console goes to stdout;
record it together with the candidate kernel and base-image SHA-256.
