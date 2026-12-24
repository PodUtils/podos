#!/usr/bin/env node
// SPDX-License-Identifier: 0BSD
// The kernel bundle and the JavaScript SDK of one series fit together, and a
// start with another one says so (patches/unkernel, js/core).
//
//   node sdk.mjs SRC BUNDLE UPSTREAM INPUT
//
// SRC is the upstream checkout with the patches of podos, UPSTREAM a directory
// with js/ of the same commit with no patch, INPUT the static program of
// input.c for the guest. One line for each test. Exit codes: 0 pass, 1 a test
// failed, 64 usage.
import { readFileSync } from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const [src, bundle, upstream, input] = process.argv.slice(2);
if (!input) { console.error("usage: sdk.mjs SRC BUNDLE UPSTREAM INPUT"); process.exit(64); }
const load = (dir) => import(pathToFileURL(path.resolve(dir, "js/node.ts")).href);
const sdk = await load(src), bytes = readFileSync(bundle);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let bad = 0;
const say = (ok, name, detail) => { if (!ok) bad++; console.log(`sdk: ${name}: ${ok ? "pass" : `fail: ${detail}`}`); };
const boot = (s, o = {}) => s.createKernel({ kernel: bytes, memoryMiB: 256, cpus: 1, log: () => {}, onOutput: () => {}, ...o });
const sh = async (vm, script, timeout = 60000) => {
	const r = await vm.exec("sh", ["-c", script], { timeout });
	if (r.exitCode !== 0) throw new Error(`exit ${r.exitCode}: ${script}: ${r.stderr}`);
	return r.stdout.trim();
};
const test = async (name, f) => { try { await f(name); } catch (e) { say(false, name, e.stack ?? e); } };
/** The bundle with the last byte of the first `text` changed. */
const changed = (text, last) => { const b = Buffer.from(bytes), i = b.indexOf(text); if (i < 0) throw new Error(`no ${text} in the bundle`); b[i + text.length - 1] = last.charCodeAt(0); return b; };
const refusal = (kernel) => boot(sdk, { kernel }).then((vm) => { vm.stop(); return "it started"; }, (e) => String(e.message));

await test("a kernel for another host ABI is refused with one line", async (name) => {
	const text = await refusal(changed("unkernel.hostabi1", "9"));
	say(/needs an SDK with host ABI 9/.test(text) && !text.includes("\n"), name, text);
});
await test("a kernel with an import that the SDK lacks is refused with one line", async (name) => {
	const text = await refusal(changed("kw_host_jit_free", "x"));
	say(/lacks functions that the kernel imports: unkernel\.kw_host_jit_frex/.test(text) && !text.includes("\n"), name, text);
});
await test("the kernel runs without packs on an SDK that does not know them", async (name) => {
	const log = [], vm = await boot(await load(upstream), { log: (m) => log.push(m) });
	const text = await sh(vm, "i=0; while [ $i -lt 20000 ]; do i=$((i + 1)); done; echo $i");
	say(text === "20000", name, `${text} ${log.join("; ")}`);
	vm.stop();
});
await test("the lease gives the MTU of the host to the link", async (name) => {
	const vm = await boot(sdk, { net: { kind: "net", mtu: 1380, backend: { kind: "direct" } } });
	let mtu = "";
	for (let i = 0; i < 60 && mtu !== "1380"; i++) { mtu = await sh(vm, "cat /sys/class/net/eth0/mtu"); await sleep(250); }
	say(mtu === "1380", name, mtu);
	vm.stop();
});
await test("a snapshot with no copy of the memory comes back from parts", async (name) => {
	const vm = await boot(sdk), stored = new Map(), page = 4096;
	await sh(vm, "echo before >/tmp/x; (i=0; while :; do i=$((i + 1)); echo $i >/tmp/n; sleep 0.1; done) >/dev/null 2>&1 &");
	await sleep(500);
	let snap, own = false;
	await vm.snapshot({ inPlace: true, commit: async (s) => {
		own = s.memory.buffer === vm.kernel.memory.buffer;
		for (let i = 0; i < s.memory.length / page; i++)
			if (!(s.freeMap && s.freeMap[i >> 3] >> (i & 7) & 1)) stored.set(i, s.memory.slice(i * page, (i + 1) * page));
		snap = { ...s, memory: new Uint8Array(0), freeMap: undefined, memoryBytes: s.memory.length };
	} });
	await vm.exited;
	snap.load = (dst, usedEnd) => { dst.fill(0, 0, usedEnd); for (const [i, b] of stored) dst.set(b, i * page); };
	const back = await boot(sdk, { restore: snap });
	const n = Number(await sh(back, "cat /tmp/n"));
	await sleep(1000);
	const later = Number(await sh(back, "cat /tmp/n")), text = await sh(back, "cat /tmp/x");
	say(own && text === "before" && later > n, name, `own memory ${own}, ${text}, ${n} then ${later}, ${stored.size} pages`);
	back.stop();
});
await test("a hold tells of an event, and continue-still hides the wait from the guest", async (name) => {
	const vm = await boot(sdk), up = async () => Number((await sh(vm, "cut -d' ' -f1 /proc/uptime")));
	const before = await up(), at = performance.now();
	let told = 0;
	await vm.snapshot({ commit: async () => {}, hold: async () => {
		vm.kernel.onHeldIrq = () => { told++; };
		await sleep(3000);
		vm.write("\n");
		await sleep(100);
		vm.kernel.onHeldIrq = undefined;
		return "continue-still";
	} });
	const after = await up(), real = (performance.now() - at) / 1000;
	say(told > 0 && real > 3 && after - before < real - 2.5, name, `${told} events; ${(after - before).toFixed(1)} s in the guest, ${real.toFixed(1)} s on the host`);
	vm.stop();
});
const vm = await boot(sdk, { display: { width: 640, height: 480, dpi: 96 } });
const put = async () => { const b = readFileSync(input).toString("base64"); for (let i = 0; i < b.length; i += 60000) await sh(vm, `echo ${b.slice(i, i + 60000)} >>/tmp/i64`); await sh(vm, "base64 -d /tmp/i64 >/tmp/input && chmod 755 /tmp/input"); };
await test("a quarter of a click of the wheel reaches a program, and four give a click", async (name) => {
	await put();
	const done = vm.exec("/tmp/input", ["wheel"], { timeout: 60000 });
	for (let i = 0; i < 100 && !vm.kernel.evdev.tabletOpen; i++) await sleep(100);
	for (let i = 0; i < 4; i++) vm.kernel.evdev.tabletScroll(30, 0);
	vm.kernel.evdev.tabletScroll(0, -120);
	const lines = (await done).stdout.trim().split("\n").slice(1).join(", ");
	// EV_REL 2: REL_WHEEL_HI_RES 11, REL_WHEEL 8, REL_HWHEEL_HI_RES 12, REL_HWHEEL 6.
	say(lines === "2 11 30, 2 11 30, 2 11 30, 2 11 30, 2 8 1, 2 12 -120, 2 6 -1", name, lines);
});
await test("a touch screen of uhid gives two fingers with their places", async (name) => {
	const r = await vm.exec("/tmp/input", ["touch"], { timeout: 60000 });
	const has = (line) => r.stdout.split("\n").includes(line);
	// EV_ABS 3: ABS_MT_SLOT 47, ABS_MT_POSITION_X 53, ABS_MT_POSITION_Y 54.
	say(r.exitCode === 0 && ["3 53 1000", "3 54 2000", "3 47 1", "3 53 3000", "3 54 500"].every(has), name, `exit ${r.exitCode}: ${r.stdout}${r.stderr}`);
});
vm.stop();
console.log(bad ? `sdk: ${bad} failed` : "sdk: pass");
process.exit(bad ? 1 : 0);
