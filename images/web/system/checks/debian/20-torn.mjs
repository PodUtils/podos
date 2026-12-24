// SPDX-License-Identifier: 0BSD
// Check 20: dpkg is killed while it writes the files of a package. Then apt
// refuses everything until that package is unpacked again.
import { PACKAGES } from "./11-containers.mjs";
export default {
	title: "torn package: a kill in the middle of an unpacking, and the next install repairs it",
	async run({ t, cfg, host, Machine }) {
		if (!cfg.packages) throw new Error("this check needs --packages (images/web/system/packages.sh)");
		const m = await Machine.start(host, { disk: "torn", packages: true });
		await m.booted();
		await m.sh(`${PACKAGES} true 2>/dev/null; mkdir -p /etc/apt/off; mv /etc/apt/sources.list.d/debian.sources /etc/apt/off/; apt-get -q update >/dev/null 2>&1`);
		// docker.io is large, so the kill comes while its files are written.
		const cut = await m.sh(`cd /run/t-packages; for n in 1 2 3 4 5 6 7 8; do
			dpkg --force-depends --unpack ./docker.io_*.deb >/run/unpack 2>&1 & p=$!
			for i in $(seq 400); do grep -q Unpacking /run/unpack && break; sleep 0.02; done; sleep 0.$n
			kill -9 $p $(pgrep -P $p) 2>/dev/null; wait $p 2>/dev/null
			dpkg-query -W -f '\${db:Status-Eflag} \${Package}\n' | grep '^reinstreq' && exit
		done; cat /run/unpack; exit 1`, { timeout: 300000 });
		t.ok("the kill leaves a torn package", cut.ok, cut.out + cut.err);
		t.ok("apt refuses to install anything then", !(await m.sh("apt-get -y --no-install-recommends install cron", { timeout: 300000 })).ok);
		const r = await m.sh(`${cfg.machine.agent.path} install cron`, { timeout: 900000 });
		t.ok("guest install repairs it and installs the package", r.ok && (await m.sh("systemctl is-active cron")).out === "active", (r.out + r.err).slice(-1200));
		t.ok("dpkg and apt find nothing wrong", (await m.sh("dpkg --audit; apt-get check >/dev/null 2>&1 || echo depends; dpkg-query -W -f '\${db:Status-Eflag}\n' | grep -vx ok")).out === "", (await m.sh("dpkg --audit; apt-get check")).out.slice(-600));
		// The same in the terminal of the user, and the browser dies. The next start repairs it by itself.
		const again = await m.sh(`cd /run/t-packages; cp ./docker.io_*.deb /var/cache/apt/archives/; for n in 1 2 3 4 5 6 7 8; do
			dpkg --unpack ./docker.io_*.deb >/run/unpack 2>&1 & p=$!
			for i in $(seq 400); do grep -q Unpacking /run/unpack && break; sleep 0.02; done; sleep 0.$n
			kill -9 $p $(pgrep -P $p) 2>/dev/null; wait $p 2>/dev/null
			dpkg-query -W -f '\${db:Status-Eflag} \${Package}\n' | grep '^reinstreq' && sync && exit
		done; cat /run/unpack; exit 1`, { timeout: 300000 });
		t.ok("a second kill, with all that the package needs", again.ok, again.out + again.err);
		await m.kill();
		const n = await Machine.start(host, { disk: "torn", packages: true });
		await n.booted();
		// A package tool that runs just when guest-repair.timer fires must not end the repair.
		await n.must("cp /bin/sleep /root/dpkg && systemd-run -q /root/dpkg 15");
		t.ok("after the next start apt is good again, and nobody did anything", await n.until("systemctl show -P Result -P ActiveState guest-repair.service | grep -q inactive && [ -z \"$(dpkg --audit)\" ] && apt-get check >/dev/null 2>&1", 180000), (await n.sh("dpkg --audit | head -5; systemctl status guest-repair.timer guest-repair.service --no-pager | tail -30")).out);
		t.ok("no unit has failed", (await n.sh("systemctl --failed --no-legend --plain")).out === "", (await n.sh("systemctl --failed --no-legend --plain")).out);
		await n.kill();
		const off = await Machine.start(host, { disk: "torn-offline", net: false });
		await off.booted();
		const looked = await off.until("systemctl show -P ConditionTimestampMonotonic guest-repair.service | grep -qvx 0", 30000);
		const wait = (await off.sh("systemctl show -P ActiveState systemd-networkd-wait-online.service")).out;
		t.ok("a start with no network looks for a cut too, and waits for no network", looked && wait === "inactive", `${looked} ${wait}`);
		await off.kill();
	},
};
