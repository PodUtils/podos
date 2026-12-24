#!/usr/bin/env node
// SPDX-License-Identifier: 0BSD
// The checks of a system for the page, on a booted image, the same in Node and
// in Chromium. Three parts: `general` for each system (start, disk, network,
// save, identity, space, a quiet disk), `systemd` (the proof that it is a real systemd), and
// `debian` (apt, dpkg, containers). The descriptor of the image names its
// parts, its account, its console and its disks.
//
//   images/web/system/run.mjs --src DIR --bundle FILE --image FILE [OPTION...]
//
//   --src DIR        the upstream checkout (its js/ is the SDK)
//   --bundle FILE    the kernel bundle (unkernel.wasm)
//   --image FILE     the image (web-arm64.kwroot.erofs)
//   --machine JSON   the descriptor (default: IMAGE with .json)
//   --cmdline FILE   another kernel command line than that of the descriptor
//   --parts LIST     general,systemd,debian (default: those of the descriptor)
//   --host NAME      node (default) or chromium
//   --packages FILE  the package disk of the checks (packages.sh)
//   --golden JSON    the golden snapshot (images/web/golden.mjs), for check 13
//   --copies N       the copies of check 16 (default 20)
//   --quiet N        the seconds of check g7 (default 600)
//   --cpus N, --mem MiB   the machine (default 1 and 512)
//   --only ID,ID     run only these checks (g1, 6)
//   --json FILE      write each result
//   --list           print the checks
//
// Each line of the output has a state: pass; fail; limit (the kernel does
// not have the feature, the check says why); info. A check never becomes a
// limit because it fails: the check file names each limit.
// Exit codes: 0 no check failed, 1 a check failed or the parts do not fit, 64 usage.
import { createHash } from "node:crypto";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { goldenFiles } from "./lib/files.mjs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { Machine, Results } from "./lib/machine.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));
const PARTS = {
	general: ["g1-start", "g2-disk", "g3-network", "g4-save", "g5-identity", "g6-space", "g7-quiet", "g8-jobs", "g9-saves", "g10-sizes"],
	systemd: ["01-state", "02-analyze", "03-types", "04-sockets", "05-timers", "06-cgroups", "07-sandbox",
		"08-sessions", "09-journal", "10-devices", "13-snapshot", "16-copies", "19-links"],
	debian: ["11-containers", "12-packages", "14-upgrade", "15-full", "17-setup", "18-engines", "20-torn", "21-import", "22-grown"],
};
const opt = { host: "node", cpus: "1", mem: "512" };
const args = process.argv.slice(2);
while (args.length) {
	const a = args.shift().replace(/^--/, "");
	if (a === "list") opt.list = true;
	else opt[a] = args.shift();
}
const checks = [];
for (const [part, files] of Object.entries(PARTS))
	for (const f of files) checks.push({ id: f.split("-")[0], part, ...(await import(path.join(here, "checks", part, `${f}.mjs`))).default });
if (opt.list) {
	for (const c of checks) console.log(`${c.id} ${c.part}: ${c.title}`);
	process.exit(0);
}
if (!opt.src || !opt.bundle || !opt.image) {
	console.error("usage: run.mjs --src DIR --bundle FILE --image FILE [--host node|chromium] [--only N,N] [--json FILE] [--list]");
	process.exit(64);
}
const machine = JSON.parse(readFileSync(opt.machine ?? opt.image.replace(/\.erofs$/, ".json"), "utf8"));
const parts = (opt.parts?.split(",") ?? machine.checks);
const workdir = mkdtempSync(path.join(process.env.TMPDIR ?? tmpdir(), "web-system-"));
const cfg = {
	src: path.resolve(opt.src), bundle: path.resolve(opt.bundle), image: path.resolve(opt.image), workdir,
	machine, cmdline: opt.cmdline ? readFileSync(opt.cmdline, "utf8").trim() : machine.cmdline,
	cpus: Number(opt.cpus), mem: Number(opt.mem), packages: opt.packages && path.resolve(opt.packages),
	golden: opt.golden && goldenFiles(opt.golden), copies: opt.copies && Number(opt.copies), quiet: opt.quiet && Number(opt.quiet),
	imageSha256: createHash("sha256").update(readFileSync(opt.image)).digest("hex"),
};
if (cfg.golden) {
	// A golden snapshot belongs to one kernel, image, memory size and CPU count.
	const g = cfg.golden.about;
	const bundle = createHash("sha256").update(readFileSync(cfg.bundle)).digest("hex");
	const other = [["kernel", g.kernel.sha256, bundle], ["image", g.image.sha256, cfg.imageSha256], ["memory", g.memoryMiB, cfg.mem], ["CPUs", g.cpus, cfg.cpus]].filter(([, x, y]) => x !== y).map(([n]) => n);
	if (other.length) {
		console.error(`run.mjs: the golden snapshot is for another ${other.join(" and ")}: the parts do not fit`);
		process.exit(1);
	}
}
const lib = { node: "nodeHost", chromium: "chromiumHost" }[opt.host];
if (!lib) { console.error(`no host ${opt.host}`); process.exit(64); }
const host = await (await import(`./lib/${opt.host}.mjs`))[lib](cfg);
host.machine = machine;

const only = opt.only?.split(",").map((x) => x.padStart(2, "0"));
for (const x of only ?? []) if (!checks.some((c) => c.id === x)) { console.error(`run.mjs: no check ${x}`); process.exit(64); }
// The page of the Chromium host has no relay, so its machines reach no internet.
if (opt.host === "chromium") for (const c of checks) if (c.internet) {
	if (only?.includes(c.id)) { console.error(`run.mjs: check ${c.id} needs the internet, which the host chromium does not have`); process.exit(64); }
	c.part = "node only";
}
const report = { host: host.name, bundle: opt.bundle, bundle_sha256: createHash("sha256").update(readFileSync(opt.bundle)).digest("hex"), image: opt.image, image_sha256: cfg.imageSha256, cpus: cfg.cpus, mem: cfg.mem, checks: [] };
console.log(`host ${host.name}, ${cfg.cpus} CPU, ${cfg.mem} MiB`);
// The checks share one booted machine, and a check that needs another
// machine (a reboot, a kill, a snapshot) starts its own.
const ctx = { host, cfg, shared: null };
async function shared() {
	if (!ctx.shared) {
		ctx.shared = await Machine.start(host, { disk: "shared", usb: true });
		ctx.sharedState = await ctx.shared.booted();
	}
	return ctx.shared;
}
for (const c of checks) {
	if (only ? !only.includes(c.id) : !parts.includes(c.part)) continue;
	const t = new Results(), start = performance.now();
	try {
		await c.run({ t, host, cfg, shared, sharedState: () => ctx.sharedState, Machine });
	} catch (e) {
		t.add("fail", "the check ran to its end", e.stack ?? e);
		// The next check gets a new machine when this one does not answer.
		if (ctx.shared && !(await ctx.shared.sh("true", { timeout: 5000 }).catch(() => ({}))).ok) {
			await ctx.shared.kill().catch(() => {});
			ctx.shared = null;
		}
	}
	const s = Math.round((performance.now() - start) / 100) / 10;
	console.log(`\n${t.state.toUpperCase()} ${c.id} ${c.part}: ${c.title} (${s} s)`);
	for (const r of t.rows) console.log(`  ${r.state.padEnd(5)} ${r.name}${r.detail ? `: ${r.detail.replaceAll("\n", "\n          ")}` : ""}`);
	report.checks.push({ id: c.id, part: c.part, title: c.title, state: t.state, seconds: s, rows: t.rows });
}
const count = (s) => report.checks.filter((c) => c.state === s).length;
console.log(`\n${report.checks.length} checks: ${count("pass")} pass, ${count("limit")} with a known limit, ${count("fail")} fail`);
if (!report.checks.length) console.error("run.mjs: no check ran: no part of the descriptor or of --parts is known");
if (opt.json) writeFileSync(opt.json, `${JSON.stringify(report, null, 1)}\n`);
if (ctx.shared) await ctx.shared.kill().catch(() => {});
await host.close();
rmSync(workdir, { recursive: true, force: true });
process.exit(count("fail") || !report.checks.length ? 1 : 0);
