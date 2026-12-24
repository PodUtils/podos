// SPDX-License-Identifier: 0BSD
// Check 1: PID 1 is systemd and the boot has no fault.
export default {
	title: "PID 1 is systemd, the state is running, no unit failed",
	async run({ t, shared, sharedState }) {
		const m = await shared();
		const state = sharedState();
		t.ok("systemctl is-system-running --wait is running", state === "running",
			`${state}\n${(await m.sh("systemctl --failed --no-legend --plain; systemctl list-jobs --no-pager; journalctl -b -p warning --no-pager | tail -20")).out}`);
		t.info("from the start of the machine to that answer", `${m.ready_ms} ms`);
		t.ok("systemctl --failed is empty", (await m.must("systemctl --failed --no-legend --plain | wc -l")) === "0", await m.must("systemctl --failed --no-legend --plain"));
		t.ok("/proc/1/exe is systemd", (await m.must("readlink /proc/1/exe")) === "/usr/lib/systemd/systemd");
		t.info("systemd", await m.must("systemctl --version | head -1"));
	},
};
