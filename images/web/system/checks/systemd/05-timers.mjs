// SPDX-License-Identifier: 0BSD
// Check 5: timers. The machine of the second half is stored, stays stopped
// past the time of a calendar timer, and must run the timer after it starts
// again: from the snapshot and from the disk.
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const calendar = (when) => `cat >/etc/systemd/system/t5-cal.timer <<'E'
[Timer]
OnCalendar=${when}
Persistent=yes
AccuracySec=1s
[Install]
WantedBy=timers.target
E
cat >/etc/systemd/system/t5-cal.service <<'E'
[Service]
Type=oneshot
ExecStart=/bin/sh -c 'date +%%s >>/var/lib/t5-fired'
E
systemctl daemon-reload; systemctl enable --now t5-cal.timer`;
export default {
	title: "timers: monotonic, calendar, and a calendar time that passed while the machine was off",
	async run({ t, shared, host, Machine }) {
		const m = await shared();
		await m.must("systemd-run -q --on-active=1s --timer-property=AccuracySec=100ms --unit=t5-mono touch /run/t5-mono");
		t.ok("OnActiveSec= fires", await m.until("test -e /run/t5-mono", 15000), await m.must("systemctl list-timers --all --no-pager"));
		await m.must("systemd-run -q --on-calendar='*:*:0/2' --timer-property=AccuracySec=100ms --unit=t5-every sh -c 'echo x >>/run/t5-every'");
		t.ok("OnCalendar= fires again and again", await m.until("test \"$(wc -l </run/t5-every)\" -ge 2", 15000));
		await m.sh("systemctl stop t5-every.timer t5-mono.timer; rm -f /run/t5-*");

		const w = await Machine.start(host, { disk: "timers" });
		await w.booted();
		const due = await w.must("date -u -d '+12 seconds' '+%Y-%m-%d %H:%M:%S UTC'");
		await w.must(calendar(due));
		await w.must("rm -f /var/lib/t5-fired; sync");
		await w.snapshot("timers");
		await sleep(15000);
		const back = await Machine.start(host, { disk: "timers", restore: "timers" });
		t.ok("a calendar time that passed in a stored snapshot fires after the restore", await back.until("test -s /var/lib/t5-fired", 20000),
			(await back.sh("date; systemctl list-timers --all --no-pager; journalctl -b --no-pager | tail -5")).out);
		await back.must("rm -f /var/lib/t5-fired; systemctl disable --now t5-cal.timer");
		const next = await back.must("date -u -d '+25 seconds' '+%Y-%m-%d %H:%M:%S UTC'");
		// A persistent timer keeps the time of its last run in a stamp file, and
		// a one-time date that was never due has none: use a daily time.
		const daily = next.replace(/^\S+/, "*-*-*");
		await back.must(calendar(daily));
		await back.must("systemctl start t5-cal.service; rm -f /var/lib/t5-fired; sync");
		await back.powerOff();
		await sleep(20000);
		const cold = await back.again();
		await cold.booted();
		t.ok("Persistent=: a time that passed while the machine was off fires after the boot", await cold.until("test -s /var/lib/t5-fired", 30000),
			(await cold.sh("date; systemctl list-timers --all --no-pager; ls -la /var/lib/systemd/timers")).out);
		await cold.kill();
	},
};
