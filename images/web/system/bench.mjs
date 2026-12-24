#!/usr/bin/env node
// SPDX-License-Identifier: 0BSD
// Measure the boot of the web system: cold boots on a new disk ("first"),
// on a used disk ("later"), and starts from a snapshot.
//
//   images/web/system/bench.mjs --src DIR --bundle FILE --image FILE [OPTION...]
//
//   --host node|chromium, --cpus N, --mem MiB, --machine JSON, --cmdline FILE   as run.mjs
//   --append TEXT    add to the kernel command line
//   --compare TEXT   boot each kind a second time with TEXT on the command
//                    line, in turns with the first
//   --bundle2 FILE   the same with another kernel bundle (Node only)
//   --rest S         seconds of rest before the memory is read (default 5)
//   --runs N         boots of each kind (default 5)
//   --kinds LIST     first,later,golden (default first,later); golden is a
//                    start from the golden snapshot --golden JSON, and its
//                    `running` includes the new identity (guest identity)
//   --insns FILE     the static program of insns.c: count user instructions
//   --json FILE      write each run
//
// The columns: `login` and `prompt` (the text on the console) and `running`
// (systemctl is-system-running) in ms from the start of the machine, the
// user instructions (millions), the processes and system time, and the
// memory after the rest; in Chromium also what the page fetches with an empty
// HTTP cache. Hold the lock of the host for timed runs.
// Exit codes: 0 done, 1 a boot failed, 64 usage.
import { createHash } from "node:crypto";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { loadavg, tmpdir } from "node:os";
import { goldenFiles } from "./lib/files.mjs";
import path from "node:path";
import { Machine } from "./lib/machine.mjs";

const opt = { host: "node", cpus: "1", mem: "512", runs: "5", kinds: "first,later", rest: "5" };
const args = process.argv.slice(2);
while (args.length) opt[args.shift().replace(/^--/, "")] = args.shift();
if (!opt.src || !opt.bundle || !opt.image) {
	console.error("usage: bench.mjs --src DIR --bundle FILE --image FILE [--host node|chromium] [--runs N] [--kinds first,later,golden]");
	process.exit(64);
}
const machine = JSON.parse(readFileSync(opt.machine ?? opt.image.replace(/\.erofs$/, ".json"), "utf8"));
const cfg = {
	src: path.resolve(opt.src), bundle: path.resolve(opt.bundle), image: path.resolve(opt.image),
	workdir: mkdtempSync(path.join(process.env.TMPDIR ?? tmpdir(), "web-bench-")),
	machine, cmdline: opt.cmdline ? readFileSync(opt.cmdline, "utf8").trim() : machine.cmdline,
	cpus: Number(opt.cpus), mem: Number(opt.mem), golden: opt.golden && goldenFiles(opt.golden),
	imageSha256: createHash("sha256").update(readFileSync(opt.image)).digest("hex"),
};
const host = await (await import(`./lib/${opt.host}.mjs`))[`${opt.host}Host`](cfg);
host.machine = machine;
const insns = opt.insns ? readFileSync(opt.insns).toString("base64") : null;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function measure(m, golden) {
	if (golden) await m.mustOp("identity");
	const ready = Math.round(performance.now() - m.started);
	const row = { state: await m.booted(), running: golden ? ready : m.ready_ms };
	for (let i = 0; i < 100 && (await m.port.marks()).prompt === null; i++) await sleep(100);
	Object.assign(row, await m.port.marks());
	if (insns) {
		await m.must(`echo ${insns} | base64 -d >/run/insns && chmod 755 /run/insns`);
		row.minsns = Math.round(Number(await m.must("/run/insns")) / 1e6);
	}
	row.forks = Number(await m.must("awk '/^processes/ { print $2 }' /proc/stat"));
	row.analyze = (await m.must("systemd-analyze time | head -1")).replace(/^Startup finished in /, "");
	await sleep(Number(opt.rest) * 1000);
	const kib = await m.must("sync; awk '/^(MemTotal|MemAvailable|AnonPages|Slab|Cached):/ { print $2 }' /proc/meminfo");
	const [total, avail, cached, anon, slab] = kib.split("\n").map(Number);
	Object.assign(row, { used_mib: Math.round((total - avail) / 1024), anon_mib: Math.round(anon / 1024), slab_mib: Math.round(slab / 1024), cached_mib: Math.round(cached / 1024) });
	return row;
}

const kinds = opt.kinds.split(","), rows = [];
const variants = [{ label: "", append: opt.append }];
if (opt.compare) variants.push({ label: ` ${opt.compare}`, append: [opt.append, opt.compare].filter(Boolean).join(" ") });
if (opt.bundle2) variants.push({ label: ` ${path.basename(opt.bundle2)}`, append: opt.append, bundle: path.resolve(opt.bundle2) });
let bad = 0;
for (let i = 0; i < Number(opt.runs); i++) for (const v of i % 2 ? [...variants].reverse() : variants) {
	await host.makeDisk("bench");
	for (const kind of kinds) {
		const load = loadavg()[0].toFixed(1);
		const golden = kind === "golden";
		if (golden) await host.installGolden(cfg.golden, "golden");
		const before = host.stats?.bytes;
		const m = await Machine.start(host, golden ? { disk: "golden", restore: "golden" } : { disk: "bench", append: v.append, bundle: v.bundle });
		const row = { kind: kind + v.label, run: i, load, ...(await measure(m, golden)) };
		if (before !== undefined) row.fetched_mib = Math.round((host.stats.bytes - before) / 104857.6) / 10;
		if (row.state !== "running") bad++;
		rows.push(row);
		console.log(JSON.stringify(row));
		await m.powerOff();
	}
}
const median = (a) => { const s = [...a].sort((x, y) => x - y), n = s.length; return n % 2 ? s[(n - 1) / 2] : (s[n / 2 - 1] + s[n / 2]) / 2; };
console.log("\n| Kind | runs | login ms | prompt ms | running ms | user Minsn | processes | used MiB | anon MiB | fetched MiB |\n| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |");
for (const kind of kinds.flatMap((k) => variants.map((v) => k + v.label))) {
	const r = rows.filter((x) => x.kind === kind);
	const cell = (k) => { const v = r.map((x) => x[k]).filter((x) => x != null); return v.length ? `${Math.round(median(v) * 10) / 10} (${Math.min(...v)}-${Math.max(...v)})` : "-"; };
	console.log(`| ${kind} | ${r.length} | ${["login", "prompt", "running", "minsns", "forks", "used_mib", "anon_mib", "fetched_mib"].map(cell).join(" | ")} |`);
}
console.log(`\n${host.name}, ${cfg.cpus} CPU, ${cfg.mem} MiB, median (range).`);
if (opt.json) writeFileSync(opt.json, `${JSON.stringify({ host: host.name, options: opt, rows }, null, 1)}\n`);
await host.close();
rmSync(cfg.workdir, { recursive: true, force: true });
process.exit(bad ? 1 : 0);
