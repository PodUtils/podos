// SPDX-License-Identifier: 0BSD
// General check 1: the machine starts, says that it is ready, and gives a
// shell on the console. The general checks know no program of the system but
// a POSIX shell and what the descriptor of the image names: each system for
// the page must pass them.
export default {
	title: "start: the guest says that it is ready, and the console has a shell of the user",
	async run({ t, cfg, host, Machine }) {
		const m = await Machine.start(host, { disk: "g-start" });
		const r = await m.ready();
		t.ok("the operation ready ends well", r.ok, JSON.stringify(r));
		t.ok("its result says what really started", r.kernel === (await m.must("uname -r", { shell: "sh" })) && r.cpus === cfg.cpus && r.memoryMiB > cfg.mem * 0.8 && r.memoryMiB <= cfg.mem, JSON.stringify(r));
		t.info("from the start to that answer", `${m.ready_ms} ms`);
		// A host takes an operation without a limit as one that the system does not have.
		const usage = (await m.sh(cfg.machine.agent.path, { shell: "sh" })).err;
		const words = usage.slice(usage.lastIndexOf("] ") + 2).split("|").map((w) => w.split(" ")[0]);
		const none = words.filter((w) => !(w in cfg.machine.agent.limits)), more = Object.keys(cfg.machine.agent.limits).filter((w) => !words.includes(w));
		t.ok("the descriptor has a limit for each operation of the guest program, and no other", words.length > 5 && !none.length && !more.length, `no limit: ${none}; no operation: ${more}; ${usage}`);
		// What a new user sees first: no words of the kernel or of the init, one line, and the prompt.
		let first = "";
		for (let i = 0; i < 80 && !/[$] ?$/.test(first); i++) {
			await new Promise((r) => setTimeout(r, 250));
			first = (await m.console()).replace(/\x1b\][^\x07\x1b]*(\x07|\x1b\\)|\x1bP[^\x1b]*\x1b\\|\x1b[78]|\x1b\[[0-9;?!]*[a-zA-Z]/g, "").replaceAll("\r", "").trim();
		}
		t.ok("the terminal shows one friendly line and the prompt", /^Welcome to your Linux\. Type help for a few first steps\.\n[^\n]*[$] ?$/.test(first), JSON.stringify(first.slice(0, 600)));
		const keep = await m.op("remove git");
		t.ok("remove keeps the image copy of git", keep.ok && keep.kept?.includes("git") && (await m.sh("git --version", { shell: "sh" })).ok, JSON.stringify(keep));
		const printk = await m.must("cat /proc/sys/kernel/printk", { shell: "sh" });
		const consoleLevel = Number(printk.split(/\s+/)[0]);
		t.ok("kernel errors stay in the log and critical messages reach the console", consoleLevel === 3, printk);
		const steps = await m.type("help", /First steps[^]*Your files stay[^]*[$] ?$/, 60000);
		t.ok("help shows the first steps", steps !== null && !/@[A-Z]+@/.test(steps), (await m.console()).slice(-600));
		const text = await m.type("echo u-$(id -u) a-$((40 + 2))", /u-\d+ a-42/, 60000);
		t.ok("the console answers as the user of the descriptor", text !== null && text.includes(`u-${cfg.machine.user.uid} a-42`), (await m.console()).slice(-400));
		t.ok("the clock is that of the host", Math.abs(Number(await m.must("date +%s", { shell: "sh" })) - Date.now() / 1000) < 3);
		t.ok("the user can become root", (await m.sh("sudo -n id -u", { shell: "sh", user: "@USER@" })).out === "0");
		await m.must("sleep 600 >/dev/null 2>&1 & p=$!; sleep 1; kill -STOP $p", { shell: "sh" });
		const [mem, stopped, drop, clock, other] = (await m.must(`printf 'm\\ns\\nd\\nc ${Date.now()}\\nx\\n' | ${cfg.machine.agent.path} serve`, { shell: "sh" })).split("\n").map((x) => JSON.parse(x));
		t.ok("serve: m gives the memory in bytes", mem.total > cfg.mem * 0.8 * 1048576 && mem.available > 0 && mem.available < mem.total && ["free", "cached", "shmem", "swapTotal", "swapFree"].every((k) => mem[k] >= 0), JSON.stringify(mem));
		t.ok("serve: c sets the clock", clock.ok && Math.abs(Number(await m.must("date +%s", { shell: "sh" })) - Date.now() / 1000) < 3, JSON.stringify(clock));
		t.ok("serve: s names a stopped program, d drops the cache, another word is refused", stopped.stopped.some((p) => p.name === "sleep" && p.pid > 1) && drop.ok && !other.ok, JSON.stringify([stopped, drop, other]));
		const s = await m.op("stop");
		const kind = await m.port.exited(90000);
		t.ok("the operation stop ends the machine", s.ok && kind !== null, `${JSON.stringify(s)} ${kind}`);
		if (kind === null) await m.kill();
	},
};
