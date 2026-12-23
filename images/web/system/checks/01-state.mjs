// SPDX-License-Identifier: 0BSD
// Check 1: PID 1 is the stock systemd of Debian and the boot has no fault.
export default {
	title: "PID 1 is stock systemd, the state is running, no unit failed",
	async run({ t, shared, sharedState }) {
		const m = await shared();
		const state = sharedState();
		t.ok("systemctl is-system-running --wait is running", state === "running",
			`${state}\n${(await m.sh("systemctl --failed --no-legend --plain; systemctl list-jobs --no-pager; journalctl -b -p warning --no-pager | tail -20")).out}`);
		t.info("from the start of the machine to that answer", `${m.ready_ms} ms`);
		t.ok("systemctl --failed is empty", (await m.must("systemctl --failed --no-legend --plain | wc -l")) === "0", await m.must("systemctl --failed --no-legend --plain"));
		t.ok("/proc/1/exe is systemd", (await m.must("readlink /proc/1/exe")) === "/usr/lib/systemd/systemd");
		// dpkg -V compares each file with the package; a line ending in " c FILE"
		// is a configuration file, which a user may change.
		const changed = await m.must("dpkg -V systemd systemd-sysv libsystemd0 libsystemd-shared udev dbus libpam-systemd systemd-resolved | grep -v ' c /etc/' || true");
		t.ok("the files of systemd are those of the packages of Debian", changed === "", changed);
		t.info("systemd", await m.must("dpkg-query -W -f '${Version}' systemd"));
		const v = JSON.parse(await m.must("/usr/lib/podos/verify"));
		t.ok("podos verify: no failed unit or mount, no ordering cycle, /dev/pts works",
			v.rung.failed_units === "" && v.rung.failed_mounts === 0 && v.rung.cycles === 0 && v.rung.devpts === true, JSON.stringify(v.rung));
	},
};
