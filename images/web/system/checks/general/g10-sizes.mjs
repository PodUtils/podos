// SPDX-License-Identifier: 0BSD
// General check 10: what an installation says of its size before it starts, for
// the wizard of a host. In Alpine also with a package that has no size.
export default {
	title: "an installation says its size first, also when there is nothing to do",
	internet: true,
	async run({ t, host, Machine }) {
		const sh = { shell: "sh" };
		const m = await Machine.start(host, { disk: "g-sizes", mem: 768 });
		await m.ready();
		const names = (await m.sh("command -v apk", sh)).ok ? "tree pyc" : "tree";
		await m.until("ip -4 route | grep -q '^default'", 60000, sh);
		const r = await m.sh(`/usr/lib/podos/guest install ${names}`, { ...sh, timeout: 600000 });
		t.ok(`guest install ${names}`, r.ok, `${r.out}\n${r.err}`);
		// The words of apt (its two styles) and of guest-packages for the others.
		const said = `${r.out}\n${r.err}`, unit = { B: 1, kB: 1e3, MB: 1e6, GB: 1e9 };
		const number = (words) => { const [, n, u] = said.match(new RegExp(`(?:${words})([0-9.,]+) ([kMG]?B)`)) ?? []; return n ? Math.round(Number(n.replaceAll(",", "")) * unit[u]) : NaN; };
		const load = number("Need to get |Download size: "), space = number("After this operation, |Space needed: ");
		t.ok("it says the bytes to fetch and the bytes on the disk", load > 1000 && space > 10000, said);
		t.info("sizes", `${load} B to fetch, ${space} B on the disk`);
		const again = await m.sh(`/usr/lib/podos/guest install ${names}`, { ...sh, timeout: 600000 });
		t.ok("the same once more: it says that nothing is to do", again.ok && /^\s*(Download size: 0 B|0 upgraded, 0 newly installed)/m.test(`${again.out}\n${again.err}`), `${again.out}\n${again.err}`);
		await m.kill();
	},
};
