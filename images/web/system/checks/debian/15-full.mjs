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
		// Room for the lists of apt, not for podman (its files need more).
		await m.sh(`${PACKAGES} cron 2>&1 | tail -3`, { timeout: 600000 });
		await m.mustOp(`space ${12 * 1048576}`);
		const no = await m.sh(`${PACKAGES} podman crun 2>&1; echo exit-$?`, { timeout: 600000 });
		t.ok("apt-get ends with an error that says why", /exit-100/.test(no.out) && /(No space left|enough free space)/i.test(no.out), no.out.slice(-600));
		await m.must("dd if=/dev/zero of=/var/tmp/fill bs=65536 2>/dev/null; true");
		const dpkg = await m.sh("f=$(ls /run/t-packages/crun_*.deb); dpkg -i $f 2>&1; echo exit-$?", { timeout: 240000 });
		t.ok("dpkg ends with an error", /exit-[12]/.test(dpkg.out), dpkg.out.slice(-400));
		await m.sh("for i in $(seq 200); do logger -t t15 line-$i; done; journalctl --sync");
		t.ok("journald runs, and the state of the machine is running", (await m.sh("systemctl is-active systemd-journald; systemctl is-system-running")).out === "active\nrunning", (await m.sh("systemctl --failed --no-legend")).out);
		// The package disk is ext4 too: each file system has a count.
		const errors = await m.sh("dmesg | grep -iE 'EXT4-fs (error|warning)|delayed block|remount' ; cat /sys/fs/ext4/*/errors_count | sort -u");
		t.ok("the file system has no error, and no block of the cache was lost", errors.out === "0", errors.out);
		await m.must("rm /var/tmp/fill; sync");
		await m.mustOp("space none");
		const yes = await m.sh(`dpkg --configure -a; apt-get -y -f install >/dev/null 2>&1; ${PACKAGES} podman crun 2>&1 | tail -4; dpkg --audit; dpkg-query -W -f '\${db:Status-Status}\\n' podman crun`, { timeout: 900000 });
		t.ok("with room again apt installs, and dpkg finds nothing wrong", yes.out.endsWith("installed\ninstalled"), yes.out.slice(-600));
		await m.must("logger -t t15 after; journalctl --sync; journalctl -t t15 -b --no-pager | grep -q after");
		t.ok("journald writes again, and its files are good", (await m.sh("journalctl --rotate; f=$(ls /var/log/journal/*/*@*.journal) && journalctl --verify --file $(echo $f | sed 's/ / --file /g') 2>&1 | grep -c FAIL")).out === "0");
		await m.powerOff();
		const b = await m.again();
		t.ok("the next boot is running, with a clean disk", (await b.booted()) === "running" && !(await b.sh("dmesg | grep -i recovery")).ok);
		await b.kill();
	},
};
