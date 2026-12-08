# PVM security notes

The `pvm-host` kernel package gives `/dev/kvm` through `kvm_pvm` on a host
that has no VMX or SVM. Use it for the operator's own agents only. Do not
run hostile code in a PVM guest until each open question below has an
answer.

## Open questions

| Question | State | Evidence |
| --- | --- | --- |
| CPU-buffer clearing on PVM guest entry | Open. Found by grep, not confirmed with the PVM authors. | Neither `virt-pvm/linux` `pvm-612` nor `kholia/linux` `pvm-730` contains `CLEAR_CPU_BUFFERS`, `x86_clear_cpu_buffers` or an L1D flush on the guest-entry path (`arch/x86/kvm/pvm/`, `entry_64_switcher.S`, `entry_64_pvm.S`). VMX does both before a VM entry. |
| TSA and VMSCAPE mitigations | The podos `pvm-host` sets `CONFIG_MITIGATION_TSA=y` and `CONFIG_MITIGATION_VMSCAPE=y`, and the build checks both. Whether the mitigations cover the PVM entry and exit paths is open. | The cocoonstack 6.12.33 host kernel sets neither. |
| Host `WARNING` from a guest that never enters PVM mode | Seen on the cocoonstack 6.12.33 host kernel only. The 7.3.6 `pvm-730` host kernel reset the same guest with no warning and no taint. | A SeaBIOS guest under QEMU left `kvm_pvm: Inject event in non-PVM mode` and a `WARNING` in `__kvm_gpc_refresh` (taint 512). With `panic_on_warn=1` this is a host crash. |
| Later `virt-pvm` fixes | Open. `pvm-730` lacks ten later `virt-pvm` fixes. Two of them stop a guest-controlled host oops (a non-canonical GS base that reaches `WRMSR`, `virt-pvm/linux#37`). | `PodUtils/podvm#715`, first comment. |

## Rules for a host that uses this package

* Boot guests by direct kernel boot only (Cloud Hypervisor, Firecracker,
  or QEMU with `qboot.rom`). Never let a guest choose its firmware.
* Do not set `panic_on_warn=1` on a PVM host.
* On an Intel host that reports `Mitigation: PTI`, `kvm_pvm` needs
  `pti=off` on the host command line. That removes the Meltdown
  mitigation of the host. Record this choice per host.
* On a host CPU with FRED (`fred` in `/proc/cpuinfo`), `kvm_pvm` needs
  `fred=off` on the host command line. The kernel has `X86_FRED=y` and
  uses FRED where the CPU has it.
* `kvm_pvm` needs the CPU features `fsgsbase`, `rdtscp` and `cx16`. It
  does not load beside `kvm_intel` or `kvm_amd`: unload them first.
* `nokaslr` is not necessary. No check of `kvm_pvm` reads the KASLR state
  of the host, and a PVM guest skips KASLR in its decompressor. Add it
  only where a measurement shows the need.
* Grade a PVM run `pvm_vm`, never `hardware_vm` (`/sys/module/kvm_pvm`).
* `pvm-host-artifact.json` gives these constraints in `host_notes`
  (`kernels/linux/targets/pvm-host.host.json`).

## Sources

* `PodUtils/podvm#715`: the measurements, the grep result and the host
  `WARNING`.
* `PodUtils/podos#1`: the fleet kernel and its fragment.
* `hardware_cap_check` in `arch/x86/kvm/pvm/pvm.c` of `pvm-730`: the
  checks of KPTI, FRED and the CPU features.
* `virt-pvm/misc`, `pvm-get-started-with-kata.md`: `pti=off`, and no
  `kvm_intel` or `kvm_amd` beside `kvm_pvm`.
