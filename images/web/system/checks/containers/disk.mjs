// SPDX-License-Identifier: 0BSD
// Build the offline fixture disk from the package indexes in the guest image.
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { createReadStream, existsSync, linkSync, mkdirSync, mkdtempSync, openSync, closeSync, readFileSync, rmSync, statSync, truncateSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { Machine } from "../../lib/machine.mjs";
import { nodeHost } from "../../lib/node.mjs";

const [src, bundle, image, out] = process.argv.slice(2);
if (!out || existsSync(out)) {
	console.error("usage: disk.mjs SRC BUNDLE IMAGE.erofs NEW.ext4");
	process.exit(64);
}
const here = path.dirname(fileURLToPath(import.meta.url));
const dir = mkdtempSync(path.join(path.dirname(path.resolve(out)), ".row7-"));
const files = path.join(dir, "files");
mkdirSync(files);
let host;
try {
	const machine = JSON.parse(readFileSync(image.replace(/\.erofs$/, ".json"), "utf8"));
	const system = machine.root.name;
	if (!["debian", "ubuntu"].includes(system)) throw new Error("expected a Debian or Ubuntu image");
	const catalog = JSON.parse(readFileSync(path.join(here, "../../../../systems", system, "features.json"), "utf8"));
	host = await nodeHost({ src: path.resolve(src), bundle, image: path.resolve(image), imageSha256: machine.root.sha256,
		machine, cmdline: machine.cmdline, cpus: 1, mem: 768, workdir: dir });
	host.machine = machine;
	const m = await Machine.start(host, { disk: "resolver" });
	await m.mustOp("ready");
	const packages = [...new Set([...catalog.containers.packages, ...catalog.docker.packages])];
	const plan = await m.must(`apt-get -qq --print-uris -y --no-install-recommends -o Acquire::ForceHash=SHA256 install ${packages.join(" ")}`);
	await m.kill();
	for (const line of plan.split("\n")) {
		if (!line.startsWith("'")) continue;
		const row = /^'(https?:\/\/(?:deb\.debian\.org|ports\.ubuntu\.com)\/[^']+)' ([^ /]+\.deb) (\d+) SHA256:([a-f0-9]{64})$/.exec(line);
		if (!row) throw new Error("unexpected apt download record");
		const [, uri, escaped, size, expected] = row;
		const name = decodeURIComponent(escaped);
		if (name !== path.basename(name)) throw new Error("invalid package filename");
		const dest = path.join(files, name);
		const curl = ["-qfsSL", "--retry", "2", "--max-time", "180"];
		try {
			execFileSync("curl", [...curl, uri.replace(/^http:/, "https:"), "-o", dest]);
		} catch {
			let archive;
			if (system === "ubuntu") {
				archive = "https://launchpad.net/ubuntu/+archive/primary/+files/" + new URL(uri).pathname.split("/").at(-1);
			} else {
				const [pkg, version, arch] = name.slice(0, -4).split("_");
				const address = `https://snapshot.debian.org/mr/binary/${encodeURIComponent(pkg)}/${encodeURIComponent(version)}/binfiles`;
				const hits = JSON.parse(execFileSync("curl", [...curl, address])).result;
				const hit = hits.find((entry) => entry.architecture === arch);
				if (!hit || !/^[a-f0-9]{40}$/.test(hit.hash)) throw new Error(`archive has no ${name}`);
				archive = "https://snapshot.debian.org/file/" + hit.hash;
			}
			execFileSync("curl", [...curl, archive, "-o", dest]);
		}
		const hash = createHash("sha256");
		for await (const chunk of createReadStream(dest)) hash.update(chunk);
		if (hash.digest("hex") !== expected || statSync(dest).size !== Number(size)) throw new Error(`wrong package: ${name}`);
	}
	const index = openSync(path.join(files, "Packages"), "wx");
	try { execFileSync("dpkg-scanpackages", [".", "/dev/null"], { cwd: files, stdio: ["ignore", index, "inherit"] }); }
	finally { closeSync(index); }
	execFileSync(path.join(here, "fixtures.sh"), [files], { stdio: "inherit" });
	const kib = Number(execFileSync("du", ["-sk", files], { encoding: "utf8" }).split(/\s/)[0]);
	const disk = path.join(dir, "fixtures.ext4");
	closeSync(openSync(disk, "wx"));
	truncateSync(disk, (Math.ceil(kib / 1024 * 1.15) + 32) * 1048576);
	execFileSync("mkfs.ext4", ["-q", "-F", "-d", files, "-L", "webpkgs", disk]);
	linkSync(disk, out);
	console.log(`Wrote ${out}`);
} finally {
	if (host) await host.close();
	rmSync(dir, { recursive: true, force: true });
}
process.exit(0);
