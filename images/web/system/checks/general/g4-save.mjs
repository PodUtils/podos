// SPDX-License-Identifier: 0BSD
// General check 4: save and resume. A program and the shell of the console go
// on, and a snapshot of an old state of the disk is refused.
export default {
	title: "save: programs and the console go on after a restore, and a stale snapshot is refused",
	async run({ t, host, Machine }) {
		const sh = { shell: "sh" };
		const a = await Machine.start(host, { disk: "g-save" });
		await a.ready();
		await a.type("mark=g4-$((6 * 7)); echo set-$mark", /set-g4-42/, 60000);
		await a.must("(i=0; while :; do i=$((i + 1)); echo $i >/tmp/g4; sleep 0.2; done) >/dev/null 2>&1 & echo $! >/tmp/g4-pid", sh);
		await a.until("test -s /tmp/g4", 10000, sh);
		const before = await a.mustOp("suspend");
		const n = Number(await a.must("cat /tmp/g4", sh));
		const s = await a.snapshot("g-save");
		t.info("suspend, snapshot", `${before.ms} ms, ${s.ms} ms, ${(s.bytes / 1048576).toFixed(1)} MiB encoded`);
		const at = performance.now();
		const b = await Machine.start(host, { disk: "g-save", restore: "g-save" });
		const r = await b.mustOp("resume");
		t.info("restore with the operation resume", `${Math.round(performance.now() - at)} ms, resume ${r.ms} ms`);
		t.ok("a program goes on with the same process", await b.until(`kill -0 $(cat /tmp/g4-pid) && test $(cat /tmp/g4) -gt ${n + 3}`, 15000, sh));
		t.ok("the shell of the console has its variables", (await b.type("echo again-$mark", /again-g4-42/)) !== null, (await b.console()).slice(-300));
		t.ok("the clock is that of the host", Math.abs(Number(await b.must("date +%s", sh)) - Date.now() / 1000) < 3);
		await b.must("echo new >@HOME@/g4; sync", sh);
		await b.kill();
		const stale = await Machine.start(host, { disk: "g-save", restore: "g-save" }).then(async (x) => { await x.kill(); return "accepted"; }, (e) => String(e.message ?? e));
		t.ok("the snapshot is refused after its disk changed", stale !== "accepted", stale);
		const c = await a.again();
		await c.ready();
		t.ok("the disk starts cold, with the change", (await c.sh("cat @HOME@/g4", sh)).out === "new");
		await c.kill();
	},
};
