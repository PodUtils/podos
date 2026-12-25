# What changes for a consumer

The release notes start with the section of their release: `kernels/release-assets.sh`
takes "podos releases", `vm/release-assets.sh` takes "vm releases". After a release,
start each section again with an empty list. There is no compatibility with older
names and options: move to the newest release.

## podos releases

Changes since `podos-20261225-8e8451e`.

### Update for these faults

* **`uml`, `uml-smp`, `uml-smp-bbr3`: the guest did not see a packet that had arrived**, until
  the next one came. With little traffic that was a stand-still. It came some times in a
  minute under load, in each release so far. Closed (T-241).
* **Data loss: a file on a shared folder lost bytes** that a guest program added, with no
  error, when a program looked at a second hard link of the file at that moment. `uml-smp`,
  `uml-smp-bbr3`, `uml-inproc`. Closed (T-270). Look at files with more than one name that
  grew on a share.
* **Damaged files: the host replaced a file that the guest had open** (log rotation, an
  editor), and the guest then wrote into the new file, over its bytes. Also a single file
  that is mounted into a container. Each UML kernel. Closed (T-274).
* **Data loss, `uml-inproc`: `mremap()` that moved memory could lose the data.** When the
  kernel found no memory for it (for example at a cgroup limit), the call failed with
  `ENOMEM` and the program then read zeros. Closed (T-167).
* **`uml-inproc` ended with exit code 15 when the host refused one more thread or process.**
  The machine goes on now. At the limit a `fork()` or `exec` fails, and programs with threads
  are slower (T-099).
* **`uml-inproc`: a `write()` whose buffer ends at memory with no access could hang for ever.**
  Closed (T-272).
* **`uml-inproc` on a short host:** a fork bomb, or a program that filled pipes or sockets,
  could leave the host with no memory, or end an idle program. The guard ends the program
  that takes the memory now (T-162, T-177, T-179).
* **All Linux kernels: a program could be ended while memory was free** in the lists of other
  CPUs. Closed (T-176).
* **`uml`, `uml-smp`, `uml-smp-bbr3`, `uml-inproc`: the whole guest could stand still** while
  the host was slow to take free memory back. A host thread does that work now (T-178).
* **A limit for the size of a file on the host (`ulimit -f`) ended the UML kernel** at a write
  to a share. The program in the guest gets an error now (T-271).
* **UML kernels: a use of freed memory at an interrupt**, found by reading. Closed (T-236).
* **`liblkl.a`: a virtio device could lose a wake-up**, and `/proc/kallsyms` gave wrong
  addresses. Closed (T-115).
* **`uml`, `uml-smp`, `uml-smp-bbr3`: an idle guest showed a load of its own.** Closed.

### What you must change

| Before | Now |
| --- | --- |
| the kernel `uml-linux`, and `uml-artifact.json`, `uml-config`, `uml-bench.txt`, `uml-BUILDINFO.txt`, `uml-modules.builtin*` | gone. Take `uml-smp-*` and give `seccomp=never`: ptrace mode, one CPU, for untrusted code. System calls cost a quarter less there |
| `seccomp=off` for untrusted code | `seccomp=never`. It ends the kernel when another word asks for seccomp mode; of the other words the last one wins |
| `modes[].cmdline` of `uml-ptrace` in a manifest: `seccomp=off` | `seccomp=never`. The kernel of an older release does not know this word |
| `agent-box-amd64-erofs-uml.txt` and the tuples with `kernel: uml` in `set-amd64-artifact.json` | gone. The rung `uml` stays; its kernel is `uml-smp` |
| `uml` on a host that refuses one more seccomp filter: exit code 14 | the same with `seccomp=never`. With `seccomp=off` the guest starts, for trusted code: the kernel log says that the filter is missing. A host that only refuses `close_range()` is enough for both |
| a program of the host sees the bytes of a guest on a share when `write()` returns | it sees them at `close()`, `fsync()` or some milliseconds later. An error of the host can show only at the next `write()`, `fsync()` or `close()`. A `kill -9` of the kernel can lose what was not closed or synced: usually the last 20 ms, about 1 s or more while the host holds the file. For the old way add `,writethrough`: `hostfs.NAME=DIR,writethrough` |
| `liblkl.a` and its headers of Linux 6.18 | Linux 7.4: build your program again with the new headers |
| `native-*`, `tcg-*`, `pvm-guest`: `ip tunnel add` in a new network namespace | use `ip link add NAME type ipip` (or `gre`, `sit`) there, or set `net.core.fb_tunnels_only_for_init_net=0` before the namespace is made (T-191). The first namespace is as before |
| the SHA-256 of `IMAGE-ARCH.oci.tar`, `.erofs` and `.ext4.zst` | each changes once with this release, also where the packages are the same: the archive has one more file (T-290), and the images are built with the tools of the pinned container (T-106). The digest of an OCI image does not change by it |

### New

* **`uml-smp` is the kernel for both modes** (T-160): `seccomp=on` for trusted images, with up
  to 8 CPUs, and `seccomp=never` for untrusted ones. The kernel log has a second line, `UML
  untrusted code: yes, inside an outer sandbox` or `no, ...`; the line of the mode is the same.
* **Small writes on a shared folder are fast again** (T-230): `write()` of 4 KiB gives
  234 MB/s on `uml-inproc` (86 in `podos-20261225-013ed82`) and 291 on `uml-smp` (101).
* `apt` in the images `web` and `ubuntu` waits up to 60 s for another package tool, and does
  not end at once with `Could not get lock`.
* `uml-smp`: a call of a GPU, or of another device of the host, that waits holds no CPU of the guest and
  ends with a signal (T-155). `hostdev=/dev/pts/N` does not end the start any more.
* `docker load -i IMAGE-ARCH.oci.tar` works (T-290). The digests of the images do not change by it.
* `native-*`, `tcg-*` and `pvm-guest` have IPIP, GRE and the IPv6 tunnel, as UML has. A new network
  namespace, and so each container, still has only `lo` (T-191).

## vm releases

Changes since `vm-20261225-8e8451e`.

### Update for these faults

* **Data loss: a file on a share lost bytes** that a program added, with no error, when a
  program looked at a second hard link of it at that moment. Closed (T-270).
* **Damaged files: the host replaced a file on a share that the machine had open**, and the
  machine then wrote into the new file. Closed (T-274).
* **Data loss: `mremap()` that moved memory could lose the data**: `ENOMEM`, and then zeros.
  Closed (T-167).
* **The machine ended with exit code 15 when the host refused one more thread or process.**
  It goes on now. At the limit a `fork()` or `exec` fails in the machine (T-099).
* **A `write()` whose buffer ends at memory with no access could hang for ever.** Closed
  (T-272).
* **On a short host** a fork bomb, or a program that filled pipes or sockets, could leave the
  host with no memory, or end an idle program. Closed (T-162, T-177, T-179).
* **A program could be ended while memory was free** in the machine (T-176), and the machine
  could stand still while the host was slow to take free memory back (T-178). Closed.
* **A limit for the size of a file on the host ended the machine** at a write to a share.
  Closed (T-271).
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
| a program of the host sees the bytes of a file on a share when `write()` returns | at `close()`, `fsync()` or some milliseconds later. A `kill -9` of the machine can lose what was not closed or synced. For the old way add `,writethrough` to the share |
| a program reads all of `/proc/inproc_memory` | read its first line only (`state=... host_mib=...`). The text of the other lines can change |
| the seed has version 2 | version 3, with `driver/` (`vm/SEED.md`). A launcher that compares `seed.version` takes 3 |

### New

* **Small writes on a share are fast again** (T-230).
* On a short host the guard can end a program for the memory that it holds in pipes and
  sockets.
* **A GPU of the host with no step in the guest** (T-153, `uml-smp` and NVIDIA only): put the output
  of `vm-gpu-driver-files.sh` into `driver/` of the seed. The disk has the NVIDIA container
  toolkit, and `docker run --device nvidia.com/gpu=all` gets the GPU. The scripts `vm-gpu-*` are in
  the release. Shown on a Tesla T4 with driver 580.82.07, also with two guests on one GPU. A
  program that sleeps until the GPU is ready copies slower than on the host (T-310).
