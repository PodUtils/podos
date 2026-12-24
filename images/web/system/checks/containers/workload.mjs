// SPDX-License-Identifier: 0BSD
// Run against one feature and account on a disposable machine.
const hello = "docker.io/library/hello-world:linux";
const nginx = "docker.io/library/nginx:1.28-alpine";
const redis = "docker.io/library/redis:7.4-alpine";
const long = { timeout: 240000 };

export async function powerOff(m) {
	await m.mustOp("stop");
	const exit = await m.port.exited(90000);
	if (!exit) throw new Error(`guest stop timed out\n${(await m.console()).slice(-1200)}`);
	if (exit !== "halt") throw new Error(`guest stop ended with ${exit}`);
}

export async function workload({ m, feature, user, disk, pass }) {
	const engine = feature === "docker" ? "docker" : "podman";
	const account = user ? "cd @HOME@ && runuser -u @USER@ -- env XDG_RUNTIME_DIR=/run/user/@UID@ " : "";
	const sh = (script) => m.must(script, long);
	const run = (command) => sh(account + command);
	const project = user ? "/home/@USER@/row7" : "/root/row7";
	const compose = `docker compose -p row7 -f ${project}/compose.yaml`;
	const port = user ? 18081 : 18080;
	async function ready() {
		await m.mustOp("ready");
		if (user && !await m.until("test -S /run/user/@UID@/bus", 30000)) {
			throw new Error("the login user's bus did not start");
		}
		if (user && engine === "docker") await run("systemctl --user start docker.service");
	}
	async function page() {
		if (!await m.until(`curl -fsS --max-time 2 http://127.0.0.1:${port}/ | grep -qx container-page`, 45000)) {
			throw new Error(`published port ${port} did not serve the built image`);
		}
	}
	try {
		await ready();
		const rootless = engine === "podman"
			? (await run("podman info --format '{{.Host.Security.Rootless}}'")) === "true"
			: (await run("docker info --format '{{json .SecurityOptions}}'")).includes("name=rootless");
		if (rootless !== user) throw new Error("the engine runs with the wrong privileges");
		pass(user ? "rootless engine" : "system engine");
		await sh("mkdir -p /run/row7 && mount -o ro /dev/disk/by-label/webpkgs /run/row7");
		for (const name of ["hello-world", "nginx", "redis"]) await run(`${engine} load -i /run/row7/oci/${name}.tar`);
		for (const cli of new Set([engine, "docker"])) {
			const out = await run(`${cli} run --pull=never --rm ${hello}`);
			if (!out.includes("Hello from Docker!")) throw new Error(out);
			pass(`${cli} ran hello-world`);
		}
		await run(`mkdir -p ${project}`);
		await sh(`printf '%s\\n' 'FROM ${nginx}' 'COPY index.html /usr/share/nginx/html/index.html' >${project}/Dockerfile
echo container-page >${project}/index.html
cat >${project}/compose.yaml <<'YAML'
services:
  db:
    image: ${redis}
    command: ["redis-server", "--appendonly", "yes", "--appendfsync", "always"]
    volumes: ["records:/data"]
  client:
    image: ${redis}
    command: ["sleep", "infinity"]
volumes:
  records: {}
YAML`);
		await run(`${engine} build -t localhost/row7:check ${project}`);
		if (engine === "podman") {
			await run(`docker build -t localhost/row7:api ${project}`);
			const content = await run("podman run --pull=never --rm --entrypoint cat localhost/row7:api /usr/share/nginx/html/index.html");
			if (content !== "container-page") throw new Error("the Docker CLI build has the wrong content");
			pass("Podman ran the image built with the Docker CLI");
		}
		await run(`${engine} run -d --name row7-web -p ${port}:80 localhost/row7:check`);
		await page();
		pass("nginx served the built file on the published port");
		await run(`${engine} run --pull=never -d --name row7-timer --entrypoint sleep localhost/row7:check 600`);
		const pid = Number(await run(`${engine} inspect --format '{{.State.Pid}}' row7-timer`));
		if (!Number.isSafeInteger(pid) || pid <= 1) throw new Error("the container has no guest PID");
		if (!await m.until(`grep -Eq '^(101|115) ' /proc/${pid}/syscall`, 30000)) {
			throw new Error("the container did not enter its sleep syscall");
		}
		const jobs = async () => JSON.parse(await sh("echo j | /usr/lib/podos/guest serve")).jobs;
		if (!(await jobs()).some((job) => job.pid === pid && job.why === "timer")) {
			throw new Error("the guest job list missed the container timer");
		}
		await run(`${engine} rm -f row7-timer`);
		if ((await jobs()).some((job) => job.pid === pid)) throw new Error("the stopped container is still in the job list");
		pass("the guest listed the container timer until it stopped");
		await run(`${compose} up -d --pull never`);
		const query = `${compose} exec -T client redis-cli -h db`;
		if (!await m.until(`${account}${query} ping | grep -qx PONG`, 90000)) throw new Error("Redis did not answer by service name");
		await run(`${query} SET row7 kept | grep -qx OK`);
		if (engine === "podman") {
			const value = await run(`podman compose -p row7 -f ${project}/compose.yaml exec -T client redis-cli -h db GET row7`);
			if (value !== "kept") throw new Error("Podman Compose could not read the Docker Compose project");
		}
		pass("a compose client wrote to Redis by service name");
		await m.mustOp("checkpoint");
		const saved = await m.snapshot(disk, { stop: false });
		if (!(saved.bytes > 0)) throw new Error("the live save produced an empty snapshot");
		await page();
		if (await run(query + " GET row7") !== "kept") throw new Error("Redis lost the value during live save");
		if (await run(query + " SET row7 before-park") !== "OK") throw new Error("Redis refused a write after live save");
		pass("nginx served requests and Redis accepted a write after live save");
		await m.mustOp("suspend");
		await m.snapshot(disk);
		m = await m.again({ restore: disk });
		await m.mustOp("resume");
		await page();
		if (await run(`${query} GET row7`) !== "before-park") throw new Error("Redis lost the saved value");
		pass("the web service and database resumed");
		for (const operation of ["power off", "kill"]) {
			const value = operation === "power off" ? "before-stop" : "before-kill";
			if (await run(`${query} SET row7 ${value}`) !== "OK") throw new Error("Redis did not acknowledge the write");
			if (operation === "power off") await powerOff(m);
			else await m.kill();
			m = await m.again();
			await ready();
			await run(`${compose} up -d --pull never`);
			if (!await m.until(`${account}${query} GET row7 | grep -qx ${value}`, 90000)) throw new Error(`the volume lost the value after ${operation}`);
			await run(`${engine} start row7-web`);
			await page();
			pass(`the image and database volume survived ${operation}`);
		}
	} finally {
		await m.kill();
	}
}
