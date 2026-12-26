# What changes for a consumer

The release notes start with the section of their release: `kernels/release-assets.sh`
takes "podos releases", `vm/release-assets.sh` takes "vm releases". After a release,
start each section again with an empty list. There is no compatibility with older
names and options: move to the newest release.

## podos releases

Changes since `podos-20261226-54e6f35`.

### Update for these faults

* **`uml-inproc`: `/proc/PID/smaps` and `smaps_rollup` left out the private memory of a program**: 3 MB for one
  with 55 MB. They count it now (T-333). To read `smaps` of a program with 400 MB costs 4.5 ms.

## vm releases

Changes since `vm-20261226-54e6f35`.

### Update for these faults

* **After `passt` ended and started again, a new connection from the host could be reset at once**, when the
  machine still had an old one with the same number. It stays open now (T-332).
* **`passt` with an IPv6 address (`-a`) on a host with no IPv6 route**: a connection from the host never came to
  the machine. Closed. The command line in `vm/README.md` has IPv4 only, so it was not affected.
* **`/proc/PID/smaps` in the machine left out the private memory of a program.** It counts it now (T-333).

Take the new `passt` for the first two. It can be updated under a running machine, and the TCP connections
through it end then (`vm/README.md`).
