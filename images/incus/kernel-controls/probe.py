# SPDX-License-Identifier: 0BSD
"""PID 1 of a disposable, networkless arm64 guest (see arm64.sh)."""

import ctypes
import errno
import os
from pathlib import Path
import select
import stat
import struct
import subprocess
import sys
import time


def need(test, message):
    if not test:
        raise RuntimeError(message)


def run(*args, want=0):
    result = subprocess.run(args, stdin=subprocess.DEVNULL, capture_output=True,
                            text=True, timeout=10, check=False)
    need(result.returncode == want,
         f"{' '.join(args)}: exit {result.returncode} (want {want}): "
         f"{result.stdout.strip()} {result.stderr.strip()}")


def put(path, value):
    path.write_text(f"{value}\n")


def cpu_controls():
    # The process under test must actually run in a child cgroup; reading
    # cpu.max or cpuset.cpus.effective alone would not prove enforcement.
    cgroup = Path("/sys/fs/cgroup")
    run("mount", "-t", "cgroup2", "none", str(cgroup))
    controllers = (cgroup / "cgroup.controllers").read_text().split()
    need({"cpu", "cpuset"} <= set(controllers), f"missing cpu/cpuset: {controllers}")
    put(cgroup / "cgroup.subtree_control", "+cpu +cpuset")
    group = cgroup / "probe"
    group.mkdir()

    def workload(cpu, seconds):
        pid = os.fork()
        if pid == 0:
            try:
                put(group / "cgroup.procs", 0)
                need(os.sched_getaffinity(0) == {cpu}, f"wrong affinity for CPU {cpu}")
                try:
                    os.sched_setaffinity(0, {1 - cpu})
                except OSError as exc:
                    if exc.errno != errno.EINVAL:
                        raise
                else:
                    raise RuntimeError("kernel permitted excluded CPU")
                end = time.monotonic() + seconds
                while time.monotonic() < end:
                    pass
            except Exception as exc:
                print(f"CPU worker: {exc}", flush=True)
                os._exit(1)
            os._exit(0)
        need(os.waitpid(pid, 0)[1] == 0, "CPU workload failed")

    def throttled():
        return int(dict(line.split() for line in
                        (group / "cpu.stat").read_text().splitlines())["nr_throttled"])

    put(group / "cpuset.cpus", 1)
    put(group / "cpu.max", "20000 100000")
    before = throttled()
    workload(1, 1.0)
    periods = throttled() - before
    need(periods > 0, "busy workload was not throttled")
    put(group / "cpu.max", "max 100000")
    put(group / "cpuset.cpus", 0)
    need((group / "cpu.max").read_text().strip() == "max 100000", "quota not cleared")
    workload(0, 0)
    print(f"cpu: affinity 1 then 0; excluded CPU rejected; {periods} throttled periods; quota cleared",
          flush=True)


def fanotify(libc):
    # FAN_CLASS_NOTIF, no permission events; observe two local ordinary opens.
    init = libc.fanotify_init
    init.argtypes = [ctypes.c_uint, ctypes.c_uint]
    mark = libc.fanotify_mark
    mark.argtypes = [ctypes.c_int, ctypes.c_uint, ctypes.c_uint64,
                     ctypes.c_int, ctypes.c_char_p]
    fan_open = 0x20
    target = Path("/run/watched")
    neighbor = Path("/run/unwatched")
    target.touch()
    neighbor.touch()
    group = init(0x1 | 0x2, os.O_RDONLY | os.O_CLOEXEC)  # FAN_CLOEXEC | FAN_NONBLOCK
    if group < 0:
        raise OSError(ctypes.get_errno(), "fanotify_init")
    try:
        if mark(group, 1, fan_open, -100, os.fsencode(target)) < 0:  # MARK_ADD, AT_FDCWD
            raise OSError(ctypes.get_errno(), "fanotify_mark")
        poll = select.poll()
        poll.register(group, select.POLLIN)
        with neighbor.open("rb"):
            need(not poll.poll(50), "fanotify reported the unwatched neighbor")
        with target.open("rb"):
            need(poll.poll(2000), "no fanotify event for target")
        event = os.read(group, 8192)
        metadata = struct.Struct("=IBBHQii")
        size, version, _, hdr, mask, fd, pid = metadata.unpack_from(event)
        need(metadata.size <= hdr <= size <= len(event) and version == 3 and fd >= 0,
             "malformed fanotify event")
        try:
            need(mask & fan_open and pid == os.getpid()
                 and os.path.samestat(os.fstat(fd), target.stat()),
                 "event did not identify the opener and watched inode")
        finally:
            os.close(fd)
    finally:
        os.close(group)
    print("fanotify: unwatched neighbor quiet; marked open matched PID and inode", flush=True)


def vlan():
    run("ip", "link", "add", "br0", "type", "bridge", "vlan_filtering", "1",
        "vlan_default_pvid", "0")
    run("ip", "link", "set", "br0", "up")
    for n in (1, 2):
        ns, port, peer = f"ns{n}", f"p{n}", f"e{n}"
        run("ip", "netns", "add", ns)
        run("ip", "link", "add", port, "type", "veth", "peer", "name", peer)
        run("ip", "link", "set", peer, "netns", ns)
        run("ip", "link", "set", port, "master", "br0")
        run("ip", "link", "set", port, "up")
        run("ip", "-n", ns, "addr", "add", f"192.0.2.{n}/24", "dev", peer)
        run("ip", "-n", ns, "link", "set", peer, "up")
        run("bridge", "vlan", "add", "dev", port, "vid", "10", "pvid", "untagged")

    def ping(want):
        run("ip", "-n", "ns1", "neigh", "flush", "dev", "e1")
        run("ip", "netns", "exec", "ns1", "ping", "-n", "-c1", "-w2",
            "192.0.2.2", want=want)

    def right_vid(old, new):
        run("bridge", "vlan", "del", "dev", "p2", "vid", str(old))
        run("bridge", "vlan", "add", "dev", "p2", "vid", str(new), "pvid", "untagged")

    ping(0)
    right_vid(10, 20)
    ping(1)
    right_vid(20, 10)
    ping(0)
    print("bridge: VLAN 10 reachable; 10/20 separated; restored VLAN 10 reachable", flush=True)


def main():
    # Never run fixtures (or reboot) on the calling workstation.
    if not (os.getpid() == 1 and os.geteuid() == 0 and os.uname().machine == "aarch64"
            and Path("/etc/podos-image").read_text().strip() == "agent-box"
            and all(stat.S_ISBLK(os.stat(f"/dev/vd{n}").st_mode) for n in "ab")):
        sys.exit("requires arm64.sh disposable PodOS arm64 guest")
    run("mount", "-t", "proc", "proc", "/proc")
    cmd = Path("/proc/cmdline").read_text().split()
    need("podos.incus_controls=1" in cmd and cmd[-3:] == ["init=/bin/sh", "--", "/dev/vdb"],
         "not the kernel-controls guest")
    os.environ["PATH"] = "/usr/sbin:/usr/bin:/sbin:/bin"
    libc = ctypes.CDLL(None, use_errno=True)
    try:
        run("mount", "-t", "sysfs", "sysfs", "/sys")
        need(all(Path(f"/sys/block/vd{n}/ro").read_text().strip() == "1" for n in "ab"),
             "expected two read-only disks")
        need(os.sched_getaffinity(0) == {0, 1}, "requires exactly two guest CPUs")
        print(f"guest: {os.uname().release} aarch64, two CPUs, read-only disks", flush=True)
        run("mount", "-t", "tmpfs", "tmpfs", "/run")
        cpu_controls()
        fanotify(libc)
        vlan()
        print("PODOS-ARM64-CONTROLS PASS", flush=True)
    except Exception as exc:
        print(f"PODOS-ARM64-CONTROLS FAIL: {exc}", flush=True)
    libc.reboot(0x4321FEDC)  # LINUX_REBOOT_CMD_POWER_OFF (guest PID 1 only)
    raise OSError(ctypes.get_errno(), "guest poweroff")


if __name__ == "__main__":
    main()
