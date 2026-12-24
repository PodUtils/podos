// SPDX-License-Identifier: 0BSD
// Check 21: the volumes of a Linux that the user brings (`guest import`).
import { readFileSync } from "node:fs";
const env = readFileSync(new URL("../../../../systems/alpine/system.env", import.meta.url), "utf8");
const pin = (name) => env.match(new RegExp(`^${name}=(\\S+)`, "m"))[1];
export default {
	title: "import: a root tar becomes volumes, and a bad one a fault with a code",
	internet: true,
	async run({ t, cfg, host, Machine }) {
		t.ok("the descriptor names the operation", cfg.machine.agent.limits.import > 0);
		const m = await Machine.start(host, { disk: "import", memoryMiB: 1024 });
		await m.booted();
		await m.until("ip -4 route | grep -q '^default'", 60000);
		await m.must(`${cfg.machine.agent.path} install erofs-utils curl`, { timeout: 600000 });
		await m.must(`cd /root && curl -qfsSL --retry 5 -o alpine.tar.gz ${pin("ALPINE_ROOTFS_URL")} && echo "${pin("ALPINE_ROOTFS_SHA256")}  alpine.tar.gz" | sha256sum -c --quiet`, { timeout: 300000 });
		const make = async (source, input = "/dev/null") => {
			await m.sh(`${cfg.machine.agent.path} import ${source} <${input} >/root/out 2>/root/err`, { timeout: 600000 });
			return JSON.parse((await m.must("tail -n 1 /root/err")).split("\n").at(-1));
		};
		for (const [how, source, input] of [["a file", "/root/alpine.tar.gz"], ["the input", "-", "/root/alpine.tar.gz"]]) {
			const r = await make(source, input);
			t.ok(`${how}: the result names the system`, r.ok && r.id === "alpine" && r.arch === "arm64" && r.version === pin("ALPINE_VERSION"), JSON.stringify(r));
			// The frame: a decimal count, a newline, that many bytes; for each volume.
			const got = JSON.parse(await m.must(`python3 -I - <<'P'
import hashlib, json
rows = []
with open("/root/out", "rb") as f:
    while line := f.readline():
        data = f.read(int(line)); label = data[1024 + 64:1024 + 80].rstrip(b"\\0").decode()
        rows.append([len(data), hashlib.sha256(data).hexdigest(), label])
print(json.dumps(rows))
P`));
			t.ok(`${how}: each volume has the size and the SHA-256 of the result, and its label`, r.ok && JSON.stringify(got.map((x) => x.slice(0, 2))) === JSON.stringify(r.layers.map((x) => [x.bytes, x.sha256])) && got.map((x) => x[2]).join() === "kwroot,kwlayer-01,kwlayer-99", JSON.stringify(got));
		}
		// The top volume makes a machine of it: a guest program that needs no
		// systemd, and an init with one console and no program that is not there.
		const top = JSON.parse(await m.must(`python3 -I - <<'P'
import json, subprocess, tarfile
with open("/root/out", "rb") as f:
    while line := f.readline():
        data = f.read(int(line))
open("/root/top.erofs", "wb").write(data)
subprocess.run("mkdir -p /run/top && mount -o ro,loop /root/top.erofs /run/top", shell=True, check=True)
old = [l for l in tarfile.open("/root/alpine.tar.gz").extractfile("./etc/inittab").read().decode().splitlines() if l and l[0] != "#"]
new = [l for l in open("/run/top/etc/inittab").read().splitlines() if l and l[0] != "#"]
print(json.dumps(dict(old=old, new=new, guest=open("/run/top/usr/lib/podos/guest").readline().strip())))
P`));
		t.ok("an imported system gets the plain guest program", /busybox sh$/.test(top.guest), top.guest);
		const run = await m.sh("mkdir -p /run/kw-lower/bin; [ -x /run/kw-lower/bin/busybox ] && for o in ready checkpoint resume; do /run/top/usr/lib/podos/guest $o || exit 1; done; echo j | /run/top/usr/lib/podos/guest serve; umount /run/top");
		t.ok("its operations answer in the words of the contract", run.ok && run.out.split("\n").filter((l) => JSON.parse(l).ok).length === 3 && Array.isArray(JSON.parse(run.out.split("\n").at(-1)).jobs), run.out + run.err);
		t.ok("its init starts no login on a terminal that is not there", top.old.some((l) => /getty/.test(l)) && !top.new.some((l) => /getty/.test(l)), JSON.stringify(top));
		await m.must("cd /root && head -c 2000000 alpine.tar.gz >cut.tar.gz && head -c 100000 /dev/urandom >noise && mkdir -p x86/bin && cp /bin/true x86/bin/sh && printf '\\076' | dd of=x86/bin/sh bs=1 seek=18 conv=notrunc status=none && tar -C x86 -cf x86.tar .");
		for (const [file, code] of [["cut.tar.gz", "archive"], ["noise", "archive"], ["x86.tar", "architecture"], ["none", "source"]]) {
			const r = await make(`/root/${file}`);
			t.ok(`${file} gives the code ${code}, and no volume`, !r.ok && r.code === code && (await m.must("stat -c %s /root/out")) === "0", JSON.stringify(r));
		}
		t.ok("nothing of it stays on the disk", (await m.sh("ls -A /data/podos-import | grep -vx lock")).out === "", (await m.sh("ls -lA /data/podos-import")).out);
		await m.kill();
	},
};
