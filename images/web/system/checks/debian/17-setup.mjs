// SPDX-License-Identifier: 0BSD
// Check 17: the words of the guest program for the setup of a machine.
import { PACKAGES } from "./11-containers.mjs";
export default {
	title: "setup: settings, install, check, try and remove, with codes for the faults",
	async run({ t, cfg, host, Machine }) {
		if (!cfg.packages) throw new Error("this check needs --packages (images/web/system/packages.sh)");
		const m = await Machine.start(host, { disk: "setup", packages: true });
		await m.booted();
		const say = async (words) => {
			const r = await m.sh(`${cfg.machine.agent.path} ${words}`, { timeout: 900000 });
			const lines = r.out.split("\n").filter((l) => l.startsWith("{")).map((l) => JSON.parse(l));
			return { ...lines.at(-1), steps: lines.slice(0, -1), code: r.code };
		};
		const set = await say("settings --host lab-7 --name 'Ada L' --zone Europe/Berlin --keyboard de");
		t.ok("settings: host name, full name, time zone, keyboard", set.ok && (await m.sh("hostname; cat /etc/hostname; getent hosts lab-7 >/dev/null && echo found; getent passwd @USER@ | cut -d: -f5; date +%Z; . /etc/default/keyboard; echo $XKBLAYOUT")).out.replace(/CES?T/, "CET") === "lab-7\nlab-7\nfound\nAda L\nCET\nde", JSON.stringify(set));
		t.ok("settings: a name that is not valid is refused", (await m.sh(`${cfg.machine.agent.path} settings --host 'a b'`)).code === 64);
		// The packages come from the package disk.
		await m.sh(`${PACKAGES} true 2>/dev/null; mkdir -p /etc/apt/off; mv /etc/apt/sources.list.d/debian.sources /etc/apt/off/; apt-get -q update >/dev/null 2>&1`);
		const inst = await say("install cron");
		t.ok("install: progress, the version, and the service runs", inst.ok && inst.steps.length > 2 && /^cron=/.test(inst.packages?.[0]) && (await m.sh("systemctl is-active cron")).out === "active", JSON.stringify(inst).slice(0, 600));
		const none = await say("install no-such-package-7");
		t.ok("install: an unknown name has the code name", !none.ok && none.faults[0]?.code === "name", JSON.stringify(none));
		await m.mustOp("space 1048576");
		const full = await say("install podman");
		t.ok("install: a full disk has the code full", !full.ok && full.faults[0]?.code === "full", JSON.stringify(full).slice(0, 400));
		t.ok("install: nothing is half installed after it", (await m.sh("dpkg --audit; dpkg-query -W -f '\${db:Status-Status}' podman 2>/dev/null")).out === "", (await m.sh("dpkg --audit; dpkg -l podman")).out.slice(0, 400));
		// Room for the downloads, and not for the files.
		await m.mustOp("space 30000000");
		const half = await say("install podman");
		t.ok("install: a disk that is too small for the files has the code full too", !half.ok && half.faults[0]?.code === "full", JSON.stringify(half).slice(0, 400));
		await m.mustOp("space none");
		const whole = await say("check");
		t.ok("check: the packages are whole and the home can be written", whole.ok, JSON.stringify(whole).slice(0, 400));
		// The repair after a start (guest-repair.timer) can meet an installation.
		const meet = await m.sh(`${cfg.machine.agent.path} install podman >/run/meet 2>&1 & p=$!
			for i in $(seq 1200); do grep -qE '^Status: .* (half-installed|unpacked|half-configured)$' /var/lib/dpkg/status && break; sleep 0.05; done; echo "met $i"
			systemctl start --no-block guest-repair.service; wait $p; tail -n 1 /run/meet; echo "tools $(ps -C apt-get,dpkg -o pid= | wc -l)"
			apt-get check >/dev/null; echo "check $?"
			for i in $(seq 60); do [ "$(systemctl show -P ActiveState guest-repair.service)" = inactive ] && break; sleep 0.5; done
			echo "repair $(systemctl show -P ActiveState guest-repair.service) $(systemctl show -P ExecMainStartTimestampMonotonic guest-repair.service)"`, { timeout: 900000 });
		t.ok("the repair after a start keeps out of an installation that runs", /^met [0-9]{1,3}\n/.test(meet.out) && /"ok":true/.test(meet.out) && /tools 0\ncheck 0\nrepair inactive 0$/.test(meet.out), meet.out + meet.err);
		t.ok("remove: podman goes again", (await say("remove podman")).ok);
		t.ok("try: a program of the user starts, and one that fails is a fault", (await say("try true")).ok && !(await say("try false")).ok);
		const gone = await say("remove cron");
		t.ok("remove: the package is gone", gone.ok && !(await m.sh("dpkg-query -W -f '\${db:Status-Status}' cron 2>/dev/null | grep -q installed")).ok, JSON.stringify(gone).slice(0, 400));
		t.ok("an installation leaves no archive, and keeps the parsed lists of apt", (await m.sh("ls /var/cache/apt/srcpkgcache.bin && ! ls /var/cache/apt/archives/*.deb 2>/dev/null")).ok, (await m.sh("ls -R /var/cache/apt | head -20")).out);
		const two = await say("install podman"), needs = await say("remove conmon");
		t.ok("remove: a package that a program of the user needs stays, and the result names the program", two.ok && !needs.ok && needs.faults[0]?.code === "needed" && needs.needed?.join() === "podman" && (await m.sh("command -v podman conmon")).ok, `${JSON.stringify(two).slice(0, 300)} ${JSON.stringify(needs).slice(0, 300)}`);
		const both = await say("remove podman conmon");
		t.ok("remove: both together go", both.ok && !(await m.sh("command -v podman || command -v conmon")).ok, JSON.stringify(both).slice(0, 300));
		const own = await say("remove bash nano");
		t.ok("remove: a package of the image stays, and the result names it", own.ok && own.kept?.join() === "bash,nano" && (await m.sh("dpkg-query -W -f '\${db:Status-Status}' nano")).out === "installed", JSON.stringify(own).slice(0, 400));
		t.ok("no package of the image goes with another one", (await m.sh("apt-get -s autoremove | grep -c ^Remv")).out === "0", (await m.sh("apt-get -s autoremove")).out.slice(-400));
		await m.kill();
	},
};
