#!/usr/bin/env node
// SPDX-License-Identifier: 0BSD
// Make the golden snapshot of the web system: boot the image on a new disk,
// wait for the state "running", remove the identity of the machine
// (guest template), and store the machine and its disk.
//
//   images/web/golden.mjs --src DIR --bundle FILE --image FILE --out DIR
//       [--name NAME] [--cmdline FILE] [--mem MiB] [--cpus N] [--shm] [--usb] [--no-net]
//
// SRC is the upstream checkout of kernels/unkernel/build.sh source (its js/
// is the SDK), the image is web-arm64.kwroot.erofs, with its descriptor
// web-arm64.kwroot.json beside it. It writes NAME.snap.gz (the snapshot of the SDK, gzip),
// NAME.disk.gz (the disk as a kwsparse image, gzip) and NAME.json: what the
// snapshot belongs to. NAME is "golden". A page can restore it only with the
// same bundle, image (by its SHA-256), memory, CPUs and devices: run this once
// for each set of them, with another NAME, and let the page pick by NAME.json.
// The disk of the page is another store than the file that this uses: after
// the import of NAME.disk.gz, bind the decoded snapshot to that disk
// (images/web/system/lib/golden.mjs). restore_abi of NAME.json is the id of
// restore-abi.mjs.
// Exit codes: 0 done, 1 the machine did not reach "running", 64 usage.
import { createHash } from "node:crypto";
import { execFileSync } from "node:child_process";
import { mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { pathToFileURL } from "node:url";
import { gzipSync } from "node:zlib";
import { deviceSet, restoreAbi, sdkState } from "./restore-abi.mjs";

const opt = { mem: "512", cpus: "1", net: true, name: "golden" };
const args = process.argv.slice(2);
while (args.length) {
	const a = args.shift().replace(/^--/, "");
	if (a === "shm" || a === "usb") opt[a] = true;
	else if (a === "no-net") opt.net = false;
	else opt[a] = args.shift();
}
if (!opt.src || !opt.bundle || !opt.image || !opt.out) {
	console.error("usage: golden.mjs --src DIR --bundle FILE --image FILE --out DIR [--name NAME] [--cmdline FILE] [--mem MiB] [--cpus N] [--shm] [--usb] [--no-net]");
	process.exit(64);
}
const machine = JSON.parse(readFileSync(opt.image.replace(/\.erofs$/, ".json"), "utf8"));
const sdk = await import(pathToFileURL(path.resolve(opt.src, "js/node.ts")).href);
const bundle = readFileSync(opt.bundle);
const sha256 = (b) => createHash("sha256").update(b).digest("hex");
const image = { sha256: sha256(readFileSync(opt.image)), id: machine.root.id };
if (image.sha256 !== machine.root.sha256) throw new Error(`${opt.image} is not the image of its descriptor`);
const dir = mkdtempSync(path.join(process.env.TMPDIR ?? tmpdir(), "web-golden-"));
const disk = path.join(dir, "golden.img");
await sdk.createImageFromKwsparse(disk, sdk.bundledBoot(await WebAssembly.compile(bundle)).datadisk);
const cmdline = opt.cmdline ? readFileSync(opt.cmdline, "utf8").trim() : machine.cmdline;
let text = "";
const vm = await sdk.createKernel({
	worker: true, kernel: bundle, distro: { kind: "file", path: path.resolve(opt.image), readOnly: true, sha256: image.sha256 },
	disks: [{ kind: "file", path: disk }], memoryMiB: Number(opt.mem), cpus: Number(opt.cpus), cmdline,
	net: opt.net ? { kind: "net", backend: { kind: "direct" } } : undefined, shm: opt.shm, usb: opt.usb, consoleSize: { cols: 120, rows: 40 },
	log: () => {}, onOutput: (b) => { text += new TextDecoder().decode(b); },
});
const run = (cmd, a, timeout = 120000) => vm.exec(cmd, a, { user: "root", timeout });
let state = "";
for (const end = Date.now() + 300000; Date.now() < end && !state;)
	state = (await run("systemctl", ["is-system-running", "--wait"]).catch(() => null))?.stdout.trim() ?? "";
if (state !== "running") {
	console.error(`golden: the state is "${state}"; the end of the console:\n${text.slice(-1500)}`);
	process.exit(1);
}
const strip = await run(machine.agent.path, ["--limit", String(machine.agent.limits.template), "template"], (machine.agent.limits.template + 60) * 1000);
if (strip.exitCode !== 0) {
	console.error(`golden: guest template: exit ${strip.exitCode}\n${strip.stdout}${strip.stderr}`);
	process.exit(1);
}
// Each copy would have what is left here. Ask again, whatever `template` said.
const blank = await run(path.posix.join(path.posix.dirname(machine.agent.path), "guest-identity"), ["blank"]);
if (blank.exitCode !== 0 || !/"op":"template","ok":true/.test(strip.stdout)) {
	console.error(`golden: the machine is no template: ${blank.stderr}${strip.stdout}`);
	process.exit(1);
}
const snap = await vm.snapshot({ stop: true });
await vm.exited;
mkdirSync(opt.out, { recursive: true });
// The roles, and no path of the build host: a restore compares the identities
// only.
snap.disks = snap.disks.map((d) => ({ ...d, name: d.identity.startsWith("distro ") ? "base" : "changes" }));
const raw = sdk.encodeSnapshot(snap);
// A reader starts at NAME.json. It goes first and comes back last, so that a
// build that ends in between leaves no old description of new files.
rmSync(path.join(opt.out, `${opt.name}.json`), { force: true });
writeFileSync(path.join(opt.out, `${opt.name}.snap.gz`), gzipSync(raw, { level: 9 }));
const sparse = path.join(opt.out, `${opt.name}.disk.kwsparse.gz`);
execFileSync(process.execPath, [path.resolve(opt.src, "kernel/tools/kwsparse.mjs"), "encode", disk, "-o", sparse], { stdio: "ignore" });
renameSync(sparse, path.join(opt.out, `${opt.name}.disk.gz`));
const devices = deviceSet(snap), sdkId = await sdkState(opt.src), kernel = sha256(bundle);
const about = path.join(opt.out, `${opt.name}.json`);
writeFileSync(`${about}.new`, `${JSON.stringify({
	schema: "podos-golden-1", snapshot: `${opt.name}.snap.gz`, disk: `${opt.name}.disk.gz`,
	restore_abi: await restoreAbi({ kernel, sdkState: sdkId, devices }), sdk_state: sdkId,
	kernel: { sha256: kernel, fingerprint: snap.fingerprint, address_bits: snap.memory64 ? 64 : 32 }, image, cmdline,
	memoryMiB: Number(opt.mem), cpus: Number(opt.cpus), devices, disks: snap.disks, encodedBytes: raw.length,
}, null, 1)}\n`);
renameSync(`${about}.new`, about);
rmSync(dir, { recursive: true, force: true });
console.log(`golden: ${(raw.length / 1048576).toFixed(1)} MiB encoded, in ${opt.out}`);
process.exit(0);
