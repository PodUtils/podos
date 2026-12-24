#!/usr/bin/env node
// SPDX-License-Identifier: 0BSD
// Show which programs of a boot run the user instructions: instruction
// samples of the kernel, from the start to the state "running".
//
//   images/web/system/profile.mjs --src DIR --bundle FILE --image FILE
//       [--cmdline FILE] [--append TEXT] [--disk FILE] [--top N] [--json FILE] [--prompt]
//
// Node only. --prompt goes on to the shell prompt of the console. --disk keeps the data disk, so that a second run measures a
// later boot; --json writes the whole report of the SDK. The table has one row for each command name: its processes,
// its share and its instructions in millions; then the files whose code ran.
// Exit codes: 0 done, 64 usage.
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { pathToFileURL } from "node:url";
import { promptClock } from "./lib/prompt.mjs";

const opt = { top: "28" };
const args = process.argv.slice(2);
while (args.length) {
	const a = args.shift().replace(/^--/, "");
	opt[a] = a === "prompt" ? true : args.shift();
}
if (!opt.src || !opt.bundle || !opt.image) {
	console.error("usage: profile.mjs --src DIR --bundle FILE --image FILE [--append TEXT] [--disk FILE] [--top N]");
	process.exit(64);
}
const machine = JSON.parse(readFileSync(opt.image.replace(/\.erofs$/, ".json"), "utf8"));
const sdk = await import(pathToFileURL(path.resolve(opt.src, "js/node.ts")).href);
const bytes = readFileSync(opt.bundle);
const dir = mkdtempSync(path.join(process.env.TMPDIR ?? tmpdir(), "web-profile-"));
const disk = opt.disk ?? path.join(dir, "disk.img");
if (!existsSync(disk)) await sdk.createImageFromKwsparse(disk, sdk.bundledBoot(await WebAssembly.compile(bytes)).datadisk);
const EVERY = 50000;
const dec = new TextDecoder(), clock = promptClock(performance.now(), (s) => vm.write(s));
const vm = await sdk.createKernel({
	worker: true, kernel: bytes, distro: { kind: "file", path: path.resolve(opt.image), readOnly: true }, disks: [{ kind: "file", path: disk }],
	memoryMiB: 512, net: { kind: "net", backend: { kind: "direct" } }, consoleSize: { cols: 120, rows: 40 },
	cmdline: [opt.cmdline ? readFileSync(opt.cmdline, "utf8").trim() : machine.cmdline, opt.append].filter(Boolean).join(" "), profile: { insns: EVERY, hz: 0 }, log: () => {}, onOutput: (b) => clock.see(dec.decode(b, { stream: true })),
});
const run = (s) => vm.exec("bash", ["-c", s], { user: "root", timeout: 300000 });
for (;;) if ((await run("systemctl is-system-running --wait").catch(() => null))?.stdout) break;
while (opt.prompt && clock.at.prompt === null) await new Promise((r) => setTimeout(r, 100));
const report = await vm.profile();
const forks = (await run("awk '/^processes/ { print $2 }' /proc/stat")).stdout.trim();
await run("sync; systemctl poweroff --no-block").catch(() => {});
await Promise.race([vm.exited, new Promise((r) => setTimeout(r, 30000))]);

const by = new Map(), files = new Map();
let total = 0;
for (const r of report.rows) {
	const e = by.get(r.comm) ?? { n: 0, pids: new Set() };
	e.n += r.insnSamples;
	e.pids.add(r.pid);
	by.set(r.comm, e);
	total += r.insnSamples;
}
for (const f of report.files ?? []) files.set(f.path, (files.get(f.path) ?? 0) + f.insnSamples);
const m = (n) => (n * EVERY / 1e6).toFixed(1);
console.log(`${m(total)} M user instructions, ${forks} processes\n\n| Command | processes | share | M instructions |\n| --- | ---: | ---: | ---: |`);
for (const [c, e] of [...by].sort((a, b) => b[1].n - a[1].n).slice(0, Number(opt.top)))
	console.log(`| ${c} | ${e.pids.size} | ${(100 * e.n / total).toFixed(1)}% | ${m(e.n)} |`);
console.log("\n| File of the code | share |\n| --- | ---: |");
for (const [f, n] of [...files].sort((a, b) => b[1] - a[1]).slice(0, 14)) console.log(`| ${f} | ${(100 * n / total).toFixed(1)}% |`);
if (opt.json) writeFileSync(opt.json, JSON.stringify(report));
rmSync(dir, { recursive: true, force: true });
process.exit(0);
