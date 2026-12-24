// SPDX-License-Identifier: 0BSD
// Check 14: an old machine gets newer packages. The image under a machine
// never changes, so an upgrade is apt on top of it: libc, systemd, bash and
// sudo with a higher version (packages.sh), over a machine that its user has
// changed. The first try is cut by a kill.
import { PACKAGES } from "./11-containers.mjs";

const APT = `d=/run/t-packages; mountpoint -q $d || { mkdir -p $d && mount -o ro /dev/disk/by-label/webpkgs $d; }
printf 'deb [trusted=yes] file:%s/upgrade ./\\n' $d >/etc/apt/sources.list.d/t-packages.list
mkdir -p /run/t-empty; export DEBIAN_FRONTEND=noninteractive
opt="-o Dir::Etc::sourcelist=/etc/apt/sources.list.d/t-packages.list -o Dir::Etc::sourceparts=/run/t-empty -o APT::Get::List-Cleanup=0 -o Dpkg::Options::=--force-confold"
apt-get $opt -q update >/dev/null; `;
const OLD = "dpkg-query -W -f '${source:Package} ${Package} ${Version}\\n' | awk '$1 ~ /^(glibc|systemd|bash|sudo)$/ && $3 !~ /\\+web1$/'";

export default {
	title: "upgrade: newer libc, systemd, bash and sudo on an old machine that its user has changed",
	async run({ t, cfg, host, Machine }) {
		if (!cfg.packages) throw new Error("this check needs --packages (images/web/system/packages.sh)");
		const mem = Math.max(cfg.mem, 768);
		const a = await Machine.start(host, { disk: "upgrade", packages: true, mem });
		await a.booted();
		const inst = await a.sh(`${PACKAGES} cron podman crun 2>&1 | tail -5`, { timeout: 900000 });
		t.ok("the old machine has cron and podman", (await a.sh("command -v cron podman")).ok, inst.out);
		// What a user changes: an edited conffile, a removed conffile, removed
		// files of the image, a service of the system and one of the user, and
		// a container with data in its own layer.
		await a.must(`printf '[Login]\\n# mine\\nHandlePowerKey=ignore\\n' >/etc/systemd/logind.conf
			rm /etc/sudo.conf /usr/bin/bashbug /usr/bin/free
			printf '[Service]\\nExecStart=/bin/sleep infinity\\n[Install]\\nWantedBy=multi-user.target\\n' >/etc/systemd/system/t14.service
			systemctl enable --now t14 >/dev/null 2>&1; loginctl enable-linger @USER@
			install -d -o @USER@ -g @USER@ @HOME@/.config @HOME@/.config/systemd @HOME@/.config/systemd/user
			printf '[Service]\\nExecStart=/bin/sleep infinity\\n[Install]\\nWantedBy=default.target\\n' >@HOME@/.config/systemd/user/t14u.service`);
		await a.must("export XDG_RUNTIME_DIR=/run/user/@UID@; systemctl --user daemon-reload; systemctl --user enable --now t14u 2>&1", { user: "@USER@" });
		const made = await a.sh(`set -e; cd /run; mkdir -p t14/bin; cp /run/kw-lower/bin/busybox t14/bin/busybox; ln -s busybox t14/bin/sh; tar -C t14 -c . | podman import - t14img >/dev/null 2>&1
			podman create --name t14 --network none t14img /bin/sh -c 'echo x >>/data; busybox wc -l </data' >/dev/null; podman start -a t14`, { timeout: 240000 });
		t.ok("a container has data in its layer", made.out === "1", `${made.out} ${made.err}`);
		await a.powerOff();

		// The first try ends with a kill in the middle of dpkg.
		const b = await a.again();
		t.ok("the machine starts again", (await b.booted()) === "running");
		await b.must(`${APT} systemd-run -q --unit=t14-apt --setenv=DEBIAN_FRONTEND=noninteractive sh -c "apt-get $opt -y dist-upgrade >/var/log/t14-apt 2>&1"`, { timeout: 240000 });
		const mid = await b.until("grep -q '^Setting up' /var/log/t14-apt", 600000);
		await b.sh("sync /var/log/t14-apt");
		await b.kill();
		// The user repairs it by hand here. guest-repair.service would hold the lock
		// of apt at the same time; check 20 has that repair.
		const c = await a.again({ append: "systemd.mask=guest-repair.timer" });
		const state = await c.booted();
		t.ok("after a kill in the middle of the upgrade the machine starts", mid && /^(running|degraded)$/.test(state), `${mid} ${state}`);
		const fix = await c.sh(`${APT} dpkg --force-confold --configure -a; apt-get $opt -y -f install; apt-get $opt -y dist-upgrade`, { timeout: 1200000 });
		t.ok("dpkg --configure -a, apt-get -f install and a second upgrade end well", fix.ok, `${fix.out.slice(-900)}\n${fix.err.slice(-300)}`);

		const look = async (m, when) => {
			t.ok(`${when}: each package has the new version`, (await m.must(OLD)) === "", (await m.sh(OLD)).out);
			t.ok(`${when}: dpkg --audit and apt-get check find nothing`, (await m.sh("dpkg --audit; apt-get check >/dev/null 2>&1 || echo apt-get check")).out === "", (await m.sh("dpkg --audit; apt-get check 2>&1 | tail -5")).out);
			// c = a conffile. The user has edited one and removed one.
			const v = await m.sh("dpkg -V $(dpkg-query -W -f '${source:Package} ${Package}\\n' | awk '$1 ~ /^(glibc|systemd|bash|sudo)$/ { print $2 }') 2>&1 | awk '{ print $NF }' | sort | uniq", { timeout: 300000 });
			t.ok(`${when}: dpkg --verify names only what the user changed`, v.out.split("\n").every((f) => ["", "/etc/systemd/logind.conf", "/etc/sudo.conf", "file)"].includes(f)),
				`${v.out}\n${(await m.sh(`for f in ${v.out.replaceAll("\n", " ")}; do ls -la $f*; md5sum $f; tail -n 2 $f; done; dpkg-query -W -f '\${Conffiles}\\n' bash; grep -n bashrc /var/log/dpkg.log /var/log/t14-apt | tail`)).out}`);
			t.ok(`${when}: the edited conffile stays, one with no change is new`, (await m.sh("grep -q '# mine' /etc/systemd/logind.conf && grep -q 'a line of the new version' /etc/systemd/journald.conf")).ok);
			t.ok(`${when}: a removed conffile stays away, and a removed file of a package with no upgrade`, (await m.sh("test ! -e /etc/sudo.conf && test ! -e /usr/bin/free")).ok);
			t.ok(`${when}: a removed file of an upgraded package is back`, (await m.sh("test -x /usr/bin/bashbug")).ok);
			t.ok(`${when}: the services of the system and of the user are active`, (await m.sh("systemctl is-active t14 cron")).out === "active\nactive" && await m.until("systemctl --user -M @USER@@ is-active t14u", 30000), (await m.sh("systemctl status t14 cron; systemctl --user -M @USER@@ status t14u")).out);
		};
		await look(c, "after the upgrade");
		t.ok("PID 1 runs the new systemd", (await c.sh("systemctl daemon-reexec; readlink /proc/1/exe")).out === "/usr/lib/systemd/systemd");
		await c.powerOff();
		const e = await a.again();
		t.ok("after a restart the state is running", (await e.booted()) === "running", (await e.sh("systemctl --failed --no-legend; journalctl -b -p warning --no-pager | tail")).out);
		await look(e, "after a restart");
		const again = await e.sh("podman start -a t14", { timeout: 180000 });
		t.ok("the container starts with its data", again.out === "2", `${again.out} ${again.err}`);
		t.ok("apt has nothing more to do", /^0 upgraded, 0 newly installed, 0 to remove/m.test((await e.sh(`${APT} apt-get $opt -y dist-upgrade`, { timeout: 240000 })).out));
		await e.kill();
	},
};
