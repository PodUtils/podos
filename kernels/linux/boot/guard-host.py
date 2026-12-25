#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""guard-host.py LOG TOTAL_MIB FREE_MIB [KEY=VALUE ...] -- COMMAND: the host of a guest
of uml-inproc, with as much memory as the test wants (check-guard.sh).

It runs in user, mount and PID namespaces of its own. It puts files of its own
over /proc/meminfo and /sys/fs/cgroup, starts COMMAND (the kernel), and keeps the
numbers in them true: TOTAL_MIB less what others use, less what the guest really
has from the real host (its memory file, and the private memory of its
processes by share). What others use changes by the lines "guard: host ..." on
the console of the guest:

  host take MB RATE    somebody outside takes MB MiB at RATE MiB a second
  host leave MB RATE S somebody outside takes all but MB MiB, and for S seconds
                       also what the guest gives back; at most RATE a second
  host drip MB EVERY S somebody outside takes MB MiB at once, every EVERY seconds, for S seconds
  host limit MB        view=v2: the limit of the cgroup is MB MiB from now on
  host free            somebody outside gives all back
  host mark NAME       the least from here on has this name in the result

KEY=VALUE:
  view=meminfo         the default: /proc/meminfo is true, there is no limit
  view=v2, v2parent, v2high, v1, v1parent, v1docker
                       /proc/meminfo has 64 GiB free, and the limit of the cgroup
                       (or of the one above it) is TOTAL_MIB. v2high: memory.high.
                       v1docker: /proc/PID/cgroup names a path of the host that
                       the container does not see
  view=real            nothing is simulated: the limit is that of the cgroup that
                       this program runs in, somebody outside takes real memory
                       in it, and dry is how often the host has ended a process
  view=lxcfs           as meminfo, but below nothing the number wraps
  initrd=PATH          write it first, with the files init and script beside it
  swap=MB, pressure=N  the cgroup may use so much swap (v2), and all its programs
                       have stood still for N percent of the time. What is free
                       of the swap counts in "least" and "dry"
  guests=2             a second guest runs the same script beside the first one, with a log of its own (LOG.2)
  count=machine        what the guest has is what the cgroup of the caller has more than at the start.
                       To ask thousands of processes what they share takes seconds, and the
                       numbers of the host are old then. Without memory.current: as without the word
  stale=MB             page cache of others in the cgroup, which can go

The last line of LOG and of the output: least=MIB (the least that the host had),
dry=N (samples with nothing left: a real host ends somebody then), dry-ms= how long that was, and the
longest time between two samples, how many came after 50 ms or more, and the most MiB of page tables that the host had
for the processes of the guest. Exit code: that of COMMAND.
"""
import ctypes
import mmap
import os
import re
import subprocess
import sys
import threading
import time

libc = ctypes.CDLL(None, use_errno=True)


def mount(src, dst, fs, flags):
    if libc.mount(src.encode(), dst.encode(), fs.encode() if fs else None, flags, None):
        raise OSError(ctypes.get_errno(), f"mount {dst}")


class Meminfo:
    """A number of 8 digits at an aligned place: one store, no reader sees half of it."""

    def __init__(self, path, total, swap):
        text = f"MemTotal:       {total:8d} kB\n"
        text += "MemFree:        " + f"{0:8d} kB\n"
        text += "MemAvailable:   "
        text = text.ljust(-(-len(text) // 8) * 8)
        self.at = len(text)
        with open(path, "w") as f:
            f.write(text + f"00000000            kB\nBuffers:               0 kB\nSwapFree:       {swap:8d} kB\n")
        self.file = open(path, "r+b")
        self.map = mmap.mmap(self.file.fileno(), 0)
        self.word = ctypes.c_uint64.from_buffer(self.map, self.at)

    def set(self, kib, wraps):
        if kib < 0 and wraps:
            self.map[self.at:self.at + 20] = b"%-20d" % (2**64 + kib)
            return
        if wraps:
            self.map[self.at + 8:self.at + 20] = b" " * 12
        self.word.value = int.from_bytes(b"%8d" % max(kib, 0), "little")


class Cgroup:
    """The files of a cgroup with a limit. parent: the limit is that of the one above."""

    def __init__(self, root, view, limit, swap, pressure):
        v1, parent, high = view[:2] == "v1", view in ("v1docker", "v1parent", "v2parent"), view == "v2high"
        self.v1, self.limit = v1, limit << 10
        top = f"{root}/memory" if v1 else root
        self.dirs = [top, f"{top}/unit"]
        os.makedirs(self.dirs[1])
        no_limit = "9223372036854771712" if v1 else "max"
        for d, has in zip(self.dirs, (parent, not parent)):
            own = str(limit << 20) if has else no_limit
            self.put(f"{d}/{'memory.limit_in_bytes' if v1 else 'memory.max'}", no_limit if high else own)
            if not v1:
                self.put(f"{d}/memory.high", own if high else "max")
                self.put(f"{d}/memory.swap.max", str(swap << 20) if has else "max")
                self.put(f"{d}/memory.pressure", f"some avg10={pressure}.00 avg60=0.00 avg300=0.00 total=1\nfull avg10={pressure}.00 avg60=0.00 avg300=0.00 total=1")
        unit = "/docker/0123" if view == "v1docker" else "/unit"
        self.group = f"3:cpu,cpuacct:/\n4:memory:{unit}\n0::/\n" if v1 else f"0::{unit}\n"

    @staticmethod
    def put(path, text):
        with open(path, "w") as f:
            f.write(text + "\n")

    def set(self, used, cache):
        swapped = max(used - cache - self.limit, 0)     # others hold nothing here, so all levels have the same
        used -= swapped
        now = "%015d\n" % (used << 10)
        t = "total_" if self.v1 else ""
        stat = "anon %015d\nfile %015d\n" % (used << 10, cache << 10)
        if self.v1:
            stat += "inactive_file 0\nactive_file 0\n"
        stat += f"{t}inactive_file %015d\n{t}active_file %015d\nslab_reclaimable 000\n" % (cache << 9, cache << 9)
        files = [("memory.usage_in_bytes" if self.v1 else "memory.current", now), ("memory.stat", stat)]
        if not self.v1:
            files.append(("memory.swap.current", "%015d\n" % (swapped << 10)))
        for d in self.dirs:
            for name, text in files:
                fd = os.open(f"{d}/{name}", os.O_WRONLY | os.O_CREAT, 0o644)
                os.pwrite(fd, text.encode(), 0)
                os.close(fd)


def cpio(path, *files):
    """An initrd (newc) with these files in its root: not every host has cpio."""
    with open(path, "wb") as out:
        for n, f in enumerate([*files, None]):
            name = (os.path.basename(f) if f else "TRAILER!!!").encode() + b"\0"
            data = open(f, "rb").read() if f else b""
            head = b"070701" + b"".join(b"%08X" % v for v in (n + 1, 0o100755 if f else 0, 0, 0, 1, 0, len(data), 0, 0, 0, 0, len(name), 0))
            for part in (head + name, data):
                out.write(part + b"\0" * (-len(part) % 4))


class Real:
    """The cgroup v2 that we are in, and memory that somebody else takes in it"""

    def __init__(self):
        with open("/proc/self/cgroup") as f:
            unit = re.search(r"^0::(/.*)$", f.read(), re.M)[1].rstrip("/")
        self.dir, self.blocks = f"/sys/fs/cgroup{unit}", []

    def number(self, name, key=""):
        with open(f"{self.dir}/{name}") as f:
            m = re.search(rf"^{key}(\d+)$", f.read(), re.M)
        return int(m[1]) if m else 0

    def left(self):
        """KiB until the limit, or 0. Page cache can go."""
        limits = [n for n in (self.number("memory.max"), self.number("memory.high")) if n]
        cache = sum(self.number("memory.stat", f"{k} ") for k in ("inactive_file", "active_file", "slab_reclaimable"))
        with open("/proc/meminfo") as f:
            swap = int(re.search(r"SwapFree:\s+(\d+)", f.read())[1]) << 10
        swap = min(swap, max(self.number("memory.swap.max") - self.number("memory.swap.current"), 0))
        return (min(limits) - self.number("memory.current") + cache + swap) >> 10

    def hold(self, kib):
        while len(self.blocks) << 13 < kib:
            self.blocks.append(bytearray(b"x") * (8 << 20))
        del self.blocks[int(kib) >> 13:]


class Machine:
    """What our cgroup has more than at the start, without page cache. The files are opened before others lie over them."""

    def __init__(self):
        with open("/proc/self/cgroup") as f:
            unit = re.search(r"^0::(/.*)$", f.read(), re.M)[1].rstrip("/")
        d = next(d for d in (f"/sys/fs/cgroup{unit}", "/sys/fs/cgroup") if os.path.exists(f"{d}/memory.current"))
        self.files = [open(f"{d}/memory.{n}", "rb", buffering=0) for n in ("current", "stat")]
        self.first = self.now()

    def now(self):
        current, stat = (os.pread(f.fileno(), 65536, 0) for f in self.files)
        cache = sum(int(re.search(rb"^" + k + rb" (\d+)$", stat, re.M)[1]) for k in (b"inactive_file", b"active_file", b"slab_reclaimable"))
        return (int(current) - cache) >> 10

    def used(self):
        return max(self.now() - self.first, 0)


class State:
    """The file in which the guard tells its host how it is"""

    def __init__(self, cmd):
        words = dict(w.split("=", 1) for w in cmd if "=" in w)
        self.path, self.seen, self.last = f"{words.get('uml_dir')}/{words.get('umid')}/memory", [], ""

    def look(self):
        try:
            with open(self.path) as f:
                line = f.read()
        except OSError:
            return
        if not line:    # it has been made, and is written now
            return
        m = re.match(r"state=(\w+) host_mib=\d+ reserve_mib=\d+ guest_mib=\d+ ended=\d+ last=\S+ *\n$", line)
        state = m[1] if m and len(line) == 128 else "broken"
        self.last = line.strip()
        if state not in self.seen:
            self.seen.append(state)


class Guest:
    """What the guest has from the real host. The private memory of each process is quick to read, but has what a fork left
    shared once for each. The shares take long (the host walks the page tables), so a thread of its own reads them all the
    time, and says how much is counted twice. A process that it has not seen yet comes from a fork: all it has is shared."""

    def __init__(self, exe):
        self.exe, self.fds, self.mains = exe, {}, []     # the files that have no name any more: the memory file, the program copies
        self.tables, self.twice, self.page = 0, {}, os.sysconf("SC_PAGESIZE") >> 10
        threading.Thread(target=self.shares, daemon=True).start()

    def pids(self):
        for p in os.listdir("/proc"):
            try:
                if p.isdigit() and os.readlink(f"/proc/{p}/exe").split(" ")[0] == self.exe:
                    yield p
            except OSError:
                pass

    def quick(self, p):
        try:
            with open(f"/proc/{p}/statm") as f:
                n = f.read().split()
            return max(int(n[1]) - int(n[2]), 0) * self.page
        except (OSError, IndexError):
            return 0

    def shares(self):
        while True:
            twice, tables, began = {}, 0, time.time()
            for p in self.pids():
                try:
                    has = self.quick(p)
                    with open(f"/proc/{p}/smaps_rollup") as f:
                        twice[p] = max(has - int(re.search(r"Pss_Anon:\s+(\d+)", f.read())[1]), 0)
                    with open(f"/proc/{p}/status") as f:
                        tables += int(re.search(r"VmPTE:\s+(\d+)", f.read())[1])
                except (OSError, TypeError):
                    continue
            self.twice, self.tables = twice, max(self.tables, tables)
            time.sleep(max(0.02, 2 * (time.time() - began)))    # the CPUs are for the guest

    def used(self):
        """KiB of the memory file and of the private memory of all processes"""
        private = 0
        for p in self.pids():
            has = self.quick(p)
            private += has - min(self.twice.get(p, has), has)
        for p in map(str, self.mains):      # the first process of each guest: all others have the same files
            if not self.fds.get(p):
                try:
                    self.fds[p] = [f"/proc/{p}/fd/{n}" for n in os.listdir(f"/proc/{p}/fd")
                                   if os.readlink(f"/proc/{p}/fd/{n}").endswith("(deleted)")]
                except OSError:
                    pass
        seen = {}
        for p, fds in self.fds.items():
            for fd in fds:
                try:
                    st = os.stat(fd)
                    seen[(st.st_dev, st.st_ino)] = st.st_blocks // 2
                except OSError:
                    self.fds[p] = []
                    break
        return sum(seen.values()) + private


def threads(guest, path):
    """What each host thread of a guest that stands still does: how many of a kind, then one line for each of the first process"""
    kinds, lines = {}, []
    for p in guest.pids():
        try:
            tasks = os.listdir(f"/proc/{p}/task")
        except OSError:
            continue
        for t in tasks:
            has = []
            for name in ("stat", "wchan", "syscall"):
                try:
                    with open(f"/proc/{p}/task/{t}/{name}") as f:
                        has.append(f.read().strip())
                except OSError:
                    has.append("?")
            stat = has[0].rsplit(") ", 1)[-1].split(" ")
            kind = f"{stat[0]} {has[1]} syscall {has[2].split(' ')[0]}"
            kinds[kind] = kinds.get(kind, 0) + 1
            if int(p) in guest.mains or stat[0] in "RD":
                lines.append(f"{p} {t} {stat[0]} utime {stat[11] if len(stat) > 11 else '?'} {has[1]} {has[2][:120]}")
    with open(path, "w") as f:
        f.write("".join(f"{n} threads: {k}\n" for k, n in sorted(kinds.items(), key=lambda x: -x[1])) + "\n".join(lines[:200]) + "\n")


def main():
    cut = sys.argv.index("--")
    log, total, free = open(sys.argv[1], "w", buffering=1), int(sys.argv[2]), int(sys.argv[3])
    keys = dict(a.split("=", 1) for a in sys.argv[4:cut])
    cmd, view, swap = sys.argv[cut + 1:], keys.get("view", "meminfo"), int(keys.get("swap", 0))
    group, real = view[:2] in ("v1", "v2"), Real() if view == "real" else None
    here, machine = os.path.dirname(os.path.abspath(sys.argv[1])), None
    if keys.get("count") == "machine":
        try:
            machine = Machine()
        except (OSError, TypeError, StopIteration):
            log.write("host: no memory.current: the processes of the guest say what it has\n")
    if "initrd" in keys:
        cpio(keys["initrd"], *(os.path.join(os.path.dirname(keys["initrd"]), n) for n in ("init", "script")))
    d = f"{here}/fake"
    info = cg = None
    if not real:
        os.makedirs(d, exist_ok=True)
        mount("none", d, "tmpfs", 0)
        os.makedirs(f"{d}/cg")
        os.makedirs(f"{d}/tmp")
        MS_BIND = 4096
        info = Meminfo(f"{d}/meminfo", (65536 if group else total) << 10, swap << 10)
        info.set((60000 if group else free) << 10, False)
        mount(f"{d}/meminfo", "/proc/meminfo", None, MS_BIND)
        cg = Cgroup(f"{d}/cg", view, total, swap, int(keys.get("pressure", 0))) if group else None
        mount(f"{d}/cg", "/sys/fs/cgroup", None, MS_BIND)
    stale = int(keys.get("stale", 0)) << 10
    if cg:
        cg.set(((total - free) << 10) + stale, stale)
        with open(f"{d}/group", "w") as f:
            f.write(cg.group)
    lock = threading.Lock()
    hold = {"want": 0.0, "rate": 0.0, "have": 0.0, "left": None, "until": 0.0, "mark": "start", "drip": (0.0, 0.0, 0.0), "next": 0.0, "cut": 0}
    env = {"PATH": "/usr/bin:/bin", "HOME": here, "TMPDIR": os.environ.get("TMPDIR", "/dev/shm") if real else f"{d}/tmp"}
    if cg:  # the shell keeps its number: the file is over its /proc/PID/cgroup before the kernel begins.
        # mount(2), as above: a sandbox can refuse the newer calls of mount(8)
        cmd = ["/bin/sh", "-c", f'LIBMOUNT_FORCE_MOUNT2=always mount --bind {d}/group /proc/$$/cgroup && exec "$@"', "sh", *cmd]
    # nice: an old number in /proc/meminfo is a fault of the test, not of the guest
    run = subprocess.Popen(["nice", "-n", "10", *cmd], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env)
    runs = [run]
    if keys.get("guests") == "2":
        second = [w.replace("umid=guard", "umid=guard2") for w in cmd]
        runs.append(subprocess.Popen(["nice", "-n", "10", *second], stdin=subprocess.DEVNULL, stdout=open(sys.argv[1] + ".2", "wb"), stderr=subprocess.STDOUT, env=env))
    began = time.time()

    def console():
        for raw in run.stdout:
            line = raw.decode("ascii", "replace").rstrip()
            log.write(f"{time.time() - began:7.2f} {line}\n")
            m = re.search(r"guard: host (\S+)\s*(.*)", line)
            if not m:
                continue
            a = m[2].split()
            with lock:
                if m[1] == "take":
                    hold.update(want=hold["have"] + float(a[0]) * 1024, rate=float(a[1]) * 1024, left=None)
                elif m[1] == "leave":
                    hold.update(left=float(a[0]) * 1024, rate=float(a[1]) * 1024, until=time.time() + float(a[2]))
                elif m[1] == "drip":
                    hold.update(drip=(float(a[0]) * 1024, float(a[1]), time.time() + float(a[2])), next=time.time())
                elif m[1] == "limit" and cg:
                    hold.update(cut=(total - int(a[0])) << 10)
                    cg.limit = int(a[0]) << 10
                    cg.put(f"{cg.dirs[1]}/memory.max", str(int(a[0]) << 20))
                elif m[1] == "free":
                    hold.update(want=0.0, have=0.0, left=None)
                elif m[1] == "mark":
                    hold.update(mark=a[0])

    t = threading.Thread(target=console)
    t.start()
    guest, least, dry, dry_for, longest, late, last, said = Guest(os.path.realpath(sys.argv[cut + 1])), {}, 0, 0.0, 0.0, 0, time.time(), 0.0
    guest.mains = [r.pid for r in runs]
    state = State(cmd)
    moved, was, shown, lines_of_host = time.time(), None, False, 0
    while any(r.poll() is None for r in runs):
        state.look()
        used = machine.used() if machine else guest.used()
        at = time.time()
        if (used >> 10, log.tell() - lines_of_host) != was:
            was, moved = (used >> 10, log.tell() - lines_of_host), at
        elif at - moved > 60 and not shown:     # neither the console nor the memory has moved for a minute
            shown = True
            threads(guest, sys.argv[1] + ".threads")
        step, last = at - last, at
        longest = max(longest, step)
        late += step > 0.05
        step = min(step, 0.05)      # a pause of the whole test machine: the guest stood still too
        with lock:
            drip, every, end = hold["drip"]
            while hold["next"] <= at < end:
                hold.update(next=hold["next"] + every, have=hold["have"] + drip, want=hold["want"] + drip)
            cut = hold["cut"]
            have = (free << 10) - used - hold["have"] - cut
            if hold["left"] is not None and at < hold["until"]:
                more = min(max(have - hold["left"], 0), hold["rate"] * step)
                hold["have"] += more
                have -= more
            elif hold["have"] < hold["want"]:
                more = min(hold["want"] - hold["have"], hold["rate"] * step)
                hold["have"] += more
                have -= more
            mark = hold["mark"]
        have = int(have)
        if real:
            real.hold(hold["have"])
            have = real.left()
        have += 0 if real else swap << 10
        if have <= 0 and not real:
            dry += 1
            dry_for += step
        least[mark] = min(least.get(mark, have), have)
        if cg:
            cg.set(((total + swap) << 10) - have - cut + stale, stale)
        elif info:
            info.set(have, view == "lxcfs")
        if at - said > 0.25:
            said = at
            lines_of_host += log.write(f"{at - began:7.2f} host: has {have >> 10} MiB, the guest {used >> 10}, others {int(hold['have']) >> 10}\n")
        time.sleep(0.002)
    t.join()
    if real:
        dry = real.number("memory.events", "oom_kill ")
    text = " ".join(f"least-{k}={v >> 10}" for k, v in least.items())
    line = f"host: least={min(least.values()) >> 10} {text} dry={dry} dry-ms={dry_for * 1000:.0f} longest-sample={longest * 1000:.0f}ms late-samples={late} page-tables={guest.tables >> 10} states={','.join(state.seen)}"
    log.write(f"host: the last line of the guard: {state.last}\n")
    log.write(line + "\n")
    print(line)
    return run.returncode


if __name__ == "__main__":
    sys.exit(main())
