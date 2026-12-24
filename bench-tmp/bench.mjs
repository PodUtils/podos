// Temporary: compare the cache settings of kwemu under a build load.
// bench.mjs prepare OLDSRC OLDBUNDLE IMAGE DISK | run DISK IMAGE ROUND OUT ARM=SRC,BUNDLE,OPTION...
import { execFileSync } from "node:child_process";
import { appendFileSync, readFileSync, rmSync } from "node:fs";
import { resolve } from "node:path";
import { pathToFileURL } from "node:url";
const [mode, ...a] = process.argv.slice(2);
const load = (src) => import(pathToFileURL(resolve(src, "js/node.ts")).href);
async function boot(src, bundle, image, disk, option) {
	const sdk = await load(src), bytes = readFileSync(bundle);
	let text = "";
	const vm = await sdk.createKernel({ worker: true, kernel: bytes, distro: { kind: "file", path: resolve(image), readOnly: true }, disks: [{ kind: "file", path: resolve(disk) }],
		memoryMiB: 1024, cpus: 1, net: { kind: "net", backend: { kind: "direct" } }, cmdline: `console=hvc0 rdinit=/init quiet${option ? ` ${option}` : ""}`, log: () => {}, onOutput: (b) => { text += new TextDecoder().decode(b); } });
	const sh = async (s, timeout = 5400000) => { const r = await vm.exec("sh", ["-c", s], { user: "root", timeout }); if (r.exitCode !== 0) throw new Error(`exit ${r.exitCode}: ${s.slice(0, 100)}\n${(r.stdout + r.stderr).slice(-1500)}`); return r.stdout.trim(); };
	for (const end = Date.now() + 240000; ;) { try { await sh("true", 10000); break; } catch (e) { if (Date.now() > end) throw new Error(`${e}\n${text.slice(-2000)}`); } }
	return { vm, sh };
}
if (mode === "prepare") {
	const [src, bundle, image, disk] = a, sdk = await load(src);
	await sdk.createImageFromKwsparse(disk, sdk.bundledBoot(await WebAssembly.compile(readFileSync(bundle))).datadisk);
	const { vm, sh } = await boot(src, bundle, image, disk, "");
	console.log(await sh("export DEBIAN_FRONTEND=noninteractive; (apt-get -q update && apt-get -q -y --no-install-recommends install gcc libc6-dev make curl ca-certificates xz-utils) 2>&1 | tail -3; gcc --version | head -1; cat /etc/debian_version"));
	console.log(await sh("cd /root && curl -fsSL -o xz.tar.gz https://github.com/tukaani-project/xz/releases/download/v5.8.4/xz-5.8.4.tar.gz && sha256sum xz.tar.gz && tar xzf xz.tar.gz && ls; sync"));
	await sh("sync; sleep 3; sync");
	vm.stop({ reason: "prepared" }); await vm.exited;
} else {
	const [disk, image, round, out, ...arms] = a, list = arms.map((x) => { const [name, rest] = x.split("="); const [src, bundle, ...o] = rest.split(","); return { name, src, bundle, option: o.join(",").replace(":", "=") }; });
	const n = Number(round) % list.length, order = [...list.slice(n), ...list.slice(0, n)];
	for (const arm of order) {
		execFileSync("cp", ["--sparse=always", disk, "run.img"]);
		const { vm, sh } = await boot(arm.src, arm.bundle, image, "run.img", arm.option), row = { round, arm: arm.name };
		row.cmdline = await sh("cat /proc/cmdline"); row.release = await sh("uname -r");
		row.cache = await sh("grep -i 'kw cache' /proc/cpuinfo; dmesg | grep -i 'kw.cache\\|kwemu: caches' || true");
		row.avail = await sh("awk '/MemAvailable/ {print $2}' /proc/meminfo");
		const time = async (name, s) => { const t = performance.now(); await sh(s); row[name] = Math.round((performance.now() - t) / 10) / 100; };
		await time("fork_200_sh", "i=0; while [ $i -lt 200 ]; do sh -c 'exit 0'; i=$((i+1)); done");
		await time("fork_200_ls", "i=0; while [ $i -lt 200 ]; do ls / >/dev/null; i=$((i+1)); done");
		await time("gcc_10_empty", "cd /tmp && : >e.c && i=0; while [ $i -lt 10 ]; do gcc -c e.c; i=$((i+1)); done");
		await time("xz_configure", "cd /root/xz-5.8.4 && ./configure --disable-nls --disable-shared >/tmp/c.log 2>&1");
		await time("xz_make", "cd /root/xz-5.8.4 && make >/tmp/m.log 2>&1");
		row.cache_end = await sh("grep -i 'kw cache' /proc/cpuinfo || true");
		row.avail_end = await sh("awk '/MemAvailable/ {print $2}' /proc/meminfo"); row.rss = Math.round(process.memoryUsage().rss / 1048576);
		console.log(JSON.stringify(row)); appendFileSync(out, `${JSON.stringify(row)}\n`);
		vm.stop({ reason: "done" }); await vm.exited; rmSync("run.img");
	}
}
process.exit(0);
