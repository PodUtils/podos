// SPDX-License-Identifier: 0BSD
// Check 15: a disk at the limit of the host. journald, apt and dpkg end with an
// error and no damage, and work again when there is room.
import { PACKAGES } from "./11-containers.mjs";
export default {
	title: "full disk: journald, apt and dpkg at the limit of the host, and after it",
	async run({ t, cfg, host, Machine }) {
		if (!cfg.packages) throw new Error("this check needs --packages (images/web/system/packages.sh)");
		const m = await Machine.start(host, { disk: "full", packages: true });
		await m.booted();
		// The machine repairs its packages by itself some seconds after a start, when no
		// package tool runs (guest-repair.service). Here that happens at one place, below.
		await m.must("systemctl stop guest-repair.timer guest-repair.service");
		// Room for the lists of apt, not for podman (its files need more).
		await m.sh(`${PACKAGES} cron 2>&1 | tail -3`, { timeout: 600000 });
		await m.mustOp(`space ${12 * 1048576}`);
		const no = await m.sh(`${PACKAGES} podman crun 2>&1; echo exit-$?`, { timeout: 600000 });
		t.ok("apt-get ends with an error that says why", /exit-100/.test(no.out) && /(No space left|enough free space)/i.test(no.out), no.out.slice(-600));
		await m.must("dd if=/dev/zero of=/var/tmp/fill bs=65536 2>/dev/null; true");
		const dpkg = await m.sh("f=$(ls /run/t-packages/crun_*.deb); dpkg -i $f 2>&1; echo exit-$?", { timeout: 240000 });
		t.ok("dpkg ends with an error that says why", /exit-[12]/.test(dpkg.out) && /No space left/i.test(dpkg.out), dpkg.out.slice(-400));
		await m.sh("for i in $(seq 200); do logger -t t15 line-$i; done; journalctl --sync");
		t.ok("journald runs, and the state of the machine is running", (await m.sh("systemctl is-active systemd-journald; systemctl is-system-running")).out === "active\nrunning", (await m.sh("systemctl --failed --no-legend")).out);
		// The package disk is ext4 too: each file system has a count.
		const errors = await m.sh("dmesg | grep -iE 'EXT4-fs (error|warning)|delayed block|remount' ; cat /sys/fs/ext4/*/errors_count | sort -u");
		t.ok("the file system has no error, and no block of the cache was lost", errors.out === "0", errors.out);
		await m.must("rm /var/tmp/fill; sync");
		await m.mustOp("space none");
		const repair = await m.sh("systemctl start guest-repair.service; dpkg --audit; ls /var/lib/dpkg/updates", { timeout: 900000 });
		t.ok("with room again the machine repairs its packages by itself", repair.ok && repair.out === "", `${repair.out}\n${(await m.sh("journalctl -b -u guest-repair --no-pager | tail -20")).out}`);
		// Another package tool, or that repair, has the lock for some seconds.
		const hold = 'import fcntl, time; f = open("/var/lib/dpkg/lock-frontend", "w"); fcntl.lockf(f, fcntl.LOCK_EX); open("/run/t15-held", "w"); time.sleep(5)';
		await m.must(`systemd-run -q --unit=t15-hold python3 -c '${hold}'; until test -e /run/t15-held; do sleep 0.1; done`);
		const waits = await m.sh("systemctl is-active t15-hold; apt-get -q -y install bash 2>&1; echo exit-$?; systemctl is-active t15-hold");
		t.ok("apt waits for another package tool", /^active\n[^]*exit-0\ninactive$/.test(waits.out), waits.out);
		await m.must("while systemctl -q is-active t15-hold; do sleep 0.5; done");
		const yes = await m.sh(`${PACKAGES} podman crun 2>&1 | tail -4; dpkg --audit; dpkg-query -W -f '\${db:Status-Status}\\n' podman crun`, { timeout: 900000 });
		t.ok("with room again apt installs, and dpkg finds nothing wrong", yes.out.endsWith("installed\ninstalled"), yes.out.slice(-600));
		await m.must("logger -t t15 after; journalctl --sync; journalctl -t t15 -b --no-pager | grep -q after");
		// journald asks for the free space every 30 s. With the old answer, a rotation deletes each archived file.
		const kept = await m.until("journalctl --rotate; sleep 1; ls /var/log/journal/*/*@*.journal", 60000);
		const verify = await m.sh("f=$(ls /var/log/journal/*/*@*.journal) && journalctl --verify --file $(echo $f | sed 's/ / --file /g') 2>&1");
		t.ok("journald writes again, keeps its archived files, and they are good", kept && verify.ok && !verify.out.includes("FAIL"), `${verify.out} ${verify.err}\n${(await m.sh("journalctl -b -u systemd-journald --no-pager | tail -8")).out}`);
		await m.powerOff();
		const b = await m.again();
		t.ok("the next boot is running, with a clean disk", (await b.booted()) === "running" && !(await b.sh("dmesg | grep -i recovery")).ok);
		await b.kill();
	},
};
