"""ser.py NAME ROUNDS SECONDS: stops under 3 downloads, 1 upload and a flood. A connection hangs when it needs more than 8 s longer than planned."""
import os, signal, subprocess, sys, threading, time
B = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, B); import net
name, rounds, secs = sys.argv[1], int(sys.argv[2]), float(sys.argv[3]); hang = 0
def drops():
    r = subprocess.run([B + "/g.sh", "tc -s qdisc show dev eth0 | grep -o 'dropped [0-9]*' | head -1 | cut -d' ' -f2; nstat -az TcpExtTCPFastRetrans TcpExtTCPSlowStartRetrans TcpExtTCPTimeouts | awk 'NR>1{print $2}'"], env=dict(os.environ, T="30"), capture_output=True, text=True).stdout.split()
    return [int(x) for x in r] if len(r) == 4 else [0] * 4
for r in range(rounds):
    p = int(open(B + "/run/soak/passt.pid").read()); d0 = drops(); t0 = time.time(); done = {}
    def run(k, f):
        try: f(); done[k] = time.time() - t0
        except Exception as e: done[k] = -(time.time() - t0)
    t = [threading.Thread(target=run, args=("d%d" % i, lambda: net.get(1 << 40, secs + 6, 20)), daemon=True) for i in range(3)] + [threading.Thread(target=run, args=("u", lambda: net.put(200 << 20, 20)), daemon=True), threading.Thread(target=net.flood, args=(secs + 4,), daemon=True)]
    open(B + "/passt.on", "w").close(); [x.start() for x in t]; time.sleep(2); os.kill(p, signal.SIGSTOP); time.sleep(secs); os.kill(p, signal.SIGCONT)
    end = time.time() + 6 + 8 - 2
    while time.time() < end and len(done) < 4: time.sleep(0.1)
    n = 4 - len([v for v in done.values() if v > 0]); hang += n; d1 = drops()
    [x.join(25) for x in t]; open(B + "/passt.last", "w").close(); os.path.exists(B + "/passt.on") and os.unlink(B + "/passt.on")
    print("%s round %d: %d of 4 hang; qdisc dropped +%d, fast retransmits +%d, slow start retransmits +%d, timeouts +%d" % (name, r + 1, n, d1[0] - d0[0], d1[1] - d0[1], d1[2] - d0[2], d1[3] - d0[3]), flush=True)
print("%s: %d of %d connections hang" % (name, hang, 4 * rounds), flush=True)
