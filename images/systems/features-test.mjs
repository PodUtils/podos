#!/usr/bin/env node
// SPDX-License-Identifier: 0BSD
// Test one selection of features (README.md, "Features") on a machine that
// really runs: the packages are whole, the programs work, and the package
// manager can remove, install and upgrade over the layers, also when a kill
// cuts the upgrade.
//
//   images/systems/features-test.mjs SRC BUNDLE IMAGE.erofs SELECTION.json [--checks-only]
//
// SRC is the upstream checkout (its js/ is the SDK). The layers lie beside
// SELECTION.json. It needs the internet, and works for Debian and Ubuntu.
// LONG=1 prints the output of each test. Exit codes: 0 all pass, 1 a test
// failed, 64 usage.
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";

const [src, bundle, image, selection, mode] = process.argv.slice(2);
if (!selection || (mode && mode !== "--checks-only")) {
	console.error("usage: features-test.mjs SRC BUNDLE IMAGE.erofs SELECTION.json");
	process.exit(64);
}
const sdk = await import(resolve(src, "js/node.ts")), read = (f) => JSON.parse(readFileSync(f, "utf8"));
const sel = read(selection), m = read(image.replace(/erofs$/, "json")), has = (f) => sel.features.includes(f);
const bytes = readFileSync(bundle), dir = mkdtempSync(join(tmpdir(), "features-")), disk = join(dir, "disk.img"), ro = (path) => ({ kind: "file", path, readOnly: true });
await sdk.createImageFromKwsparse(disk, sdk.bundledBoot(await WebAssembly.compile(bytes)).datadisk);
let failed = 0;
const say = (ok, name, detail = "") => { if (!ok) failed++; console.log(`${ok ? "pass" : "FAIL"}  ${name}${ok && !process.env.LONG ? "" : `: ${String(detail).slice(0, 1200)}`}`); };
async function start() {
	const dec = new TextDecoder(), t0 = performance.now(); let text = "";
	const vm = await sdk.createKernel({ worker: true, kernel: bytes, ...(has("desktop") ? { gpu: true, display: { width: 1280, height: 720, dpi: 96 } } : {}), distro: ro(image), disks: [{ kind: "file", path: disk }, ...sel.layers.map((x) => ro(join(dirname(selection), `${x.name}.erofs`)))], memoryMiB: Number(process.env.MEM ?? 768),
		net: { kind: "net", backend: { kind: "direct" } }, cmdline: m.cmdline, consoleSize: { cols: 120, rows: 40 }, log: () => {},
		onOutput: (b) => { const s = dec.decode(b, { stream: true }); text += s; if (s.includes("\x1b[6n")) vm.write("\x1b[40;120R"); } });
	const sh = async (c, o = {}) => { for (const end = Date.now() + 120000; ;) { const r = await vm.exec("/bin/sh", ["-c", c], { user: o.user ?? "root", timeout: o.timeout ?? 900000 }).catch((e) => ({ err: e })); if (!r.err) return { ok: r.exitCode === 0, out: r.stdout.trim(), err: r.stderr.trim() }; if (Date.now() > end) throw new Error(`no answer: ${r.err}\n${text.slice(-2000)}`); } };
	const ready = JSON.parse((await sh(`${m.agent.path} ready`)).out.split("\n").at(-1));
	return { vm, sh, ready, ms: Math.round(performance.now() - t0), async stop() { await sh(`${m.agent.path} stop`); if (!(await Promise.race([vm.exited, new Promise((r) => setTimeout(r, 40000, null))]))) { say(false, "the machine ends"); vm.stop({ reason: "late" }); } }, async kill() { vm.stop({ reason: "test: kill" }); await vm.exited; } };
}
const ok = async (g, name, script, want, o) => { const r = await g.sh(script, o); say(want === undefined ? r.ok : want instanceof RegExp ? want.test(r.out) : r.out === want, name, `${r.out}\n${r.err}`); return r; };
const apt = "DEBIAN_FRONTEND=noninteractive apt-get -y -q";
let g = await start();
say(g.ready.ok && g.ready.state === "running", `ready with ${sel.layers.length} layers, ${g.ms} ms`, JSON.stringify(g.ready));
console.log("info  " + (await g.sh("sed -n s/^image=//p /run/kw-base; free -m | sed -n 2p")).out.replace("\n", "; "));
if (mode === "--checks-only") {
	const catalog = read(new URL(`./${sel.system}/features.json`, import.meta.url));
	const quote = (word) => "'" + word.replaceAll("'", "'\\''") + "'";
	try {
		for (const name of sel.features) {
			const command = catalog[name]?.check;
			if (!Array.isArray(command) || !command.length) throw new Error(`no check for ${name}`);
			const result = await g.sh(`${m.agent.path} try ${command.map(quote).join(" ")}`);
			say(result.ok && JSON.parse(result.out.split("\n").at(-1)).ok, name, result.err);
		}
		const manual = await g.sh(`${m.agent.path} manual`);
		const inventory = JSON.parse(manual.out.split("\n").at(-1));
		say(manual.ok && inventory.ok && inventory.packages?.length === 0, "fresh selection has no user packages", manual.out);
	} finally {
		await g.kill();
		rmSync(dir, { recursive: true, force: true });
	}
	console.log(failed ? `${failed} FAILED` : "all pass");
	process.exit(failed ? 1 : 0);
}
await ok(g, "dpkg --audit says nothing", "dpkg --audit", "");
await ok(g, "each file of each package is as the package says", "dpkg --verify | grep -v ' c /'", "");
await ok(g, "apt-get check", "apt-get check");
await ok(g, "the users of the packages are there", "pwck -r >/dev/null; grpck -r >/dev/null; for u in $(dpkg-query -W -f '${Conffiles}' >/dev/null; stat -c %U $(find /var /etc /usr -xdev -maxdepth 3 -type d) | sort -u); do getent passwd $u >/dev/null || echo $u; done", "");
if (has("code")) {
	await ok(g, "C and C++ compile and run", "cd /tmp && printf '#include <stdio.h>\\nint main(void){puts(\"c ok\");}\\n' >a.c && gcc -O2 -o a a.c && ./a && printf '#include <iostream>\\nint main(){std::cout<<\"c++ ok\\\\n\";}\\n' >b.cc && g++ -o b b.cc && ./b && make --version >/dev/null && gdb -batch -ex 'print 6*7' ./a", /c ok\nc\+\+ ok\n.*42/s, { user: m.user.name });
}
if (has("desktop")) {
	await ok(g, "fontconfig finds a font and makes no cache again", "fc-match sans; FC_DEBUG=128 fc-match serif 2>&1 | grep -ci 'scanning dir /usr/share/fonts'", /DejaVu[^]*\n0$/, { user: m.user.name });
	await ok(g, "schemas, MIME types, icons and pixbuf loaders have their caches", "gsettings list-schemas | grep -q org.gtk.Settings && file -i /etc/passwd >/dev/null && xdg-mime query filetype /etc/passwd && for f in /usr/share/icons/Adwaita/icon-theme.cache /usr/share/mime/mime.cache /var/lib/podos/web-menu; do test -s $f || exit 1; done", /text\/plain/, { user: m.user.name });
	await ok(g, "the X server and the window manager load all their libraries", "for f in /usr/lib/xorg/Xorg /usr/bin/icewm /usr/bin/pcmanfm /usr/bin/lxterminal /usr/bin/l3afpad; do ldd $f | grep 'not found' && exit 1; done; icewm --version", /icewm/i);
}
// A package of a layer goes and comes back, and another one comes from the archive.
const victim = has("code") ? "gdb" : "l3afpad", bin = `/usr/bin/${victim}`;
await ok(g, `apt removes ${victim} of a layer`, `${apt} remove ${victim} >/dev/null 2>&1; test ! -e ${bin}; dpkg-query -W -f '\${db:Status-Status}' ${victim}`, /^(config-files|)$/);
await g.stop();
g = await start();
await ok(g, `after a power off: ${victim} is still gone, the packages are whole`, `test ! -e ${bin} && dpkg --audit`, "");
await ok(g, "apt update", `${apt} update 2>&1 | tail -3`);
await ok(g, `apt installs ${victim} again`, `${apt} install ${victim} >/tmp/i 2>&1; tail -3 /tmp/i; test -x ${bin}`);
// An upgrade of everything over the layers, cut by a kill, then finished.
const up = g.sh(`${apt} full-upgrade >/tmp/u 2>&1; echo done`).catch(() => null);
const n = (await g.sh("apt-get -s full-upgrade 2>/dev/null | grep -c ^Inst")).out;
for (let i = 0; i < 600; i++) { const r = await g.sh("grep -c '^Unpacking' /tmp/u"); if (Number(r.out) >= 3 || (await g.sh("pgrep apt-get")).out === "") break; await new Promise((r) => setTimeout(r, 1000)); }
const at = (await g.sh("sync; tail -1 /tmp/u")).out;
await g.kill(); await up;
console.log(`info  the upgrade had ${n} packages; the kill came at: ${at}`);
g = await start();
say(g.ready.ok, "the machine starts after a kill in the middle of an upgrade", JSON.stringify(g.ready));
// The system repairs it by itself (guest-repair.timer). A package whose files dpkg was replacing just
// then needs a new unpacking: `dpkg --configure -a` and `apt-get -f install` alone end with a fault there.
await ok(g, "the machine repairs by itself what the kill cut", `for i in $(seq 900); do
	[ "$(systemctl show -P ConditionTimestampMonotonic guest-repair.service)" = 0 ] || [ "$(systemctl show -P ActiveState guest-repair.service)" = activating ] || break
	sleep 1
done; dpkg --audit; ls /var/lib/dpkg/updates; dpkg-query -W -f '\${db:Status-Eflag} \${db:Status-Status} \${Package}\n' | grep -v '^ok installed\|^ok config-files'; systemctl show -P Result guest-repair.service | grep -vx success && journalctl -u guest-repair -n 20 --no-pager; true`, "");
await ok(g, "full-upgrade ends well", `${apt} full-upgrade >/tmp/u 2>&1; r=$?; tail -3 /tmp/u; exit $r`);
await ok(g, "after the upgrade: no word from dpkg --audit, apt-get check good", "dpkg --audit; apt-get check >/dev/null && echo good", "good");
await ok(g, "after the upgrade: each file is as its package says", "dpkg --verify | grep -v ' c /'", "");
console.log("info  " + (await g.sh("du -sm /data/distros/*/upper | cut -f1")).out + " MiB of changes on the disk");
await g.stop();
rmSync(dir, { recursive: true, force: true });
console.log(failed ? `${failed} FAILED` : "all pass");
process.exit(failed ? 1 : 0);
