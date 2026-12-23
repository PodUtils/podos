#!/usr/bin/env node
// SPDX-License-Identifier: 0BSD
// The "real systemd" checks of the web system: 13 checks on a booted image,
// the same in Node and in Chromium.
//
//   images/web/system/run.mjs --src DIR --bundle FILE --image FILE [OPTION...]
//
//   --src DIR        the upstream checkout (its js/ is the SDK)
//   --bundle FILE    the kernel bundle (unkernel.wasm)
//   --image FILE     the image (web-arm64.kwroot.erofs)
//   --cmdline FILE   the kernel command line (default: IMAGE with .cmdline)
//   --host NAME      node (default) or chromium
//   --packages FILE  the package disk of the checks (packages.sh)
//   --golden DIR     the golden snapshot (images/web/golden.mjs), for check 13
//   --cpus N, --mem MiB   the machine (default 1 and 512)
//   --only N,N       run only these checks
//   --json FILE      write each result
//   --list           print the checks
//
// Each line of the output has a state: pass; fail; limit (the kernel does
// not have the feature, the check says why); info. A check never becomes a
// limit because it fails: the check file names each limit.
// Exit codes: 0 no check failed, 1 a check failed, 64 usage.
import { createHash } from "node:crypto";
import { mkdtempSync, existsSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { Machine, Results } from "./lib/machine.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));
const FILES = ["01-state", "02-analyze", "03-types", "04-sockets", "05-timers", "06-cgroups", "07-sandbox",
	"08-sessions", "09-journal", "10-devices", "11-containers", "12-packages", "13-snapshot"];
const opt = { host: "node", cpus: "1", mem: "512" };
const args = process.argv.slice(2);
while (args.length) {
	const a = args.shift().replace(/^--/, "");
	if (a === "list") opt.list = true;
	else opt[a] = args.shift();
}
const checks = [];
for (const f of FILES) checks.push({ id: f.slice(0, 2), file: f, ...(await import(path.join(here, "checks", `${f}.mjs`))).default });
if (opt.list) {
	for (const c of checks) console.log(`${c.id} ${c.title}`);
	process.exit(0);
}
if (!opt.src || !opt.bundle || !opt.image) {
	console.error("usage: run.mjs --src DIR --bundle FILE --image FILE [--host node|chromium] [--only N,N] [--json FILE] [--list]");
	process.exit(64);
}
opt.cmdline ??= opt.image.replace(/\.erofs$/, ".cmdline");
const workdir = mkdtempSync(path.join(process.env.TMPDIR ?? tmpdir(), "web-system-"));
const cfg = {
	src: path.resolve(opt.src), bundle: path.resolve(opt.bundle), image: path.resolve(opt.image), workdir,
	cmdline: existsSync(opt.cmdline) ? readFileSync(opt.cmdline, "utf8").trim() : "console=hvc0 rdinit=/init",
	cpus: Number(opt.cpus), mem: Number(opt.mem), packages: opt.packages && path.resolve(opt.packages),
	golden: opt.golden && path.resolve(opt.golden),
	imageSha256: createHash("sha256").update(readFileSync(opt.image)).digest("hex"),
};
if (cfg.golden) {
	// A golden snapshot belongs to one kernel, image, memory size and CPU count.
	const g = JSON.parse(readFileSync(path.join(cfg.golden, "golden.json"), "utf8"));
	const bundle = createHash("sha256").update(readFileSync(cfg.bundle)).digest("hex");
	const other = [["kernel", g.kernel.sha256, bundle], ["image", g.image.sha256, cfg.imageSha256], ["memory", g.memoryMiB, cfg.mem], ["CPUs", g.cpus, cfg.cpus]].filter(([, x, y]) => x !== y).map(([n]) => n);
	if (other.length) {
		console.log(`the golden snapshot is for another ${other.join(" and ")}: not used`);
		cfg.golden = undefined;
	}
}
const lib = { node: "nodeHost", chromium: "chromiumHost" }[opt.host];
if (!lib) { console.error(`no host ${opt.host}`); process.exit(64); }
const host = await (await import(`./lib/${opt.host}.mjs`))[lib](cfg);

const only = opt.only?.split(",").map((x) => x.padStart(2, "0"));
const report = { host: host.name, bundle: opt.bundle, image: opt.image, cpus: cfg.cpus, mem: cfg.mem, checks: [] };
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
	if (only && !only.includes(c.id)) continue;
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
	console.log(`\n${t.state.toUpperCase()} ${c.id} ${c.title} (${s} s)`);
	for (const r of t.rows) console.log(`  ${r.state.padEnd(5)} ${r.name}${r.detail ? `: ${r.detail.replaceAll("\n", "\n          ")}` : ""}`);
	report.checks.push({ id: c.id, title: c.title, state: t.state, seconds: s, rows: t.rows });
}
const count = (s) => report.checks.filter((c) => c.state === s).length;
console.log(`\n${report.checks.length} checks: ${count("pass")} pass, ${count("limit")} with a known limit, ${count("fail")} fail`);
if (opt.json) writeFileSync(opt.json, `${JSON.stringify(report, null, 1)}\n`);
if (ctx.shared) await ctx.shared.kill().catch(() => {});
await host.close();
rmSync(workdir, { recursive: true, force: true });
process.exit(count("fail") ? 1 : 0);
