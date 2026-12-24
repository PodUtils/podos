# Patches of each QEMU build

`container.sh` applies each patch of `PKG_BASE_PATCHES` (`pin.env`) in
order on the checked tree, before the patches of a variant. Each patch is
a source asset of the release. Drop a patch only when a newer upstream
release passes its reproducer command.

| Patch | Why | Reproducer |
| --- | --- | --- |
| `0001` | the ls7a RTC arms its alarms for a match value of 0 and never lowers its IRQ (an interrupt storm once the guest turns the TOY counter on), and the virt machine has no PM block below the RTC, which the Linux driver reads (T-039) | the kernel step of T-039, then `kernels/linux/build.sh tcg-loongarch64 all` |
| `0002` | `-netdev user` has no option for `disable_host_loopback` of libslirp: a guest connects to each service on the loopback interface of the host through `10.0.2.2`. The option `host-loopback=off` sets it (T-052, PodUtils/podvm#795) | `hypervisors/qemu/build.sh amd64`, then `hypervisors/qemu/loopback-check.sh DIST RELEASE amd64` (`check.sh` runs it) |
| `0003` | `--export help` is not available on upstream 11.2.0. List only the compiled export types. | `qemu-storage-daemon --export help \| grep -Fx fuse` |
| `0004` | 11.2.0 has no `edk2-i386-vars.fd`, but the firmware descriptors of x86_64 name it: a UEFI guest has no template for its variable store | `check.sh`: each file of `share/qemu/firmware/*.json` is in the data archive |
| `0005` | a guest thread that ends frees its CPU while another thread can still walk the list of CPUs: "QEMU internal SIGSEGV" in a guest with threads that unmaps code | `hypervisors/qemu/thread-check.sh EMULATOR SOURCE` (`check.sh` runs it) |
