#!/usr/bin/env node
// SPDX-License-Identifier: 0BSD
// Do the parts of a release fit each other: the kernel bundles, the SDK, the
// image and the golden snapshots? A page that takes them together must start.
//
//   images/web/fit.mjs --sdk DIR --artifact unkernel-artifact.json --image KWROOT.json GOLDEN.json...
//
// DIR is the unpacked unkernel-sdk.tar.gz. The files that a JSON names lie
// beside it. It compares:
//   the kernel and the SDK     HOST_ABI (js/core/host-abi.ts) and the section of each bundle
//   the kernel and a snapshot  the SHA-256 of the bundle, and the width of its memory
//   the SDK and a snapshot     the id of the state that the SDK stores (restore-abi.mjs)
//   the image and a snapshot   the SHA-256 of the image
// One line for each fault. Exit codes: 0 they fit, 1 they do not, 64 usage.
import { createHash } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";
import { restoreAbi, sdkState } from "./restore-abi.mjs";

const opt = {}, golden = [], args = process.argv.slice(2);
while (args.length) {
	const a = args.shift();
	if (["--sdk", "--artifact", "--image"].includes(a)) opt[a.slice(2)] = args.shift();
	else if (a.startsWith("--")) golden.length = opt.sdk = 0;
	else golden.push(a);
}
if (!opt.sdk || !opt.artifact || !opt.image || !golden.length) {
	console.error("usage: fit.mjs --sdk DIR --artifact unkernel-artifact.json --image KWROOT.json GOLDEN.json...");
	process.exit(64);
}
const faults = [], json = (f) => JSON.parse(readFileSync(f, "utf8"));
const sha256 = (f) => createHash("sha256").update(readFileSync(f)).digest("hex");
/** HOST_ABI in a section of the bundle; undefined: a kernel from before the number. */
const bundleAbi = (f) => {
	const [section] = WebAssembly.Module.customSections(new WebAssembly.Module(readFileSync(f)), "unkernel.hostabi");
	return section && new TextDecoder().decode(section);
};
try {
	const artifact = json(opt.artifact), image = json(opt.image), dir = path.dirname(opt.artifact);
	const abi = /^export const HOST_ABI = (\d+);$/m.exec(readFileSync(path.join(opt.sdk, "js/core/host-abi.ts"), "utf8"))?.[1];
	if (!abi) faults.push("the SDK names no HOST_ABI");
	if (String(artifact.host_abi) !== abi) faults.push(`the SDK has the host ABI ${abi}, and unkernel-artifact.json names ${artifact.host_abi}`);
	const kernels = new Map();
	for (const v of artifact.variants) {
		const f = path.join(dir, v.asset), sum = sha256(f), has = bundleAbi(f);
		if (sum !== v.sha256) faults.push(`${v.asset} is not the file of unkernel-artifact.json`);
		if (has !== abi) faults.push(`${v.asset} needs the host ABI ${has ?? "of an older SDK"}, and the SDK has ${abi}`);
		kernels.set(sum, v);
	}
	const state = await sdkState(opt.sdk);
	for (const f of golden) {
		const g = json(f), name = path.basename(f), kernel = kernels.get(g.kernel.sha256);
		if (!kernel) faults.push(`${name} is a snapshot of another kernel`);
		else if (kernel.address_bits !== g.kernel.address_bits) faults.push(`${name} is of a memory with ${g.kernel.address_bits} bits, and ${kernel.asset} has ${kernel.address_bits}`);
		if (g.image.sha256 !== image.root.sha256) faults.push(`${name} is a snapshot of another image`);
		if (g.sdk_state !== state) faults.push(`${name} was made with another SDK: its state is ${g.sdk_state}, that of the SDK is ${state}`);
		if (g.restore_abi !== await restoreAbi({ kernel: g.kernel.sha256, sdkState: state, devices: g.devices })) faults.push(`${name}: a page with this SDK computes another restore ABI`);
		for (const part of [g.snapshot, g.disk]) if (!existsSync(path.join(path.dirname(f), part))) faults.push(`${name}: there is no ${part}`);
	}
} catch (e) {
	faults.push(String(e.message ?? e));
}
for (const f of faults) console.error(`fit: ${f}`);
if (!faults.length) console.log(`fit: the kernel, the SDK, the image and ${golden.length} golden snapshot(s) fit`);
process.exit(faults.length ? 1 : 0);
