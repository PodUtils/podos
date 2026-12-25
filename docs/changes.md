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

* **`uml`, `uml-smp`, `uml-smp-bbr3`: the guest did not see a packet that had arrived**, until
  the next one came. With little traffic that was a stand-still. It came some times in a
  minute under load, in each release so far. Closed (T-241).

### What you must change

| Before | Now |
| --- | --- |
| the kernel `uml-linux`, and `uml-artifact.json`, `uml-config`, `uml-bench.txt`, `uml-BUILDINFO.txt`, `uml-modules.builtin*` | gone. Take `uml-smp-*` and give `seccomp=never`: ptrace mode, one CPU, for untrusted code. System calls cost a quarter less there |
| `seccomp=off` for untrusted code | `seccomp=never`. It ends the kernel when another word asks for seccomp mode; of the other words the last one wins |
| `modes[].cmdline` of `uml-ptrace` in a manifest: `seccomp=off` | `seccomp=never`. The kernel of an older release does not know this word |
| `agent-box-amd64-erofs-uml.txt` and the tuples with `kernel: uml` in `set-amd64-artifact.json` | gone. The rung `uml` stays; its kernel is `uml-smp` |
| `uml` on a host that refuses one more seccomp filter: exit code 14 | the same with `seccomp=never`. With `seccomp=off` the guest starts, for trusted code: the kernel log says that the filter is missing. A host that only refuses `close_range()` is enough for both |

### New

* **`uml-smp` is the kernel for both modes** (T-160): `seccomp=on` for trusted images, with up
  to 8 CPUs, and `seccomp=never` for untrusted ones. The kernel log has a second line, `UML
  untrusted code: yes, inside an outer sandbox` or `no, ...`; the line of the mode is the same.
* The network of a guest connects again by itself when the program at the other end of its
  socket (passt) ends and starts again: about a second after it is back (T-233). TCP
  connections through it are lost. The first start of the interface still needs a peer.
* **`agent-box-browser` and `agent-box-dind`**: `agent-box` with Chromium, and with Docker for the box
  itself (compose, buildx, and Docker without root in a container). On ghcr.io they have the tags
  `browser-debian13` and `dind-debian13` of `agent-box` (`images/README.md`, T-232).
* podos builds go on when a mirror drops a package or a file: each pinned download has a second
  source, or a copy at podos (T-093). A consumer changes nothing.

## vm releases

Changes since `vm-20261225-dac5838`.

### Update for these faults

* **The machine could panic when the network stalled.** Closed (T-234): take `vec=0` out again.
* **Uploads lost packets**, in the kernel and in passt. Closed in both (T-235): take the new
  kernel and the new `passt` together. The MTU of 65520 stays the fastest.
* **TCP connections hung for minutes after passt got no CPU for some seconds** under full load.
  The queue of the interface is `fq` now, not the `fq_codel` of Ubuntu (T-330). In a machine that
  runs, until its next boot: `tc qdisc replace dev eth0 root fq limit 20000 flow_limit 10000`.
  Do not leave out the limits: `fq` alone loses bursts of UDP.
  This is for the programs of the machine itself: 0 of 44 connections hung, 10 of 36 before.
  **Known:** connections of a container can still hang when passt stands still for several
  seconds under a flood of UDP. The next release takes that up.

### What you must change

| Before | Now |
| --- | --- |

### New

* passt can be updated under a running machine: stop it, start the new one on the same socket
  path, and the machine has its network again after about a second (T-233, `vm/README.md`).
