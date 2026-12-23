// SPDX-License-Identifier: 0BSD
// Check 9: the journal of the last boot stays, after a reboot and after a
// tab that was killed.
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
export default {
	title: "journal: the entries of the last boot after a power off and after a kill",
	async run({ t, host, Machine }) {
		const a = await Machine.start(host, { disk: "journal" });
		await a.booted();
		const id = await a.must("cat /etc/machine-id");
		await a.must("logger -t t9 first-$(( 6 * 7 )); echo kept >/home/user/t9; sync");
		t.ok("the journal is on the disk", (await a.sh("ls /var/log/journal/$(cat /etc/machine-id)/system.journal")).ok);
		await a.powerOff();
		const b = await a.again();
		t.ok("the second boot reaches running", (await b.booted()) === "running", (await b.sh("systemctl --failed --no-legend; journalctl -b -p err --no-pager | tail")).out);
		t.ok("the machine id stays", (await b.must("cat /etc/machine-id")) === id);
		const ext4 = await b.must("dmesg | grep -i 'EXT4-fs' || true");
		t.ok("the power off left the data disk clean (no journal replay)", !/recover/i.test(ext4), ext4);
		t.ok("journalctl -b -1 has the entry of the first boot", (await b.sh("journalctl -b -1 -t t9 -o cat --no-pager")).out === "first-42", (await b.sh("journalctl --list-boots --no-pager")).out);
		t.ok("journalctl -b -1 ends with the shutdown", (await b.sh("journalctl -b -1 -o cat --no-pager | tail -20")).out.match(/Journal stopped|Shutting down|Power/i) !== null);
		await b.must("logger -t t9 second-$(( 6 * 7 ))");
		// The journal is not synced for each entry. The page asks for a sync
		// when it goes to the background; without it the kernel writes the
		// pages after some seconds.
		await sleep(8000);
		await b.kill();
		const c = await b.again();
		t.ok("the boot after a kill reaches running", (await c.booted()) === "running", (await c.sh("systemctl --failed --no-legend; journalctl -b -p err --no-pager | tail")).out);
		t.ok("an entry of 8 s before the kill is there", (await c.sh("journalctl -b -1 -t t9 -o cat --no-pager")).out.includes("second-42"), (await c.sh("journalctl --list-boots --no-pager; journalctl -b 0 -u systemd-journald --no-pager")).out);
		t.ok("a file of the user is there", (await c.sh("cat /home/user/t9")).out === "kept");
		// Of the file that journald writes to, --verify sees a half-written
		// entry now and then. After the rotation each entry up to here is in a
		// file that nothing writes to, and those must all pass.
		const verify = await c.sh("journalctl --rotate; journalctl --sync; journalctl --verify 2>&1 | grep '@'", { timeout: 120000 });
		const files = verify.out.split("\n");
		t.ok("journalctl --verify passes for each file of the last boots", files.length >= 2 && files.every((l) => l.startsWith("PASS: ")), verify.out);
		await c.kill();
	},
};
