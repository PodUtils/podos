// SPDX-License-Identifier: 0BSD
// General check 9: a save works each time, also when the host is busy.
export default {
	title: "saves: ten machines are saved right after the work of the day, beside another machine",
	async run({ t, cfg, host, Machine }) {
		const sh = { shell: "sh" };
		const other = await Machine.start(host, { disk: "g-saves-0" });
		await other.booted();
		const refused = [], ms = [];
		for (let i = 1; i <= 10; i++) {
			const m = await Machine.start(host, { disk: `g-saves-${i}` });
			await m.ready();
			// Most rounds after the work of the day, some in the middle of it.
			await m.until("false", i % 4 === 3 ? 1000 : 20000, sh);
			await m.mustOp("suspend");
			const at = performance.now();
			// The machine goes on after a save that the kernel refuses.
			await m.snapshot(`g-saves-${i}`, { stop: false }).then(() => ms.push(Math.round(performance.now() - at)), (e) => refused.push(`${i}: ${String(e.message ?? e).split("\n")[0]}`));
			await m.kill();
		}
		await other.kill();
		t.ok("the kernel refuses none of ten saves", !refused.length, refused.join("; "));
		if (ms.length) t.info("the time of a save, with the copy", `${Math.min(...ms)} to ${Math.max(...ms)} ms`);
	},
};
