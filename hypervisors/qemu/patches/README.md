# Patches of each QEMU build

`container.sh` applies each patch of `PKG_BASE_PATCHES` (`pin.env`) in
order on the checked tree, before the patches of a variant. Each patch is
a source asset of the release. Drop a patch only when a newer upstream
release passes its reproducer command.

| Patch | Why | Reproducer |
| --- | --- | --- |
| `0001` | the ls7a RTC arms its alarms for a match value of 0 and never lowers its IRQ (an interrupt storm once the guest turns the TOY counter on), and the virt machine has no PM block below the RTC, which the Linux driver reads (T-039) | the kernel step of T-039, then `kernels/linux/build.sh tcg-loongarch64 all` |
