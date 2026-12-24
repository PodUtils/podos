// SPDX-License-Identifier: 0BSD
// Check 22: the emulator keeps the compiled code of each CPU in a cache that
// grows from 9 to 24 MiB when programs need it. A machine whose caches have
// grown is saved and comes back: each program goes on where it was. The load
// fills the caches with the python3 of Debian and Ubuntu, not with that of Arch.
const COUNT = `import os, sys, time, hashlib, json
n = int(sys.argv[1]); os.sched_setaffinity(0, {n}); i = back = 0; last = time.monotonic(); h = b""
while True:
    i += 1; now = time.monotonic(); back += now < last; last = now
    h = hashlib.sha256(h + json.dumps({"i": i, "x": [i * k for k in range(9)]}).encode()).digest()
    if i % 50 == 0:
        with open(f"/run/n{n}.new", "w") as f: f.write(f"{i} {os.getpid()} {back} {h.hex()}")
        os.rename(f"/run/n{n}.new", f"/run/n{n}")`;
const CPUS = 2, MIB = 24;
/** What the program must have at the step i, computed here. */
async function sum(i) {
	const { createHash } = await import("node:crypto");
	let h = Buffer.alloc(0);
	for (let k = 1; k <= i; k++) h = createHash("sha256").update(h).update(`{"i": ${k}, "x": [${Array.from({ length: 9 }, (_, j) => k * j).join(", ")}]}`).digest();
	return h.toString("hex");
}
export default {
	title: "a save and a return when the caches of compiled code have grown",
	async run({ t, host, Machine }) {
		const o = { disk: "grown", cpus: CPUS, mem: 1024, append: `kw.cache=${MIB}` };
		let m = await Machine.start(host, o);
		await m.booted();
		const caches = async () => (await m.must("grep 'kw cache' /proc/cpuinfo")).split("\n").map((l) => l.replace(/^.*: /, ""));
		const first = await caches(), full = (x) => x.length === CPUS && x.every((l) => l.startsWith(`${MIB} of ${MIB} `));
		// Much code that comes again and again: the caches grow when it does not fit.
		const load = "json, re, unittest, email.message, http.client, xml.dom.minidom, decimal, argparse, asyncio, tarfile";
		for (let i = 0; i < 15 && !full(await caches()); i++)
			await m.must(`for n in $(seq 0 ${CPUS - 1}); do (for k in 1 2 3; do taskset -c $n python3 -c 'import ${load}; re.compile("(a|b)*c[d-f]+(?:x|yz)?" * 8)'; done) & done; wait`, { timeout: 300000 });
		const grown = await caches();
		t.ok(`the cache of each CPU has grown to ${MIB} MiB`, full(grown), `${first.join("; ")}, then ${grown.join("; ")}`);
		await m.must(`cat >/run/count.py <<'E'\n${COUNT}\nE\nfor n in $(seq 0 ${CPUS - 1}); do systemd-run -q --unit=t22-$n python3 /run/count.py $n; done`);
		const all = Array.from({ length: CPUS }, (_, n) => `/run/n${n}`), counts = async () => (await m.must(`for f in ${all.join(" ")}; do cat $f; echo; done`)).split("\n").filter(Boolean).map((l) => l.split(" "));
		await m.until(`ls ${all.join(" ")}`, 30000);
		const bad = [], size = [];
		for (let i = 1; i <= 5; i++) {
			const before = await counts(), s = await m.snapshot("grown");
			size.push(Math.round(s.bytes / 1048576));
			m = await Machine.start(host, { ...o, restore: "grown" });
			await new Promise((r) => setTimeout(r, 1000));
			const after = await counts(), code = await caches();
			for (const [n, [at, pid, back, hash]] of after.entries())
				if (!(Number(at) > Number(before[n][0])) || pid !== before[n][1] || back !== "0" || hash !== await sum(Number(at))) bad.push(`return ${i}, CPU ${n}: ${before[n]} then ${after[n]}`);
			if (!full(code)) bad.push(`return ${i}: ${code.join("; ")}`);
		}
		t.ok("5 returns: each program goes on, and its sum is right", bad.length === 0, bad.join("\n"));
		t.info("the snapshot", `${size.join(", ")} MiB`);
		const words = (await m.sh("dmesg | grep -E 'BUG:|WARNING:|soft lockup|detected stall|Oops|EXT4-fs error' | head -5")).out;
		t.ok("the kernel has said nothing", words === "", words);
		await m.kill();
	},
};
