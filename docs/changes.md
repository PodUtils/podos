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
* **`uml`, `uml-smp`, `uml-smp-bbr3`: TCP uploads lost packets.** With an MTU of 1500 one
  upload could fall below 1 MiB/s. The driver keeps its packets now (T-235). For a guest behind
  passt take `passt` of the new `vm-*` release too: it threw away data as well.
* **A guest with one CPU stood still while the other end of its network took no packets.**
  Closed (T-237).

### What you must change

| Before | Now |
| --- | --- |
| `native-*`, `tcg-*`, `pvm-guest`: `ip tunnel add` in a new network namespace | use `ip link add NAME type ipip` (or `gre`, `sit`) there, or set `net.core.fb_tunnels_only_for_init_net=0` before the namespace is made (T-191). The first namespace is as before |
| the SHA-256 of `IMAGE-ARCH.oci.tar`, `.erofs` and `.ext4.zst` | each changes once with this release, also where the packages are the same: the archive has one more file (T-290), and the images are built with the tools of the pinned container (T-106). The digest of an OCI image does not change by it |

### New

* The network of a guest connects again by itself when the program at the other end of its
  socket (passt) ends and starts again: about a second after it is back (T-233). TCP
  connections through it are lost. The first start of the interface still needs a peer.
* **`agent-box-browser` and `agent-box-dind`**: `agent-box` with Chromium, and with Docker for the box
  itself (compose, buildx, and Docker without root in a container). On ghcr.io they have the tags
  `browser-debian13` and `dind-debian13` of `agent-box` (`images/README.md`, T-232).
* `docker load -i IMAGE-ARCH.oci.tar` works (T-290). The digests of the images do not change by it.
* `native-*`, `tcg-*` and `pvm-guest` have IPIP, GRE and the IPv6 tunnel, as UML has. A new network
  namespace, and so each container, still has only `lo` (T-191).
* podos builds go on when a mirror drops a package or a file: each pinned download has a second
  source, or a copy at podos (T-093). A consumer changes nothing.

## vm releases

Changes since `vm-20261225-dac5838`.

### Update for these faults

* **The machine could panic when the network stalled.** Closed (T-234): take `vec=0` out again.
* **Uploads lost packets**, in the kernel and in passt. Closed in both (T-235): take the new
  kernel and the new `passt` together. The MTU of 65520 stays the fastest.

### What you must change

| Before | Now |
| --- | --- |
| the seed has version 2 | version 3, with `driver/` (`vm/SEED.md`). A launcher that compares `seed.version` takes 3 |

### New

* **A GPU of the host with no step in the guest** (T-153, `uml-smp` and NVIDIA only): put the output
  of `vm-gpu-driver-files.sh` into `driver/` of the seed. The disk has the NVIDIA container
  toolkit, and `docker run --device nvidia.com/gpu=all` gets the GPU. The scripts `vm-gpu-*` are in
  the release. This start has not run with a real GPU yet.
* passt can be updated under a running machine: stop it, start the new one on the same socket
  path, and the machine has its network again after about a second (T-233, `vm/README.md`).
