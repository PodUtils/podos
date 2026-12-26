# The soak of a VM (uml-inproc, passt, the disk of vm/image) with one command
1. Needs: a Linux machine with 5 CPUs, 32 GB, 40 GB of free disk, Docker (rootless is enough), python3, ssh, zstd. No root, no KVM. Copy this folder there.
2. **Start:** `./soak.sh KERNEL PASST DISK.zst [MINUTES]`. About 10 minutes the first time (images, disk.ready), 2 minutes later. The troubles begin after MINUTES (20).
3. **Read:** `./result.sh` at any time. Exit code 0 and `RESULT: no fault`, or 1 and the fault stands above. **End:** `./stop.sh` (powers the guest off, e2fsck, result).
4. Another kernel or passt: the same command with the other file. Another disk: another file NAME, then disk.ready is made again. The old logs go to `old/DATE`.
5. passt or the queue under a guest that runs: replace the file `passt-linux-amd64` with `mv`, `kill $(cat run/soak/passt.pid)`, `bash passt.sh &`. Queue: `./g.sh "tc qdisc replace dev eth0 root ..."`.
6. The load (`loop.sh`, in the guest): two stacks of 6 containers, up for 60 to 300 s: Spark, 2 x PostgreSQL with pgbench, a write of 40 to 75 MB, then all removed and made again.
7. The transfers (`netload.py`, `netsrv.py`): uploads and downloads of 5 to 80 MB, one or four at once, SHA-256 on both ends. The server is in the guest, for `--fence` closes the way to the host.
8. The troubles (`trouble.py`), one each 20 to 70 s: the disk file held for 5 to 60 s; a process of the guest stopped for 2 to 15 s; passt stopped for 2 to 30 s under 3 downloads, 1 upload and a UDP flood; passt ended and started again.
9. The mix: the list in `rnd.choice([...])` and the times in `rnd.uniform(20, 70)`. `rm trouble.yes` and a kill of trouble.py stop them; `touch trouble.yes` starts them.
10. `soakkeep.sh` starts the counter, the transfers and the troubles again when they are gone, and writes that into `soak.log`.
11. A fault (wrong bytes, no network 30 s after passt is back, no login) writes the file `fault` and ends the troubles. The guest stays as it is for a look.
12. The logs on another machine each minute: `bash pcwatch.sh LOCAL_DIR REMOTE_DIR ssh HOST`. It ends and prints why at a fault, at the end of the guest, or after 15 minutes with no answer.
13. Good values (candidate 9, 5 CPUs): a login 1 to 5 s, beside a trouble up to 33 s; clock stops up to 15 s; network after a stop below 0.5 s, after a new passt 1 to 2.5 s.
14. Known, no fault: at the end of passt all open connections are lost. `tx_dropped` rises only while passt is away (thousands under a flood). A new connection that is reset after a new passt was known up to `vm-20261226-54e6f35` (0.2 %); passt patch `0017` repairs it (T-332), so with a newer passt it is a fault.
15. Known, no fault: "the host holds up guest CPU" beside a stopped process; "the host takes no packets, they wait" at a stop of passt. A line `um: guest CPU N has stood still` IS a fault.
16. A connection that hung ("hung 1") with `fq_codel` in the guest is the old fault of 2026-12-25; look at "the queue of eth0" in `soak.log`. Connections of containers can hang still (T-330).
17. By hand: `speed.py NAME ROUNDS` (MB/s), `ser.py NAME ROUNDS SECONDS` (only stops of passt; pause the troubles first), `./g.sh CMD` (root in the guest, 60 s).
18. The host writes only into /root/reserve of the guest (`reserve.at`: its place on the disk). Do not remove that file. Never write behind the end of the disk file: the guest grows into it.
19. A guest with no way to the internet is fine: the images come through the Docker of the host. The login key is `key`, made at the first start.
20. The commands of T-340 were tried from an empty folder on 2026-12-26: 6 minutes to the load, then troubles. A run of 4 minutes, ended before the first trouble, said "LOOK AT THE FAULTS ABOVE" with no fault above: let it run for 20 minutes with troubles at least. `soak.sh` started the runs of 2026-12-26 for two candidates and for the release `vm-20261226-54e6f35`. "Good values" of point 13 are from an Intel Xeon 8573C with 5 CPUs.
