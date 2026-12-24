// SPDX-License-Identifier: 0BSD
// Run one feature and account on a clean machine. See docs/bunix-containers.md.
import { createHash } from "node:crypto";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { Machine } from "../../lib/machine.mjs";
import { PACKAGES } from "../debian/11-containers.mjs";
import { powerOff, workload } from "./workload.mjs";

const [src, bundle, image, packagesDisk, feature, account, runtime = "node"] = process.argv.slice(2);
if (!["containers", "docker"].includes(feature) || !["root", "user"].includes(account) || !["node", "chromium"].includes(runtime)) {
	console.error("usage: run.mjs SRC BUNDLE IMAGE.erofs PACKAGES.ext4 containers|docker root|user [node|chromium]");
	process.exit(64);
}
const machine = JSON.parse(readFileSync(image.replace(/\.erofs$/, ".json"), "utf8"));
const system = machine.root.name;
if (!["debian", "ubuntu"].includes(system)) throw new Error("the package disk must match a Debian or Ubuntu image");
const cfg = {
	src: path.resolve(src), bundle: path.resolve(bundle), image: path.resolve(image), packages: path.resolve(packagesDisk),
	machine, cmdline: machine.cmdline, mem: 1024, cpus: 1, workdir: mkdtempSync(path.join(tmpdir(), "row7-")),
	imageSha256: createHash("sha256").update(readFileSync(image)).digest("hex"),
};
const dir = fileURLToPath(new URL(`../../../../systems/features/${feature}/`, import.meta.url));
const disk = "row7";
let host;
try {
	host = await (await import(`../../lib/${runtime}.mjs`))[`${runtime}Host`](cfg);
	host.machine = machine;
	const m = await Machine.start(host, { disk, packages: true });
	await m.mustOp("ready");
	const catalog = JSON.parse(readFileSync(path.join(dir, "../..", system, "features.json"), "utf8"));
	const pkgs = catalog[feature].packages;
	await m.must("test ! -e /usr/sbin/policy-rc.d && printf '#!/bin/sh\\nexit 101\\n' >/usr/sbin/policy-rc.d && chmod 755 /usr/sbin/policy-rc.d");
	await m.must(`set -e; ${PACKAGES}${pkgs.join(" ")}`, { timeout: 900000 });
	await m.must("rm /usr/sbin/policy-rc.d");
	async function install(file, dest) {
		const data = readFileSync(path.join(dir, file)).toString("base64");
		await m.must(`mkdir -p ${path.posix.dirname(dest)} && echo ${data} | base64 -d >${dest}`);
	}
	if (feature === "docker") {
		const unit = "/usr/lib/systemd/user/docker.service";
		await install("files" + unit, unit);
	}
	await install("hook.sh", "/tmp/feature-hook");
	await m.must(`SYSTEM=${system} bash /tmp/feature-hook /`);
	await powerOff(m);
	const cold = await m.again();
	await cold.mustOp("ready");
	await cold.must("! pgrep -x dockerd && ! pgrep -x containerd && ! pgrep -x podman");
	const pass = (what) => console.log(`pass  ${feature} ${account}  ${what}`);
	pass("no engine process after cold boot");
	await workload({ m: cold, feature, user: account === "user", disk, pass });
} finally {
	if (host) await host.close();
	rmSync(cfg.workdir, { recursive: true, force: true });
}
process.exit(0);
