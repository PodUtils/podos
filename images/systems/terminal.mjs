#!/usr/bin/env node
// SPDX-License-Identifier: 0BSD
// Record the terminal of a new user: the login, the name of the system, a list
// of files, and one installation with the package manager. All of it is typed
// at the console of a machine that really runs.
//
//   images/systems/terminal.mjs SRC BUNDLE IMAGE.erofs OUT
//
// SRC is the upstream checkout (its js/ is the SDK). OUT.raw has the bytes as a
// terminal of 100x30 gets them, OUT.json the place of each command in them. It
// needs the internet. Exit codes: 0 done, 1 no prompt came back, 64 usage.
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";

const [src, bundle, image, out] = process.argv.slice(2);
if (!out) {
	console.error("usage: terminal.mjs SRC BUNDLE IMAGE.erofs OUT");
	process.exit(64);
}
const INSTALL = { debian: "sudo apt install -y tree", ubuntu: "sudo apt install -y tree", arch: "sudo pacman -Syu --noconfirm tree", alpine: "sudo apk add tree" };
const sdk = await import(pathToFileURL(resolve(src, "js/node.ts")).href), about = JSON.parse(readFileSync(image.replace(/erofs$/, "json"), "utf8")), system = about.root.name;
const bytes = readFileSync(bundle), dir = mkdtempSync(join(tmpdir(), "terminal-")), disk = join(dir, "disk.img");
await sdk.createImageFromKwsparse(disk, sdk.bundledBoot(await WebAssembly.compile(bytes)).datadisk);
const COLS = 100, ROWS = 30, chunks = [], dec = new TextDecoder();
let text = "", n = 0;
const vm = await sdk.createKernel({
	worker: true, kernel: bytes, distro: { kind: "file", path: image, readOnly: true }, disks: [{ kind: "file", path: disk }], memoryMiB: 512,
	net: { kind: "net", backend: { kind: "direct" } }, cmdline: about.cmdline, consoleSize: { cols: COLS, rows: ROWS }, log: () => {},
	onOutput: (b) => {
		chunks.push(Buffer.from(b));
		n += b.length;
		const s = dec.decode(b, { stream: true });
		text += s;
		// Answer as a terminal does where the cursor is. systemd sends it to the last
		// corner first, to learn the size, and then back to where it was.
		for (let at = -1; (at = s.indexOf("\x1b[6n", at + 1)) >= 0;) {
			const before = plain(text.slice(0, text.length - s.length + at)).split("\n"), corner = /\x1b\[\d{3,};\d{3,}H$/.test(s.slice(0, at));
			vm.write(corner ? `\x1b[${ROWS};${COLS}R` : `\x1b[${Math.min(ROWS, before.length)};${Math.min(COLS, before.at(-1).length + 1)}R`);
		}
	},
});
const plain = (t = text) => t.replace(/\x1bP[^\x1b]*\x1b\\|\x1b[78=>]|\x1b\[[0-9;?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(\x07|\x1b\\)|\x1b[()][A-Z0-9]|\r/g, ""), sleep = (ms) => new Promise((r) => setTimeout(r, ms));
async function prompt(what, ms) {
	for (const end = Date.now() + ms; ;) {
		const before = n;
		await sleep(700);
		if (before === n && /[$#] ?$/.test(plain())) return;
		if (Date.now() < end) continue;
		console.error(`terminal: no prompt after ${what}:\n${plain().slice(-1500)}`);
		process.exit(1);
	}
}
await prompt("the start", 240_000);
const marks = [];
for (const command of ["head -3 /etc/os-release", "ls /", INSTALL[system]].filter(Boolean)) {
	marks.push({ command, at: n });
	for (const c of command) {
		vm.write(c);
		await sleep(15);
	}
	vm.write("\r");
	await sleep(300);
	await prompt(command, 600_000);
}
writeFileSync(`${out}.raw`, Buffer.concat(chunks));
writeFileSync(`${out}.json`, `${JSON.stringify({ system, image: about.root.id, cols: COLS, rows: ROWS, bytes: n, marks }, null, 1)}\n`);
console.log(plain().slice(-2500));
vm.stop({ reason: "done" });
await Promise.race([vm.exited, sleep(5000)]);
rmSync(dir, { recursive: true, force: true });
process.exit(0);
