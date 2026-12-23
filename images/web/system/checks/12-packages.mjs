// SPDX-License-Identifier: 0BSD
// Check 12: apt installs a package with a service, and PID 1 can replace
// itself.
import { PACKAGES } from "./11-containers.mjs";
export default {
	title: "packages: apt install enables and starts a service, then daemon-reexec",
	async run({ t, cfg, shared, host, Machine }) {
		const m0 = await shared();
		t.ok("the package lists are in the image: apt-cache finds a package with no update", (await m0.sh("apt-cache policy nginx | grep -q 'Candidate: [0-9]'")).ok);
		if (!cfg.packages) throw new Error("this check needs --packages (images/web/system/packages.sh)");
		const m = await Machine.start(host, { disk: "packages", packages: true });
		await m.booted();
		const inst = await m.sh(`${PACKAGES} cron 2>&1 | tail -5`, { timeout: 600000 });
		t.ok("apt-get install cron", (await m.sh("dpkg-query -W -f '${db:Status-Status}' cron")).out === "installed", inst.out);
		t.ok("cron.service is enabled and active", (await m.sh("systemctl is-enabled cron && systemctl is-active cron")).out === "enabled\nactive");
		const pid = await m.must("systemctl show -P MainPID cron; readlink /proc/1/exe");
		await m.must("systemctl daemon-reexec");
		t.ok("daemon-reexec: the state is running and the service has the same process", (await m.sh("systemctl is-system-running --wait")).out === "running" && (await m.must("systemctl show -P MainPID cron; readlink /proc/1/exe")) === pid);
		await m.powerOff();
		const b = await m.again();
		t.ok("the service starts at the next boot", (await b.booted()) === "running" && (await b.sh("systemctl is-active cron")).out === "active");
		const rm = await b.sh("DEBIAN_FRONTEND=noninteractive apt-get -y -q purge cron 2>&1 | tail -3; systemctl is-active cron");
		t.ok("apt-get purge stops and removes it", rm.out.endsWith("inactive"), rm.out);
		await b.kill();
	},
};
