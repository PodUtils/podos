#!/usr/bin/env node
// SPDX-License-Identifier: 0BSD
// The table test of fit.mjs with small files that it makes itself: a set that
// fits passes, and each set with one wrong part fails with a line that names it.
// Exit codes: 0 pass, 1 a case failed.
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { restoreAbi, sdkState } from "./restore-abi.mjs";

const fit = path.join(path.dirname(fileURLToPath(import.meta.url)), "fit.mjs");
const sha = (b) => createHash("sha256").update(b).digest("hex");
const text = (s) => [s.length, ...Buffer.from(s)];
/** An empty module with the section unkernel.hostabi. */
const bundle = (abi, more = "") => {
	const body = [...text("unkernel.hostabi"), ...Buffer.from(abi)], tail = [...text("t"), ...Buffer.from(more)];
	return Buffer.from([0, 97, 115, 109, 1, 0, 0, 0, ...(abi ? [0, body.length, ...body] : []), 0, tail.length, ...tail]);
};
const sdk = (dir, abi, field = "a") => {
	mkdirSync(path.join(dir, "js/core"), { recursive: true });
	writeFileSync(path.join(dir, "js/core/host-abi.ts"), `export const HOST_ABI = ${abi};\n`);
	writeFileSync(path.join(dir, "js/core/s.ts"), Array.from({ length: 10 }, (_, i) => `export interface N${i}Snapshot {\n\t${field}: number;\n}\n`).join(""));
};
const CASES = [
	["a set that fits", {}, null],
	["a kernel for another SDK", { bundleAbi: "2" }, /unkernel\.wasm needs the host ABI 2, and the SDK has 1/],
	["a kernel from before the number", { bundleAbi: "" }, /needs the host ABI of an older SDK/],
	["a description of another kernel", { artifactAbi: 2 }, /unkernel-artifact\.json names 2/],
	["a bundle that is not the described one", { swapped: true }, /is not the file of unkernel-artifact\.json/],
	["a snapshot of another kernel", { goldenKernel: "0".repeat(64) }, /snapshot of another kernel/],
	["a snapshot of the other memory width", { bits: 64 }, /memory with 64 bits/],
	["a snapshot of another image", { goldenImage: "1".repeat(64) }, /snapshot of another image/],
	["an SDK that stores another state", { field: "b" }, /was made with another SDK/],
	["a snapshot with no file", { noFile: true }, /there is no g\.snap\.gz/],
];
let bad = 0;
for (const [name, o, wrong] of CASES) {
	const d = mkdtempSync(path.join(tmpdir(), "fit-"));
	sdk(path.join(d, "made"), 1);
	sdk(path.join(d, "sdk"), 1, o.field);
	const b = bundle(o.bundleAbi ?? "1"), kernel = o.goldenKernel ?? sha(b), image = sha("image");
	writeFileSync(path.join(d, "unkernel.wasm"), o.swapped ? bundle("1", "other") : b);
	const put = (f, x) => writeFileSync(path.join(d, f), JSON.stringify(x));
	put("unkernel-artifact.json", { host_abi: o.artifactAbi ?? 1, variants: [{ asset: "unkernel.wasm", sha256: sha(b), address_bits: 32 }] });
	put("image.json", { root: { sha256: image } });
	const state = await sdkState(path.join(d, "made")), devices = ["net"];
	put("g.json", { snapshot: "g.snap.gz", disk: "g.disk.gz", kernel: { sha256: kernel, address_bits: o.bits ?? 32 }, image: { sha256: o.goldenImage ?? image }, sdk_state: state, devices, restore_abi: await restoreAbi({ kernel, sdkState: state, devices }) });
	for (const f of ["g.snap.gz", "g.disk.gz"]) if (!o.noFile) writeFileSync(path.join(d, f), "");
	const r = spawnSync(process.execPath, [fit, "--sdk", path.join(d, "sdk"), "--artifact", path.join(d, "unkernel-artifact.json"), "--image", path.join(d, "image.json"), path.join(d, "g.json")], { encoding: "utf8" });
	const ok = wrong ? r.status === 1 && wrong.test(r.stderr) : r.status === 0;
	if (!ok) bad++;
	console.log(`fit-test: ${name}: ${ok ? "pass" : `fail: exit ${r.status}: ${r.stdout}${r.stderr}`}`);
	rmSync(d, { recursive: true, force: true });
}
process.exit(bad ? 1 : 0);
