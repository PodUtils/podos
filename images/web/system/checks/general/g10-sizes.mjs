// SPDX-License-Identifier: 0BSD
// General check 10: what an installation says of its size before it starts, for
// the wizard of a host. In Alpine also with a package that has no size.
export default {
	title: "an installation says its size first",
	async run({ t, host, Machine }) {
		const sh = { shell: "sh" };
		const m = await Machine.start(host, { disk: "g-sizes", memoryMiB: 768 });
		await m.ready();
		const names = (await m.sh("command -v apk", sh)).ok ? "tree pyc" : "tree";
		await m.until("ip -4 route | grep -q '^default'", 60000, sh);
		const r = await m.sh(`/usr/lib/podos/guest install ${names}`, { ...sh, timeout: 600000 });
		t.ok(`guest install ${names}`, r.ok, `${r.out}\n${r.err}`);
		const said = `${r.out}\n${r.err}`, number = (s) => Number(said.match(new RegExp(`${s}: ([0-9]+) B`))?.[1] ?? NaN);
		t.ok("it says the bytes to fetch and the bytes on the disk", number("Download size") > 1000 && number("Space needed") > 10000, said);
		t.info("sizes", `${number("Download size")} B to fetch, ${number("Space needed")} B on the disk`);
		await m.kill();
	},
};
