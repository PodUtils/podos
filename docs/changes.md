# What changes for a consumer

The release notes start with the section of their release: `kernels/release-assets.sh`
takes "podos releases", `vm/release-assets.sh` takes "vm releases". After a release,
start each section again with an empty list. There is no compatibility with older
names and options: move to the newest release.

## podos releases

Changes since `podos-20261225-013ed82`.

### Update for these faults

* **`uml`, `uml-smp`, `uml-smp-bbr3`: the guest could panic when the network stalled**: the
  program at the other end of its socket took no packets for more than half a second while
  the guest sent UDP at full speed. Closed (T-234). Take `vec=0` out again.

### What you must change

| Before | Now |
| --- | --- |

### New

* The network of a guest connects again by itself when the program at the other end of its
  socket (passt) ends and starts again: about a second after it is back (T-233). TCP
  connections through it are lost. The first start of the interface still needs a peer.

## vm releases

Changes since `vm-20261225-dac5838`.

### Update for these faults

* **The machine could panic when the network stalled.** Closed (T-234): take `vec=0` out again.

### What you must change

| Before | Now |
| --- | --- |

### New

* passt can be updated under a running machine: stop it, start the new one on the same socket
  path, and the machine has its network again after about a second (T-233, `vm/README.md`).
