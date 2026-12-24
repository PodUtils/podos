#!/usr/bin/env node
// SPDX-License-Identifier: 0BSD
// The test of patches/linux/0007 with kills at random times: on an overlay with
// ext4 as the upper layer, a program replaces files of the lower layer by a
// write and a rename with no fsync, while another one syncs a file of its own.
// After a kill each file must have all of its old or all of its new text.
//
//   kernels/unkernel/smoke/overlay-crash.mjs SRC BUNDLE IMAGE.erofs [ROUNDS [SEED]]
//
// SRC is the upstream checkout (its js/ is the SDK), IMAGE any erofs image of a
// system with /etc and /usr/lib. Default: 20 rounds. It prints one line for
// each fault. Exit codes: 0 no fault, 1 a fault, 64 usage.
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { pathToFileURL } from "node:url";

const [src, bundle, image, rounds = "20", seed = "1"] = process.argv.slice(2);
if (!image) { console.error("usage: overlay-crash.mjs SRC BUNDLE IMAGE.erofs [ROUNDS [SEED]]"); process.exit(64); }
const sdk = await import(pathToFileURL(path.resolve(src, "js/node.ts")).href);
const kernel = readFileSync(bundle), dir = mkdtempSync(path.join(process.env.TMPDIR ?? tmpdir(), "overlay-crash-")), disk = path.join(dir, "d.img");
await sdk.createImageFromKwsparse(disk, sdk.bundledBoot(await WebAssembly.compile(kernel)).datadisk);
let state = Number(seed);
const random = () => { state = (state * 1103515245 + 12345) % 2147483648; return state / 2147483648; };
const boot = () => sdk.createKernel({ worker: true, kernel, distro: { kind: "file", path: path.resolve(image), readOnly: true }, disks: [{ kind: "file", path: disk }],
	memoryMiB: 256, cmdline: "console=hvc0 rdinit=/init quiet kw.root=base", log: () => {}, onOutput: () => {} });
const run = async (vm, script) => {
	const r = await vm.exec("sh", ["-c", script], { timeout: 120000 });
	if (r.exitCode !== 0) throw new Error(`${script.slice(0, 80)}: exit ${r.exitCode} ${r.stderr}`);
	return r.stdout.trim();
};
const mount = (n) => `mkdir -p /l /m$$ /data/c/${n}/u /data/c/${n}/w; mountpoint -q /l || mount -t erofs -o ro /dev/wda /l; mount -t overlay overlay -o lowerdir=/l,upperdir=/data/c/${n}/u,workdir=/data/c/${n}/w,redirect_dir=off,index=off,xino=off,metacopy=off /m$$; cd /m$$`;
let vm = await boot(), faults = 0, replaced = 0;
// Small files, and some of a megabyte or more: more than one extent.
const files = (await run(vm, `${mount("list")}; { find etc -type f -size +0 | head -40; find usr/lib -type f -size +900k -size -4000k | head -8; } | while read -r f; do echo "$f $(stat -c %s "$f") $(cksum <"$f" | cut -d' ' -f1)"; done`)).split("\n").map((l) => l.split(" "));
for (let n = 1; n <= Number(rounds); n++) {
	const wait = Math.round(30 + random() * 1200);
	// The writers stay behind; the kill comes while they work.
	await run(vm, `${mount(n)}; (${files.map(([f]) => `{ cat ${f}; echo new-${n}; } >${f}.t; mv ${f}.t ${f}`).join("; sleep 0.01; ")}) >/dev/null 2>&1 &
		(while :; do dd if=/dev/zero of=/data/c/${n}/s bs=1 count=1 conv=fsync; sleep 0.05; done) >/dev/null 2>&1 & true`);
	await new Promise((r) => setTimeout(r, wait));
	vm.stop({ reason: "overlay-crash" });
	await vm.exited;
	vm = await boot();
	const seen = (await run(vm, `${mount(n)}; for f in ${files.map(([f]) => f).join(" ")}; do echo "$f $(stat -c %s $f 2>/dev/null) $(cksum <$f 2>/dev/null | cut -d' ' -f1) $(tail -n 1 $f 2>/dev/null | tr -cd 'a-z0-9-' | tail -c 12)"; done; cd /; umount /m$$; rm -rf /data/c/${n}`)).split("\n");
	for (const [i, line] of seen.entries()) {
		const [f, size, sum] = line.split(" "), [, oldSize, oldSum] = files[i], tail = `new-${n}\n`.length;
		if (sum === oldSum) continue;
		replaced++;
		if (Number(size) !== Number(oldSize) + tail || !line.endsWith(`new-${n}`)) { faults++; console.log(`round ${n}, kill after ${wait} ms: ${f} has ${size || "no"} bytes, not ${oldSize} or ${Number(oldSize) + tail}`); }
	}
}
vm.stop({ reason: "end" });
await vm.exited;
rmSync(dir, { recursive: true, force: true });
console.log(`overlay-crash: ${rounds} rounds, ${files.length} files, ${replaced} replaced before the kill, ${faults} faults`);
process.exit(faults ? 1 : 0);
