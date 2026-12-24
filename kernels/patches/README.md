# Patches of the build tools of the kernels

`kernels/lib.sh` applies each patch of a directory here, in name order, to
the pinned source of that tool (`kernels/toolchain.env`). Drop a patch
only when a newer upstream release passes its reproducer command.

| Patch | Why | Reproducer |
| --- | --- | --- |
| `pahole/0001` | pahole 1.32 has no parameter registers for PPC64 and RISC-V, so the BTF of `tcg-ppc64le` and `tcg-riscv64` lacks most functions and the kfuncs of BBR and sched_ext fail; adds the maps of PPC64, RISC-V and LoongArch | `kernels/linux/build.sh tcg-riscv64 all` |
| `pahole/0002` | upstream commit `96614c6df0cc` (after 1.32): pahole 1.32 drops a kfunc from BTF when clang splits a parameter; `tcg-s390x` on Linux 7.4 then has no sched_ext | `kernels/linux/build.sh tcg-s390x all` |
