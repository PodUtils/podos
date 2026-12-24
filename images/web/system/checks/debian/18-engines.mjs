// SPDX-License-Identifier: 0BSD
// Check 18: containers as a person uses them, with podman and with Docker: a
// build, a published port, names in a network, a volume, and all of it still
// there after a restart of the machine. No registry: the image is one static
// program from the package disk.
import { PACKAGES } from "./11-containers.mjs";
const PAGE = "wget -q -T 5 -O - http://";
const BUILD = `mkdir -p /root/img && cd /root/img && cp /bin/busybox . && printf '%s\\n' 'FROM scratch' 'COPY busybox /bin/busybox' 'RUN ["/bin/busybox", "--install", "-s", "/bin"]' 'RUN mkdir -p /www /tmp && echo built >/www/index.html' 'EXPOSE 80' 'CMD ["httpd", "-f", "-h", "/www", "-p", "80"]' >Containerfile && cp Containerfile Dockerfile`;
export default {
	title: "containers: podman and Docker build, publish a port, find names, keep volumes, and start again after a restart",
	async run({ t, cfg, host, Machine }) {
		if (!cfg.packages) throw new Error("this check needs --packages (images/web/system/packages.sh)");
		const long = { timeout: 900000 }, mem = Math.max(cfg.mem, 1024);
		let m = await Machine.start(host, { disk: "engines", packages: true, mem });
		await m.booted();
		const inst = await m.sh(`${PACKAGES} podman crun netavark aardvark-dns nftables iptables busybox-static docker.io docker-cli docker-buildx docker-compose 2>&1 | tail -5`, long);
		t.ok("apt installs podman and Docker", (await m.sh("command -v podman docker netavark")).ok && (await m.sh("docker compose version")).ok, inst.out);
		await m.must(BUILD);
		for (const [e, port] of [["podman", 8080], ["docker", 8090]]) {
			const run = async (words) => m.sh(`${e} ${words} 2>&1`, long);
			const built = await run("build -t web /root/img");
			t.ok(`${e} build: a file with RUN and COPY`, built.ok, built.out.slice(-900));
			const net = await run("network create n1"), up = await run(`run -d --name web --network n1 -p ${port}:80 -v data:/www/data web`);
			t.ok(`${e} run -d, with a network, a port and a volume`, net.ok && up.ok, `${net.out}\n${up.out}`.slice(-900));
			await m.until(`${PAGE}127.0.0.1:${port}/ | grep -q built`, 30000);
			const pages = await m.sh(`${PAGE}127.0.0.1:${port}/; a=$(ip -4 -o addr show dev eth0 | awk '{ sub("/.*", "", $4); print $4; exit }'); ${PAGE}$a:${port}/`);
			t.ok(`${e} -p: the port answers on the loopback and on the address of the machine`, pages.out === "built\nbuilt", `${pages.out} ${pages.err}\n${(await m.sh("nft list ruleset | head -80")).out}`.slice(-1500));
			const name = await run(`run --rm --network n1 web wget -q -T 10 -O - http://web/`);
			t.ok(`${e}: one container finds the other one by its name`, name.out === "built", name.out.slice(-600));
			const vol = await run(`exec web sh -c 'echo kept >/www/data/file; cat /www/data/file'`);
			t.ok(`${e} exec, and a file in the volume`, vol.out === "kept", vol.out);
		}
		await m.must("mkdir -p /root/app && printf '%s\\n' 'services:' '  one:' '    image: web' '    ports: [\"8091:80\"]' '  two:' '    image: web' '    depends_on: [one]' >/root/app/compose.yaml");
		const comp = await m.sh("cd /root/app && docker compose up -d 2>&1", long);
		await m.until(`${PAGE}127.0.0.1:8091/ | grep -q built`, 30000);
		const two = await m.sh(`cd /root/app && docker compose exec -T two wget -q -T 10 -O - http://one/`, long);
		t.ok("docker compose up: two services, and one finds the other", comp.ok && two.out === "built" && (await m.sh(`${PAGE}127.0.0.1:8091/`)).out === "built", `${comp.out}\n${two.out} ${two.err}`.slice(-900));
		t.ok("no unit has failed", (await m.sh("systemctl --failed --no-legend --plain")).out === "", (await m.sh("systemctl --failed --no-legend --plain")).out);
		await m.mustOp("stop");
		await m.port.exited(90000);
		m = await Machine.start(host, { disk: "engines", packages: true, mem });
		await m.booted();
		for (const [e, port] of [["podman", 8080], ["docker", 8090]]) {
			const again = await m.sh(`${e} start web 2>&1 && sleep 1 && ${e} exec web cat /www/data/file`, long);
			await m.until(`${PAGE}127.0.0.1:${port}/ | grep -q built`, 30000);
			t.ok(`${e}: after a restart the image, the container, its port and its volume are there`, /kept$/.test(again.out) && (await m.sh(`${PAGE}127.0.0.1:${port}/`)).out === "built", `${again.out} ${again.err}`.slice(-900));
		}
		await m.kill();
	},
};
