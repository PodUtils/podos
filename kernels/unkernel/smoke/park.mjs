#!/usr/bin/env node
// SPDX-License-Identifier: 0BSD
// A snapshot of a guest with programs that stand still: held by a tracer (gdb,
// strace), in the wait for a vfork child, and in the wait for a slow disk
// (patches/linux/0014 to 0016), at an event of its tracer and in the wait for a
// FUSE daemon (0018, 0019). Each goes on after the snapshot and after a restore.
//
//   node park.mjs SRC BUNDLE PARK PARK-EVENTS [CPUS]
//
// PARK and PARK-EVENTS are the static programs of park.c and park-events.c for the
// guest. One line for each test.
// Exit codes: 0 pass, 1 a test failed, 64 usage.
import { readFileSync } from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const [src, bundle, park, events, cpus = "1"] = process.argv.slice(2);
if (!events) { console.error("usage: park.mjs SRC BUNDLE PARK PARK-EVENTS [CPUS]"); process.exit(64); }
const sdk = await import(pathToFileURL(path.resolve(src, "js/node.ts")).href);
const bytes = readFileSync(bundle);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let bad = 0;
const say = (ok, name, detail) => { if (!ok) bad++; console.log(`park: ${name}: ${ok ? "pass" : `fail: ${detail}`}`); };
const boot = (o = {}) => sdk.createKernel({ kernel: bytes, memoryMiB: 256, cpus: Number(cpus), log: () => {}, onOutput: () => {}, ...o });
const sh = async (vm, script, timeout = 60000) => {
	const r = await vm.exec("sh", ["-c", script], { timeout });
	if (r.exitCode !== 0) throw new Error(`exit ${r.exitCode}: ${script.slice(0, 120)}: ${r.stderr}`);
	return r.stdout.trim();
};
const until = async (what, f, ms = 30000) => {
	for (const end = performance.now() + ms; performance.now() < end; await sleep(200)) if (await f()) return;
	throw new Error(`${what}: not in ${ms} ms`);
};
const test = async (name, f) => { try { await f(name); } catch (e) { say(false, name, String(e.message ?? e)); } };

/** A machine where the programs of FILE stand still. */
async function still(file, mode) {
	const vm = await boot(), program = readFileSync(file).toString("base64");
	for (let i = 0; i < program.length; i += 60000) await sh(vm, `echo ${program.slice(i, i + 60000)} >>/tmp/p64`);
	await sh(vm, `base64 -d /tmp/p64 >/tmp/park && chmod 755 /tmp/park && mkdir -p /tmp/m && (/tmp/park ${mode} /tmp/m >/tmp/out 2>&1 &)`);
	await until(`the programs of ${mode} stand still`, () => vm.exec("test", ["-e", "/tmp/m/ready"]).then((r) => r.exitCode === 0));
	return vm;
}
/** Let them go on; the lines that are not "ok". */
async function go(vm) {
	await sh(vm, ": >/tmp/m/go");
	await until("the end of the programs", async () => /^end$/m.test(await sh(vm, "cat /tmp/out")), 60000).catch(async (e) => { throw new Error(`${e.message}: ${await sh(vm, "cat /tmp/out")}`); });
	const lines = (await sh(vm, "cat /tmp/out")).split("\n");
	if (lines.length < 2) throw new Error("no line of a program");
	return lines.filter((l) => l !== "end" && !l.endsWith(" ok")).join("; ");
}
for (const [file, mode, what] of [[park, "traced", "programs that a tracer holds"], [park, "vfork", "a stopped vfork child and its parent"],
	[events, "events", "programs at an event of their tracer"], [events, "fuse", "a program that waits for a FUSE daemon"]]) {
	await test(`${what}: a snapshot, and they go on`, async (name) => {
		const vm = await still(file, mode);
		await vm.snapshot();
		const wrong = await go(vm);
		say(!wrong, name, wrong);
		vm.stop();
	});
	await test(`${what}: a restore, a second one from that machine, and they go on`, async (name) => {
		let vm = await still(file, mode);
		for (let i = 0; i < 2; i++) {
			const snap = await vm.snapshot({ stop: true });
			await vm.exited;
			vm = await boot({ restore: snap });
		}
		const wrong = await go(vm);
		say(!wrong, name, wrong);
		vm.stop();
	});
}
await test("a disk request that the host has for 5 s: the snapshot waits for it", async (name) => {
	const base = new sdk.ZeroBase(16 << 20);
	base.identity = "zero";
	const disk = new sdk.CowDisk(base);
	let slow = 0;
	const write = disk.write.bind(disk);
	disk.write = async (off, views) => { if (slow) { slow--; await sleep(5000); } return write(off, views); };
	const vm = await boot({ disks: [disk] });
	const dev = await sh(vm, "for d in /sys/block/wd*; do [ $(cat $d/size) = 32768 ] && echo ${d##*/}; done");
	slow = 1;
	await sh(vm, `(dd if=/dev/zero of=/dev/${dev} bs=4096 count=1 oflag=direct >/tmp/dd 2>&1; echo "end $?" >>/tmp/dd) >/dev/null 2>&1 &`);
	await until("the request is under way", () => slow === 0);
	const at = performance.now();
	const why = await vm.snapshot({ forkDisks: true }).then(() => "", (e) => e.message);
	const ms = Math.round(performance.now() - at);
	await until("the end of dd", async () => /^end 0$/m.test(await sh(vm, "cat /tmp/dd")));
	say(!why && ms > 2000, name, `${why} after ${ms} ms`);
	vm.stop();
});
console.log(bad ? `park: ${bad} failed` : "park: pass");
process.exit(bad ? 1 : 0);
