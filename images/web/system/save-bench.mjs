#!/usr/bin/env node
// SPDX-License-Identifier: 0BSD
// Measure a save and the first seconds after the return, with two kernel bundles in
// turns (T-186): what a user waits for when a tab closes and opens again.
//
//   images/web/system/save-bench.mjs --src DIR --image FILE --a BUNDLE --b BUNDLE [OPTION...]
//
//   --host node|chromium, --cpus N, --mem MiB, --machine JSON   as run.mjs
//   --cache MiB      kw.cache= of the machine (default 24)
//   --runs N         saves of each bundle (default 8)
//   --after S        the seconds after the return (default 10)
//   --json FILE      write each run
//
// One machine of each bundle has programs that keep the caches of compiled code full.
// `save` is the snapshot alone, `stored` also has its encoding and the write to the store of
// the host, `return` ends with the first answer of the guest. `work` is the steps of the
// programs in the first seconds after the return, as a part of the steps in the same time
// before the save: 1.00 says that a return costs no speed. Hold the lock of the host.
// Exit codes: 0 done, 1 a machine failed, 64 usage.
import { createHash } from "node:crypto";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { Machine } from "./lib/machine.mjs";

const opt = { host: "node", cpus: "1", mem: "1024", cache: "24", runs: "8", after: "10" };
const args = process.argv.slice(2);
while (args.length) opt[args.shift().replace(/^--/, "")] = args.shift();
if (!opt.src || !opt.image || !opt.a || !opt.b) {
	console.error("usage: save-bench.mjs --src DIR --image FILE --a BUNDLE --b BUNDLE [--host node|chromium] [--cpus N] [--runs N]");
	process.exit(64);
}
const machine = JSON.parse(readFileSync(opt.machine ?? opt.image.replace(/\.erofs$/, ".json"), "utf8"));
const cpus = Number(opt.cpus), after = Number(opt.after) * 1000, append = `kw.cache=${opt.cache}`;
const workdir = mkdtempSync(path.join(process.env.TMPDIR ?? tmpdir(), "save-bench-"));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
// Much code that comes again and again, so that a return has caches to fill.
const LOAD = `import os, sys, json, re, hashlib, decimal, email.message, xml.dom.minidom, argparse
n = int(sys.argv[1]); os.sched_setaffinity(0, {n}); i = 0
while True:
    i += 1; re.purge(); re.compile("(a|b)*c[d-f]+(?:x|yz)?" * 4)
    m = email.message.EmailMessage(); m["Subject"] = str(i); m.set_content("x" * 50); m.as_string()
    xml.dom.minidom.parseString("<a><b c='1'/>t</a>").toprettyxml(); decimal.Decimal(i).sqrt()
    argparse.ArgumentParser().add_argument("--x"); hashlib.sha256(json.dumps({"i": i}).encode()).digest()
    if i % 5 == 0:
        with open(f"/run/n{n}.new", "w") as f: f.write(str(i))
        os.rename(f"/run/n{n}.new", f"/run/n{n}")`;

async function open(label, bundle) {
	const dir = path.join(workdir, label);
	mkdirSync(dir);
	const cfg = { src: path.resolve(opt.src), bundle: path.resolve(bundle), image: path.resolve(opt.image), workdir: dir, machine, cmdline: machine.cmdline,
		cpus, mem: Number(opt.mem), imageSha256: createHash("sha256").update(readFileSync(opt.image)).digest("hex") };
	const host = await (await import(`./lib/${opt.host}.mjs`))[`${opt.host}Host`](cfg);
	host.machine = machine;
	return { label, host };
}
const steps = async (m) => (await m.must(`cat ${Array.from({ length: cpus }, (_, n) => `/run/n${n}`).join("; echo; cat ")}`)).split("\n").reduce((a, x) => a + Number(x), 0);
/** The steps of all programs in `ms`, for each second of the clock of this host. */
async function speed(m, ms) {
	const at = performance.now(), a = await steps(m);
	await sleep(ms);
	const b = await steps(m);
	return ((b - a) * 1000) / (performance.now() - at);
}

const rows = [];
const order = [["a", opt.a], ["b", opt.b]];
for (let i = 0; i < Number(opt.runs); i++) for (const [label, bundle] of i % 2 ? [...order].reverse() : order) {
	const { host } = await open(`${label}${i}`, bundle);
	const o = { disk: "bench", append };
	let m = await Machine.start(host, o);
	await m.booted();
	await m.must(`cat >/run/load.py <<'E'\n${LOAD}\nE\nfor n in $(seq 0 ${cpus - 1}); do systemd-run -q --unit=load-$n python3 /run/load.py $n; done`);
	await sleep(20000);
	const before = await speed(m, after);
	const cache = (await m.must("grep 'kw cache' /proc/cpuinfo | head -1")).replace(/^.*: /, "");
	const t = performance.now(), s = await m.snapshot("bench"), stored = Math.round(performance.now() - t);
	const r = performance.now();
	m = await Machine.start(host, { ...o, restore: "bench" });
	await m.must("true");
	const back = Math.round(performance.now() - r), then = await speed(m, after);
	const row = { bundle: label, run: i, save: s.ms, stored, mib: Math.round(s.bytes / 104857.6) / 10, return: back, work: Math.round((then / before) * 1000) / 1000, before: Math.round(before), cache };
	rows.push(row);
	console.log(JSON.stringify(row));
	await m.kill();
	await host.close();
}
const median = (a) => { const s = [...a].sort((x, y) => x - y), n = s.length; return n % 2 ? s[(n - 1) / 2] : (s[n / 2 - 1] + s[n / 2]) / 2; };
console.log("\n| Bundle | save ms | stored ms | MiB | return ms | work |\n| --- | ---: | ---: | ---: | ---: | ---: |");
for (const [label, bundle] of order) {
	const r = rows.filter((x) => x.bundle === label);
	const cell = (k) => { const v = r.map((x) => x[k]); return `${Math.round(median(v) * 1000) / 1000} (${Math.min(...v)}-${Math.max(...v)})`; };
	console.log(`| ${path.basename(path.dirname(path.resolve(bundle)))}/${path.basename(bundle)} | ${["save", "stored", "mib", "return", "work"].map(cell).join(" | ")} |`);
}
console.log(`\n${opt.host}, ${cpus} CPU, ${opt.mem} MiB, kw.cache=${opt.cache}, ${opt.runs} saves each in turns, median (range).`);
if (opt.json) writeFileSync(opt.json, `${JSON.stringify({ options: opt, rows }, null, 1)}\n`);
rmSync(workdir, { recursive: true, force: true });
