#!/usr/bin/env python3
"""trouble.py: what a host does to a guest that must live. Now and then it holds the lock of the file of the disk for 5 to 60 s (a write of the guest
waits in state D, as behind a slow disk), or stops one process of the guest for 2 to 15 s. Or it stops passt for 2 to 30 s while the guest sends TCP and UDP at
full speed, or ends passt and starts it again with the same words. Log: trouble.log; trouble.on exists meanwhile. A fault ends it and leaves all as it is."""
import mmap, os, random, signal, subprocess, sys, threading, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import net
B = os.path.dirname(os.path.abspath(__file__)); W = B + "/run/soak"
at, size = map(int, open(B + "/reserve.at").read().split()); size = min(size, 1 << 30)
main = int(open(W + "/pid").read()); rnd = random.Random(int(os.environ.get("SEED", time.time())))
buf = mmap.mmap(-1, size); buf.write(os.urandom(1 << 20) * (size >> 20))


def log(s):
    with open(B + "/trouble.log", "a") as f:
        f.write(time.strftime("%FT%TZ ", time.gmtime()) + s + "\n")


def alive():
    try:
        return open("/proc/%d/cmdline" % main).read().startswith(W + "/linux\0")
    except OSError:
        return False


def clock():        # how old is the clock of the guest?
    try:
        return time.time() - os.stat(W + "/beat/t").st_mtime
    except OSError:
        return 0


def stat(p):
    return open("/proc/%d/stat" % p).read().rsplit(")", 1)[1].split()


def children():
    r = []
    for d in os.listdir("/proc"):
        if d.isdigit() and int(d) != main:
            try:
                if open("/proc/%s/cmdline" % d).read().startswith(W + "/linux\0") and stat(int(d))[0] in "RS":
                    r.append((int(d), stat(int(d))[19]))
            except (OSError, IndexError):
                pass
    return r


def write():
    fd = os.open(W + "/disk", os.O_WRONLY)
    n = os.pwrite(fd, memoryview(buf), at)
    os.close(fd)
    return n


def hold(n):        # n writes at once: each has the lock of the inode from its start to its end, and the guest waits behind all of them
    r = []
    for _ in range(n):
        p = os.fork()
        if p == 0:
            os._exit(0 if write() == size else 1)
        r.append(p)
    return r


def ready(ps):
    return [p for p in ps if os.waitpid(p, os.WNOHANG)[0] == 0]


def fault(s):
    log("FAULT: " + s)
    open(B + "/fault", "a").write(s + "\n")


def counters():         # tx_dropped rx_dropped tx_errors tx_packets carrier_changes operstate
    try:
        w = open(W + "/beat/net").read().split()
        return [int(x) for x in w[:5]] + w[5:]
    except (OSError, ValueError, IndexError):
        return [0] * 5 + ["?"]


def lines():
    try:
        return len(open(W + "/beat/netlog.eth").read().splitlines())
    except OSError:
        return 0


def passt_pid():
    return int(open(W + "/passt.pid").read())


def network(what):      # how long until the guest answers, and until a login works
    t, first, login = time.time(), None, None
    while time.time() - t < 60 and alive():
        if first is None:
            if net.ping():
                first = time.time() - t
            else:
                time.sleep(0.05)
        elif subprocess.run([B + "/g.sh", "true"], env=dict(os.environ, T="8"), stderr=subprocess.DEVNULL).returncode == 0:
            login = time.time() - t
            break
    if first is None or first > 30 or login is None:
        fault("%s: network after %s s, login after %s s" % (what, first, login))
    return "network again after %.1f s, a login after %.1f s" % (first or -1, login or -1)


def passt_trouble(what):
    before, l0 = counters(), lines(); open(B + "/passt.on", "w").close(); lost = []; done = {}; t00 = time.time()
    secs = rnd.uniform(2, 30) if what == "passt-stop" else rnd.uniform(0, 5)

    def tcp(i):         # 0 to 2: the guest sends for secs + 8 s; 3: an upload
        try:
            net.get(1 << 40, secs + 8, 40) if i < 3 else net.put(300 << 20, 40)
            done[i] = time.time() - t00
        except net.Wrong as e:
            fault("wrong bytes beside %s: %s" % (what, e))
        except OSError as e:
            lost.append(str(e))
    t = [threading.Thread(target=tcp, args=(i,), daemon=True) for i in range(4)] + [threading.Thread(target=net.flood, args=(secs + 6,), daemon=True)]
    [x.start() for x in t]; time.sleep(3); p = passt_pid()
    try:
        if what == "passt-stop":
            os.kill(p, signal.SIGSTOP)
            try:
                time.sleep(secs)
            finally:
                os.kill(p, signal.SIGCONT)
            s = "passt stopped for %.0f s" % secs
        else:
            sig = rnd.choice([signal.SIGTERM, signal.SIGKILL]); os.kill(p, sig)
            while True:
                try:
                    if stat(p)[0] == "Z":
                        break
                except (OSError, IndexError):
                    break
                time.sleep(0.02)
            time.sleep(secs); subprocess.Popen(["bash", B + "/passt.sh"], start_new_session=True, stdin=subprocess.DEVNULL)
            s = "passt ended with %s, and started again after %.1f s" % (sig.name, secs)
        s += "; " + network(what); [x.join(90) for x in t]
        good = [v for i, v in done.items() if v <= 3 + secs + 8 + 8]      # the hang of 16:14: not done 8 s after the planned end
        with open(B + "/burst.count", "a") as f:
            f.write("%s %.1f lived %d hung %d lost %d slowest %.1f\n" % (what, secs, len(good), 4 - len(good) - len(lost), len(lost), max(done.values(), default=-1) - secs))
        s += "; of 4 connections %d lived, %d hung, %d lost%s" % (len(good), 4 - len(good) - len(lost), len(lost), " (" + "; ".join(sorted(set(lost)))[:90] + ")" if lost else "")
    finally:
        open(B + "/passt.last", "w").close(); os.unlink(B + "/passt.on")
    time.sleep(6); after = counters()
    return "%s; tx_dropped +%d, tx_errors +%d, carrier changes +%d, operstate %s; lines in the kernel log +%d" % (
        s, after[0] - before[0], after[2] - before[2], after[4] - before[4], " ".join(map(str, after[5:])), lines() - l0)


t = time.time(); write(); one = max(time.time() - t, 0.05)
log("begins: main process %d, one write of %d MiB takes %.1f s" % (main, size >> 20, one))
while alive() and not os.path.exists(B + "/fault"):
    end = time.time() + rnd.uniform(20, 70)
    while time.time() < end and alive():
        time.sleep(1)
    if not alive():
        break
    what = rnd.choice(["disk", "stop", "both", "passt-new"] + ["passt-stop"] * 5); worst = 0; ps = []; victim = None; note = []
    open(B + "/trouble.on", "w").write(what); t = time.time()
    if what.startswith("passt"):
        try:
            s = passt_trouble(what)
        finally:
            os.unlink(B + "/trouble.on")
        log("%s: %s; the guest %s" % (what, s, "lives" if alive() else "HAS ENDED"))
        continue
    try:
        if what != "stop":
            want = rnd.uniform(5, 60); ps = hold(max(1, min(200, round(want / one)))); note.append("the disk held for about %d s with %d writes" % (want, len(ps)))
        if what != "disk":
            c = children()
            if c:
                victim = rnd.choice(c); secs = rnd.uniform(2, 15)
                try:
                    os.kill(victim[0], signal.SIGSTOP); note.append("process %d stopped for %d s" % (victim[0], secs))
                except OSError:
                    victim = None
        first = len(ps); stopped = victim is not None
        while ps or victim:
            time.sleep(0.1); worst = max(worst, clock()); ps = ready(ps)
            if victim and time.time() - t > secs:
                try:
                    if stat(victim[0])[19] == victim[1]:
                        os.kill(victim[0], signal.SIGCONT)
                except (OSError, IndexError):
                    pass
                victim = None
            if not alive():
                break
        took = time.time() - t
        if first:
            one = max(0.05, 0.5 * one + 0.5 * took / first)
        end = time.time() + 15
        while time.time() < end and alive():
            time.sleep(0.1); worst = max(worst, clock())
    finally:
        if victim:
            try:
                os.kill(victim[0], signal.SIGCONT)
            except OSError:
                pass
        os.unlink(B + "/trouble.on")
    log("%s: %s; it took %.0f s; the clock of the guest stood still for %.1f s at most; the guest %s" % (what, ", ".join(note) or "nobody to stop", took, worst, "lives" if alive() else "HAS ENDED"))
log("ends: the guest is gone")
