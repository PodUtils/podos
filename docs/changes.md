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

Changes since `vm-20270101-08e22e9`.

Nothing.
