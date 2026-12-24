// SPDX-License-Identifier: 0BSD
// Check 8: sessions of users: the console of the page and SSH.
export default {
	title: "sessions: the console login, loginctl, systemctl --user, sudo, SSH",
	async run({ t, cfg, host, Machine, shared }) {
		const { user: account, console: tty } = cfg.machine;
		// What a new user sees first: the kernel says nothing, then one line, then the prompt.
		const n = await Machine.start(host, { disk: "first-login" });
		await n.ready();
		const hello = "Welcome to your Linux\\. Type help for a few first steps\\.\\n[^\\n]*[$]";
		const plain = async () => (await n.console()).replace(/\x1b[\]P][^\x07\x1b]*(\x07|\x1b\\)|\x1b\[[0-9;?!]*[a-zA-Z]|\x1b[78]/g, "").replaceAll("\r", "").trim();
		const shows = async (from, re) => {
			let x = "";
			for (let i = 0; i < 120 && !re.test(x); i++) { x = (await plain()).slice(from).trim(); await new Promise((r) => setTimeout(r, 250)); }
			return x;
		};
		const first = await shows(0, /[$]$/);
		t.ok("the terminal shows one friendly line and the prompt", new RegExp(`^${hello}$`).test(first), JSON.stringify(first.slice(0, 600)));
		await n.port.write("exit\r");
		const next = await shows((await plain()).length > first.length ? first.length : 0, /logout\n[^]*[$]$/);
		t.ok("the next login shows the same, and not when the last one was", new RegExp(`logout\\s+${hello}$`).test(next), JSON.stringify(next.slice(0, 600)));
		const steps = await n.sh("bash -ic help 2>/dev/null; bash -ic 'help cd' 2>/dev/null | head -1", { user: "@USER@" });
		t.ok("help shows the first steps, and help NAME a command of bash", steps.out.startsWith("First steps") && /\ncd: cd /.test(steps.out) && !/@[A-Z]+@/.test(steps.out), steps.out.slice(-600));
		await n.kill();
		const m = await shared();
		const user = "XDG_RUNTIME_DIR=/run/user/@UID@ ";
		t.ok("the console logs the user in", await m.until("loginctl list-sessions --no-legend | grep -q ' @USER@ .*@CONSOLE@'", 60000), (await m.console()).slice(-500));
		await m.port.write("tty; id -un; echo m-$((40 + 2))\r");
		await m.until("false", 1500);
		let text = "";
		for (let i = 0; i < 40 && !/m-42/.test(text); i++) { text = await m.console(); await new Promise((r) => setTimeout(r, 250)); }
		t.ok("the shell of the console answers, as the user on it", new RegExp(`/dev/${tty}\\s*${account.name}\\s+m-42`).test(text.replace(/\x1b\][^\x07\x1b]*(\x07|\x1b\\)|\x1b\[[0-9;?]*[a-zA-Z]/g, "").replaceAll("\r", "")), text.slice(-500));
		const s = await m.must("loginctl show-session $(loginctl list-sessions --no-legend | awk '$3 == \"@USER@\" && /@CONSOLE@/ { print $1; exit }') -p Name -p TTY -p State -p Type -p Service");
		await m.port.write("systemctl restart systemd-jour\t");
		// The bell of an ambiguous completion comes before the text.
		let line = "";
		for (let i = 0; i < 120 && !line.includes("restart systemd-journal"); i++) {
			await new Promise((r) => setTimeout(r, 250));
			line = (await m.console()).split("m-42").pop().replace(/[\x00-\x1f]/g, "");
		}
		t.ok("TAB completes the name of a unit", line.includes("restart systemd-journal"), line.slice(-300));
		await m.port.write("\x03");
		t.ok("the session has its user, terminal and state", s.includes(`Name=${account.name}`) && s.includes(`TTY=${tty}`) && s.includes("State=active"), s);
		t.ok("user@@UID@.service is active", (await m.sh("systemctl is-active user@@UID@.service")).out === "active");
		const u = await m.sh(`${user} systemctl --user is-system-running --wait`, { user: "@USER@" });
		t.ok("systemctl --user is-system-running is running", u.out === "running", u.out + u.err + (await m.sh(`${user} systemctl --user --failed --no-legend`, { user: "@USER@" })).out);
		// newuidmap needs its file capability or its setuid bit. Without it no
		// container of the user starts.
		if ((await m.sh("command -v newuidmap")).ok) {
			const map = await m.sh("unshare --user --map-root-user --map-auto cat /proc/self/uid_map", { user: "@USER@" });
			t.ok("a program of the user gets the range of user ids of /etc/subuid", map.ok && map.out.split("\n").length === 2, map.err || map.out);
		} else t.info("the range of user ids", "no newuidmap here: it comes with podman");
		const timer = await m.sh(`export ${user}; rm -f ~/t8; systemd-run --user -q --on-active=1s --timer-property=AccuracySec=100ms touch "$HOME/t8"; for i in $(seq 100); do [ -e ~/t8 ] && rm ~/t8 && echo fired && exit; sleep 0.1; done`, { user: "@USER@" });
		t.ok("a timer of the user fires", timer.out === "fired", timer.err || timer.out);
		t.ok("the user has a D-Bus session bus", (await m.sh(`${user} busctl --user --no-pager list | grep -q org.freedesktop.systemd1`, { user: "@USER@" })).ok);
		t.ok("the out-of-memory killer spares the session server, not its programs",
			(await m.sh("echo $(cat /proc/$(pgrep -o kwtty)/oom_score_adj) $(cat /proc/self/oom_score_adj)")).out === "-1000 0", (await m.sh("pgrep -a kwtty; cat /proc/$(pgrep -o kwtty)/oom_score_adj /proc/self/oom_score_adj")).out);
		t.ok("sudo gives root", (await m.sh("sudo -n id -un", { user: "@USER@" })).out === "root");
		t.ok("SSH does not listen", !(await m.sh("ss -Hltn 'sport = :22' | grep -q .")).ok);
		await m.must("ls /etc/ssh/ssh_host_* 2>/dev/null && exit 1; systemctl start ssh.socket 2>/dev/null || systemctl start sshd.service");
		await m.must("mkdir -p -m 700 ~/.ssh && ssh-keygen -q -t ed25519 -N '' -f ~/.ssh/t8 && cat ~/.ssh/t8.pub >>~/.ssh/authorized_keys", { user: "@USER@" });
		const ssh = await m.sh("ssh -q -i ~/.ssh/t8 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null @USER@@127.0.0.1 'loginctl show-session $XDG_SESSION_ID -p Service -p Remote --value | paste -sd,'", { user: "@USER@" });
		t.ok("SSH: a login over SSH is a session", /sshd/.test(ssh.out) && /yes/.test(ssh.out), ssh.err || ssh.out);
		t.ok("the host keys were made at the first start of SSH", (await m.sh("ls /etc/ssh/ssh_host_ed25519_key")).ok);
		await m.sh("systemctl stop ssh.socket ssh.service sshd.service 2>/dev/null; rm -rf @HOME@/.ssh; rm -f /etc/ssh/ssh_host_*");
	},
};
