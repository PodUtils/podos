"""speed.py NAME ROUNDS: MB/s through passt: one download, one upload, then four of each at once; median and range. The other load of the soak goes on."""
import os, statistics, sys, threading, time
B = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, B); import net
name, rounds = sys.argv[1], int(sys.argv[2]); r = {}
def many(n, f):
    out = []; t0 = time.time()
    def one():
        try: out.append(f())
        except Exception as e: out.append(0); print("FAILED", type(e).__name__, e, flush=True)
    t = [threading.Thread(target=one) for _ in range(n)]; [x.start() for x in t]; [x.join() for x in t]
    return sum(out) / 1e6 / (time.time() - t0)
for _ in range(rounds):
    for k, n, f in (("download 1", 1, lambda: net.get(150 << 20, 60)), ("upload 1", 1, lambda: net.put(150 << 20)), ("download 4", 4, lambda: net.get(60 << 20, 60)), ("upload 4", 4, lambda: net.put(60 << 20))):
        r.setdefault(k, []).append(many(n, f))
for k, v in r.items(): print("%s %s: median %.0f MB/s (%.0f to %.0f)" % (name, k, statistics.median(v), min(v), max(v)), flush=True)
