#!/usr/bin/env python3
"""netload.py: uploads and downloads all the time, one and then four at once. net.count: good, GB, lost beside a trouble of passt, lost alone, wrong"""
import os, random, sys, threading, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import net
B = os.path.dirname(os.path.abspath(__file__)); lock = threading.Lock()
try:
    n = [float(x) for x in open(B + "/net.count").read().split()]
except (OSError, ValueError):
    n = [0, 0, 0, 0, 0]


def log(s):
    with open(B + "/net.log", "a") as f:
        f.write(time.strftime("%FT%TZ ", time.gmtime()) + s + "\n")


def beside(t0):         # was passt stopped or ended since t0?
    try:
        return os.path.exists(B + "/passt.on") or os.stat(B + "/passt.last").st_mtime > t0 - 2
    except OSError:
        return False


def one():
    t0, size, up = time.time(), random.randint(5, 80) << 20, random.random() < 0.5
    try:
        got = net.put(size) if up else net.get(size, 600)
        with lock:
            n[0] += 1; n[1] += got / 1e9
    except net.Wrong as e:
        with lock:
            n[4] += 1
        log("WRONG BYTES: %s" % e); open(B + "/fault", "a").write("wrong bytes: %s\n" % e)
    except OSError as e:
        b = beside(t0)
        with lock:
            n[2 if b else 3] += 1
        log("%s of %d MiB lost after %.0f s%s: %s" % ("upload" if up else "download", size >> 20, time.time() - t0, " (passt was stopped or ended)" if b else "", e)); time.sleep(1)


while not os.path.exists(B + "/fault"):
    t = [threading.Thread(target=one) for _ in range(random.choice([1, 4]))]
    [x.start() for x in t]; [x.join() for x in t]
    with open(B + "/net.count.n", "w") as f:
        f.write("%d %.3f %d %d %d\n" % tuple(n))
    os.replace(B + "/net.count.n", B + "/net.count"); time.sleep(1)
