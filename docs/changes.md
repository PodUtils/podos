# What changes for a consumer

The release notes start with the section of their release: `kernels/release-assets.sh`
takes "podos releases", `vm/release-assets.sh` takes "vm releases". After a release,
start each section again with an empty list. There is no compatibility with older
names and options: move to the newest release.

## podos releases

Changes since `podos-20261226-54e6f35`.

### Update for these faults

* **`uml-inproc`: a program could read its own old memory in place of a file that it had mapped, with no error**
  (GitHub #84, T-341). It needs a program with about 65,000 mappings at the host, for example the last step of a
  large `rustc` build. `munmap()` and `mprotect()` report an error now, or work.

## vm releases

Changes since `vm-20261226-54e6f35`.

### Update for these faults

* **A program in the machine could read its own old memory in place of a file that it had mapped, with no error**
  (GitHub #84, T-341). Each `uml-inproc` before this release has the fault. It comes when the host process of a program
  has about 65,000 mappings (`vm.max_map_count` of the host): the last step of a large `rustc` build, or a program
  that reads a large file by `mmap()`. The wrong pages could also be written into results. Take the new kernel, and
  build again what a guest with a large link step has built.
* **`mprotect()` reported success at that limit and changed nothing.** It reports `ENOMEM` now, as on any machine.
* `MemoryHigh=1T` on `user.slice` and `system.slice` was the way around. Take it out: with it, a large program is up
  to 4.4 times slower.
* **A program with more than about 61,500 areas of private memory hears `ENOMEM`** from `munmap()` in the middle of one,
  `mprotect()` and `mmap()`, as at `vm.max_map_count` of any machine with the default. Areas of shared memory and of
  files do not count, and `/proc/sys/vm/max_map_count` in the machine stays at 1,048,576. An allocator goes on then: the
  last step of a large `rustc` build does. The limit is that of the host less 4,000 (`um.map_cap=`).
* When the host refuses all the same and nothing can make room, the program ends with "the host refuses a change of a
  mapping" in the kernel log. Before, it went on with the fault.
* **After `passt` ended and started again, a new connection from the host could be reset at once**, when the
  machine still had an old one with the same number. It stays open now (T-332).
* **`passt` with an IPv6 address (`-a`) on a host with no IPv6 route**: a connection from the host never came to
  the machine. Closed. The command line in `vm/README.md` has IPv4 only, so it was not affected.

Take the new `passt` for the last two. It can be updated under a running machine, and the TCP connections
through it end then (`vm/README.md`).
