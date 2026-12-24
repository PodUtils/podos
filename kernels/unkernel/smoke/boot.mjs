#!/usr/bin/env node
// SPDX-License-Identifier: 0BSD
// Boot an unkernel kernel to the base shell under Node, some times,
// and print one JSON line for each boot.
//
//   node boot.mjs SRC KERNEL [--initrd FILE] [--cpus N] [--mem MiB] [--runs N]
//                 [--expect-config FILE]
//
// SRC is the upstream checkout (its js/node.ts is the SDK). KERNEL is a
// bundle or a plain kernel module (32-bit or 64-bit memory); a plain module
// needs --initrd. Each line has: the release, the CPUs, the width of the
// memory, the host time from createKernel() to an answered command (ms), the
// time stamp of the kernel at "Run /init" (ms), and MemTotal and
// MemAvailable (KiB). Exit codes: 0 each boot answered, 1 one did not,
// 64 usage.
import { readFileSync } from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const args = process.argv.slice(2);
const pos = [];
const opt = { cpus: 1, mem: 512, runs: 1, initrd: null };
while (args.length) {
	const a = args.shift();
	if (a.startsWith("--")) opt[a.slice(2)] = /^\d+$/.test(args[0]) ? Number(args.shift()) : args.shift();
	else pos.push(a);
}
if (pos.length !== 2) {
	console.error("usage: boot.mjs SRC KERNEL [--initrd FILE] [--cpus N] [--mem MiB] [--runs N]");
	process.exit(64);
}
const sdk = await import(pathToFileURL(path.resolve(pos[0], "js/node.ts")).href);
const bytes = readFileSync(pos[1]);
const module = await WebAssembly.compile(bytes);
const wide = sdk.moduleIsMemory64 ? sdk.moduleIsMemory64(module) : undefined;
const probe = "uname -r; nproc; cat /proc/meminfo; dmesg | grep -E 'Run /init|Memory:'";
let bad = 0;
for (let i = 0; i < opt.runs; i++) {
	const start = performance.now();
	const boot = opt.initrd ? { initrd: readFileSync(opt.initrd), cmdline: "console=hvc0 rdinit=/init" } : {};
	const vm = await sdk.createKernel({ kernel: opt.initrd ? module : bytes, memoryMiB: opt.mem, cpus: opt.cpus, log: () => {}, onOutput: () => {}, ...boot });
	const first = await vm.exec("true", [], { timeout: 60000 });
	const ms = performance.now() - start;
	const r = await vm.exec("sh", ["-c", probe], { timeout: 60000 });
	const lines = r.stdout.split("\n");
	const kib = (name) => Number(new RegExp(`^${name}:\\s+(\\d+)`, "m").exec(r.stdout)?.[1]);
	const init = /\[\s*([\d.]+)\] Run \/init/.exec(r.stdout)?.[1];
	const ok = first.exitCode === 0 && Number(lines[1]) === opt.cpus;
	if (!ok) bad++;
	console.log(JSON.stringify({ ok, release: lines[0], cpus: Number(lines[1]), wide, ms: Math.round(ms), init_ms: init && Math.round(init * 1000), total: kib("MemTotal"), avail: kib("MemAvailable") }));
	vm.stop();
	globalThis.gc?.();
}
process.exit(bad ? 1 : 0);
