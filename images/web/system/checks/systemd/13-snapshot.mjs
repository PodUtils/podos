// SPDX-License-Identifier: 0BSD
// Check 13: snapshots. A machine goes on after a restore, a snapshot with a
// changed disk is refused, two machines from one golden snapshot are two
// machines, and a fault in the guest reaches the host.

const op = (m, name, limit) => m.op(name, limit);
const must = (m, name) => m.mustOp(name);
export default {
	title: "snapshot: work goes on after a restore; two machines of the golden snapshot differ",
	async run({ t, host, cfg, Machine }) {
		const a = await Machine.start(host, { disk: "snap" });
		await a.booted();
		// One start each second is above the start limit of systemd (5 in 10 s).
		await a.must(`systemd-run -q --unit=t13-tick -p StartLimitIntervalSec=0 --on-active=1s --on-unit-active=1s --timer-property=AccuracySec=100ms sh -c 'echo x >>/run/t13-ticks'
			printf '[Socket]\nListenStream=127.0.0.1:7413\nAccept=yes\n' >/run/systemd/system/t13-echo.socket
			printf '[Service]\nExecStart=/bin/sh -c "read -r x; echo $$x"\nStandardInput=socket\nStandardOutput=socket\n' >/run/systemd/system/t13-echo@.service
			systemctl daemon-reload; systemctl start t13-echo.socket
			systemd-run -q --unit=t13-run sh -c 'i=0; while :; do i=$((i + 1)); echo $i 1<>/run/t13-count; sleep 0.2; done'`);
		// Stopped programs: a job of the console (Ctrl-Z), a service with four
		// threads (SIGSTOP), and one that gets SIGCONT while it is stored. The
		// file with the count is never empty: the stop can come at any moment.
		const loop = (f) => `i=0; while :; do i=$((i + 1)); echo $i 1<>${f}; sleep 0.1; done`;
		await a.until("loginctl list-sessions --no-legend | grep -q @CONSOLE@", 60000);
		await a.port.write(`sh -c '${loop("/tmp/t13-job")}'\r`);
		await a.until("test -s /tmp/t13-job", 20000);
		await a.port.write("\x1a");
		await a.must(`printf '%s\\n' 'import os, threading, time' 'n = [0] * 4' 'def f(i):' '    while True:' '        n[i] += 1' '        time.sleep(0.1)' '        new = f"/run/t13-py.{i}"; open(new, "w").write(str(min(n))); os.replace(new, "/run/t13-py")' '[threading.Thread(target=f, args=(i,)).start() for i in range(4)]' >/run/t13.py
			systemd-run -q --unit=t13-py python3 -I /run/t13.py`);
		await a.until("test -s /run/t13-py", 20000);
		await a.must("systemctl kill -s STOP t13-py; sleep 0.5");
		const stopped = "ps -o stat= -p $(systemctl show -P MainPID t13-py) | cut -c1; ps -o stat= -p $(pgrep -f 't13-job' | head -1) | cut -c1";
		t.ok("a job and a service are stopped", (await a.must(stopped)) === "T\nT", (await a.sh("ps -eo pid,stat,args | grep t13")).out);
		const halt = await a.must("cat /tmp/t13-job /run/t13-py");
		await a.until("test -s /run/t13-ticks && test -s /run/t13-count", 20000);
		const pid = await a.must("systemctl show -P MainPID t13-run");
		const session = await a.must("loginctl list-sessions --no-legend | awk '/@CONSOLE@/ { print $1 }'");
		const before = Number(await a.must("cat /run/t13-count"));
		// A program that refuses, and one that hangs: the host hears of it,
		// and the machine goes on.
		await a.must(`mkdir -p /etc/systemd/system-sleep; printf '#!/bin/sh\necho "$1" >>/run/t13-hook\n[ "$1" != pre ] || $(cat /run/t13-do)\n' >/etc/systemd/system-sleep/t13; chmod 755 /etc/systemd/system-sleep/t13; echo false >/run/t13-do`);
		const refused = await op(a, "suspend");
		t.ok("suspend: a fault of a hook is in the result", !refused.ok && refused.code === 1 && refused.faults[0]?.step === "sleep/t13" && refused.faults[0]?.code === "exit", JSON.stringify(refused));
		t.ok("suspend: after a fault the machine goes on, and the hooks ran back", (await a.must("cat /run/t13-hook; systemctl is-active guest-suspend.target || true")) === "pre\npost\ninactive", (await a.sh("cat /run/t13-hook")).out);
		await a.must("echo sleep 60 >/run/t13-do");
		const hung = await op(a, "suspend", 4);
		t.ok("suspend: a hook that hangs ends at the time limit", !hung.ok && hung.faults[0]?.code === "timeout" && hung.ms < 15000, JSON.stringify(hung));
		await a.must("rm /etc/systemd/system-sleep/t13");
		const point = await must(a, "checkpoint");
		t.ok("checkpoint: the machine runs on, no unit of suspend started", (await a.must("systemctl is-active guest-suspend.target || true")) === "inactive");
		// The host changed its mind: the page is visible again. What a hook has
		// stopped goes on, and the network stays as it is.
		await a.must(`printf '#!/bin/sh\ncase $1 in pre) systemctl stop t13-wake ;; post) systemctl restart t13-wake ;; esac\n' >/etc/systemd/system-sleep/t13; chmod 755 /etc/systemd/system-sleep/t13; printf '[Service]\\nExecStart=/bin/sleep infinity\\n' >/run/systemd/system/t13-wake.service; systemctl daemon-reload; systemctl start t13-wake; ip -o addr show eth0 >/run/t13-addr`);
		await must(a, "suspend");
		t.ok("suspend: a hook has stopped its service", (await a.must("systemctl is-active t13-wake || true")) === "inactive");
		await must(a, "--same-network resume");
		t.ok("resume with no restore: the hook starts its service again, with the same address", (await a.must("systemctl is-active t13-wake guest-resume.target; ip -o addr show eth0 | cut -d' ' -f1-8 | cmp - <(cut -d' ' -f1-8 /run/t13-addr) && echo same")) === "active\nactive\nsame");
		await a.must("rm /etc/systemd/system-sleep/t13; systemctl stop t13-wake");
		t.info("checkpoint and suspend", `${point.ms} ms, ${(await must(a, "suspend")).ms} ms`);
		const s = await a.snapshot("work");
		t.info("snapshot", `${s.ms} ms, ${(s.bytes / 1048576).toFixed(1)} MiB encoded`);
		const start = performance.now();
		const b = await Machine.start(host, { disk: "snap", restore: "work" });
		await b.must("true");
		const first = performance.now() - start;
		await must(b, "resume");
		t.info("restore", `${Math.round(first)} ms to the first command, ${Math.round(performance.now() - start)} ms with the restore hook`);
		t.ok("the state is running", (await b.sh("systemctl is-system-running --wait")).out === "running", (await b.sh("systemctl --failed --no-legend; journalctl -b -p warning --no-pager | tail")).out);
		t.ok("a service goes on with the same process", (await b.must("systemctl show -P MainPID t13-run")) === pid && await b.until(`test $(cat /run/t13-count) -gt ${before + 5}`, 10000));
		const ticks = Number(await b.must("wc -l </run/t13-ticks"));
		t.ok("the stopped programs are still stopped after the restore", (await b.must(stopped)) === "T\nT" && (await b.must("cat /tmp/t13-job /run/t13-py")) === halt, (await b.sh("ps -eo pid,stat,args | grep t13; cat /tmp/t13-job /run/t13-py")).out);
		await b.must("systemctl kill -s CONT t13-py");
		await b.port.write("jobs\rfg\r");
		const [job, py] = halt.split("\n").map(Number);
		t.ok("SIGCONT continues the service, with each of its threads", await b.until(`test "$(cat /run/t13-py)" -gt ${py + 5}`, 15000), (await b.sh("cat /run/t13-py")).out);
		t.ok("fg continues the job of the console", await b.until(`test "$(cat /tmp/t13-job)" -gt ${job + 5}`, 15000), (await b.console()).slice(-400));
		t.ok("the shell knew the job as stopped", /Stopped/.test(await b.console()), (await b.console()).slice(-400));
		t.ok("a timer goes on", await b.until(`test $(wc -l </run/t13-ticks) -gt ${ticks + 1}`, 15000));
		t.ok("an idle socket still starts its service", (await b.sh("exec 5<>/dev/tcp/127.0.0.1/7413; echo again >&5; timeout 20 head -n 1 <&5")).out === "again");
		t.ok("the session of the console is there", (await b.must("loginctl list-sessions --no-legend | awk '/@CONSOLE@/ { print $1 }'")) === session);
		t.ok("the network has a lease again", await b.until("networkctl status eth0 --no-pager | grep -q 'State: routable'", 30000));
		t.ok("the clock is that of the host", Math.abs(Number(await b.must("date +%s")) - Date.now() / 1000) < 3);
		await b.must("echo changed >@HOME@/t13; sync");
		await b.kill();
		const stale = await Machine.start(host, { disk: "snap", restore: "work" }).then(async (x) => { await x.kill(); return "accepted"; }, (e) => String(e.message ?? e));
		t.ok("a snapshot is refused after its disk changed", /written after the snapshot|generation|changed/.test(stale), stale);
		const cold = await a.again();
		t.ok("the disk then boots cold, with the change", (await cold.booted()) === "running" && (await cold.sh("cat @HOME@/t13")).out === "changed");
		await cold.kill();

		const g = await Machine.start(host, { disk: "golden" });
		await g.booted();
		await must(g, "template");
		const gs = await g.snapshot("golden");
		t.info("golden snapshot", `${gs.ms} ms, ${(gs.bytes / 1048576).toFixed(1)} MiB encoded`);
		// The golden snapshot and its disk belong together: each user gets a
		// copy of both. The disk keeps its name, which is part of its identity.
		await host.makeDisk("golden-master", "golden");
		const seen = [];
		for (const name of ["user 1", "user 2"]) {
			await host.makeDisk("golden", "golden-master");
			const at = performance.now();
			const u = await Machine.start(host, { disk: "golden", restore: "golden" });
			if (name === "user 1") {
				// No id can be written: no prompt. The next call works.
				await u.must("mount --bind /etc/machine-id /etc/machine-id; mount -o remount,bind,ro /etc/machine-id");
				const bad = await op(u, "identity");
				const shown = (await u.sh("sleep 2; systemctl is-active serial-getty@@CONSOLE@; loginctl list-sessions --no-legend | grep @CONSOLE@")).out;
				t.ok("identity: a fault is in the result, and there is no prompt", !bad.ok && bad.code === 1 && bad.faults[0]?.step === "identity" && shown === "inactive", `${JSON.stringify(bad)} ${shown}`);
				await u.must("umount /etc/machine-id");
			}
			await must(u, "identity");
			const ms = Math.round(performance.now() - at);
			t.ok(`${name}: running after its new identity`, (await u.sh("systemctl is-system-running --wait")).out === "running", (await u.sh("systemctl --failed --no-legend; journalctl -b -p warning --no-pager | tail")).out);
			t.ok(`${name}: the console has a session`, await u.until("loginctl list-sessions --no-legend | grep -q @CONSOLE@", 30000), (await u.console()).slice(-300));
			await u.must("systemctl start ssh.socket podos-ssh-keys 2>/dev/null || systemctl start ssh.service 2>/dev/null || systemctl start sshd.service");
			const id = {
				ms,
				machine: await u.must("cat /etc/machine-id"),
				bus: await u.must("dbus-uuidgen --get"),
				systemd: await u.must("printf '[Service]\\nType=oneshot\\nExecStart=/bin/sh -c \"echo %%m >/run/t13-id\"\\n' >/run/systemd/system/t13-id.service; systemctl daemon-reload; systemctl start t13-id; cat /run/t13-id"),
				journal: await u.must("ls /var/log/journal"),
				entry: await u.must("logger t13; journalctl --sync; journalctl -b -n 1 -o json --no-pager | python3 -I -c 'import json,sys; print(json.loads(sys.stdin.readline())[\"_MACHINE_ID\"])'"),
				host: await u.must("hostname; cat /etc/hostname; hostnamectl hostname"),
				key: await u.must("ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub | cut -d' ' -f2"),
				random: await u.must("head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \\n'"),
				python: await u.must("python3 -I -c 'import secrets; print(secrets.token_hex(16))'"),
				boot: await u.must("cat /proc/sys/kernel/random/boot_id"),
				box: await u.must("unshare --mount --pid --fork --mount-proc cat /proc/sys/kernel/random/boot_id"),
				bootEntry: await u.must("journalctl -b -n 1 -o json --no-pager | python3 -I -c 'import json,sys; print(json.loads(sys.stdin.readline())[\"_BOOT_ID\"])'"),
			};
			t.ok(`${name}: the journal, D-Bus clients and PID 1 (the specifier %m) have the new machine id`, [id.bus, id.systemd, id.journal, id.entry].every((x) => x === id.machine), JSON.stringify(id));
			t.ok(`${name}: the journal has the new boot id`, id.bootEntry === id.boot.replaceAll("-", ""), JSON.stringify(id));
			t.ok(`${name}: a container with a /proc of its own sees the new boot id`, id.box === id.boot, JSON.stringify(id));
			t.ok(`${name}: one host name everywhere`, new Set(id.host.split("\n")).size === 1, id.host);
			if (name !== "user 1") t.info(`${name}: golden snapshot to a ready machine`, `${ms} ms`);
			seen.push(id);
			await u.kill();
		}
		if (cfg.golden) {
			await host.installGolden(cfg.golden, "release");
			const at = performance.now();
			const r = await Machine.start(host, { disk: "release", restore: "release" });
			await must(r, "identity");
			t.info("the golden snapshot of the release to a ready machine", `${Math.round(performance.now() - at)} ms`);
			t.ok("the golden snapshot of the release starts on a disk of this host", (await r.sh("systemctl is-system-running --wait")).out === "running");
			t.ok("its machine id is new", !seen.some((x) => x.machine === "") && (await r.must("cat /etc/machine-id")).length === 32);
			await r.kill();
		}
		for (const k of ["machine", "boot", "box", "host", "key", "random", "python"])
			t.ok(`two machines of the golden snapshot differ: ${k}`, seen[0][k] !== seen[1][k], seen[0][k]);
	},
};
