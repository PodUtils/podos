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

### New

* The network of a guest connects again by itself when the program at the other end of its
  socket (passt) ends and starts again: about a second after it is back (T-233). TCP
  connections through it are lost. The first start of the interface still needs a peer.
* **`agent-box-browser` and `agent-box-dind`**: `agent-box` with Chromium, and with Docker for the box
  itself (compose, buildx, and Docker without root in a container). On ghcr.io they have the tags
  `browser-debian13` and `dind-debian13` of `agent-box` (`images/README.md`, T-232).
* podos builds go on when a mirror drops a package or a file: each pinned download has a second
  source, or a copy at podos (T-093). A consumer changes nothing.

## vm releases

Changes since `vm-20261225-8e8451e`.

### Update for these faults

* **TCP connections of a container hung when passt stood still for some seconds** under a flood of
  UDP: 56 of 72 before, 0 of 64 now (T-330). passt keeps what the guest sends after a gap. It can take
  64 MiB of memory more for that, only while there are gaps.
* **Data for the guest that got lost did not come again** while a server of the same connection read
  nothing. Closed. And such a server costs passt no CPU any more: it was 11 % of one for each
  connection.
* **passt reset a connection after 246 s when a program in the machine read nothing**: a paused
  download, a pager, a stopped process. It stays open now (T-331).

Only `passt` changes for these. It can be updated under a running machine, and the TCP connections
through it end then (`vm/README.md`).

### What you must change

| Before | Now |
| --- | --- |

### New
