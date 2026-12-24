// SPDX-License-Identifier: 0BSD
// General check 8: the host asks which work needs the guest to stay awake.
export default {
	title: "jobs: programs, network waits and timers that need the guest to stay awake",
	async run({ t, cfg, host, Machine }) {
		const sh = { shell: "sh" };
		const m = await Machine.start(host, { disk: "g-jobs" });
		try {
			await m.ready();
			await m.type("echo a-$((40 + 2))", /a-42/, 60000);
			const jobs = async () => JSON.parse(await m.must(`echo j | ${cfg.machine.agent.path} serve`, sh)).jobs;
			const has = (list, name, why) => list.some((j) => j.name === name && j.why === why);
			const quiet = await jobs();
			t.ok("nobody works: the list is empty", quiet.length === 0, JSON.stringify(quiet));
			await m.type("sleep 500", /sleep 500/);
			await m.until("false", 1000, sh);
			let now = await jobs();
			t.ok("sleep in the terminal is a timer", has(now, "sleep", "timer") && now.length === 1, JSON.stringify(now));
			await m.port.write("\x03");
			await m.type("(while :; do :; done) & echo b-$((40 + 2))", /b-42/);
			now = await jobs();
			t.ok("a loop in the background is running", now.some((j) => j.why === "running"), JSON.stringify(now));
			await m.type("kill %1; cat", /cat/);
			await m.until("false", 1000, sh);
			now = await jobs();
			t.ok("a program that waits for the terminal is not in the list", now.length === 0, JSON.stringify(now));
			await m.port.write("\x04");
			if (cfg.machine.checks.includes("systemd")) {
				// epoll_pwait with the limit -1 in a whole register, as Go programs call it.
				await m.must("systemd-run -q --unit=g8-minus python3 -I -c 'import ctypes, select; e = select.epoll(); b = ctypes.create_string_buffer(64); ctypes.CDLL(None).syscall(22, e.fileno(), b, 1, ctypes.c_long(-1), None, 8)'");
				const minusPid = Number(await m.must("systemctl show -p MainPID --value g8-minus"));
				if (!await m.until(`grep -q '^22 ' /proc/${minusPid}/syscall`, 60000, sh)) throw new Error("g8-minus did not enter epoll_pwait");
				const call = (await m.must("cat /proc/$(systemctl show -p MainPID --value g8-minus)/syscall", sh)).split(" ");
				now = await jobs();
				t.ok("a time limit of -1 in 64 bits does not end the answer", call[0] === "22" && call[4] === "0xffffffffffffffff" && now.length === 0, `${call} ${JSON.stringify(now)}`);
				await m.must("systemctl stop g8-minus");
				await m.must("systemd-run -q --unit=g8-own sleep 600 && systemd-run -q --unit=g8-net python3 -I -c 'import socket; s=socket.socket(); s.bind((\"127.0.0.1\",7801)); s.listen(); c=socket.create_connection((\"127.0.0.1\",7801)); a,_=s.accept(); a.recv(1)'");
				const netPid = Number(await m.must("systemctl show -p MainPID --value g8-net"));
				if (!await m.until(`grep -q '^207 ' /proc/${netPid}/syscall`, 60000, sh)) throw new Error("g8-net did not enter recvfrom");
				now = await jobs();
				t.ok("a service that the user added counts, also when it waits for a connection", has(now, "sleep", "timer") && now.some((j) => j.pid === netPid && j.why === "network"), JSON.stringify(now));
				await m.must("systemctl stop g8-own g8-net");
				now = await jobs();
				t.ok("the services of the image do not count", now.length === 0, JSON.stringify(now));

				const user = "runuser -u @USER@ -- env XDG_RUNTIME_DIR=/run/user/@UID@ ";
				for (const [prefix, manager, unit] of [
					["", "/run/systemd", "g8-alarm"],
					[user, "/run/user/@UID@/systemd", "g8-user-alarm"],
				]) {
					const mode = prefix ? "--user " : "";
					const ctl = `${prefix}systemctl ${mode}`;
					const timer = `${unit}.timer`;
					await m.must(`${prefix}systemd-run ${mode}-q --unit=${unit} --on-active=600s /bin/true`);
					const state = await m.must(`${ctl}show ${timer} -p ActiveState -p SubState -p FragmentPath -p Transient`);
					t.ok(`${timer} is waiting`, state.split("\n").includes("SubState=waiting"), state);
					now = await jobs();
					const found = now.some((j) => j.pid === 0 && j.name === timer && j.why === "timer");
					let detail = JSON.stringify(now);
					if (!found) {
						const files = await m.sh(`find ${manager}/units ${manager}/transient -maxdepth 1 \\( -name '*${unit}*' -o -lname '*${unit}*' \\) -printf '%y %p -> %l\\n'`, sh);
						detail += `\n${state}\n${files.out}\n${files.err}`;
					}
					t.ok(`${timer} counts as a timer without a process`, found, detail);
					await m.must(`${ctl}stop ${timer}`);
					now = await jobs();
					t.ok(`${timer} leaves the list after stop`, !now.some((j) => j.name === timer), JSON.stringify(now));
				}

				const timerDir = "/run/user/@UID@/systemd/user";
				const template = timerDir + "/g8-instance@";
				const instance = "g8-instance@work.timer";
				await m.must(`set -e
${user}mkdir -p ${timerDir}
printf '%s\n' '[Timer]' 'OnActiveSec=600s' | ${user}tee ${template}.timer >/dev/null
printf '%s\n' '[Service]' 'ExecStart=/bin/true' | ${user}tee ${template}.service >/dev/null
${user}systemctl --user daemon-reload
${user}systemctl --user start ${instance}`);
				const substate = await m.must(`${user}systemctl --user show ${instance} -p SubState --value`);
				if (substate !== "waiting") throw new Error(`${instance} entered ${substate}`);
				now = await jobs();
				t.ok("a runtime user timer template reports its waiting instance", has(now.filter((j) => j.pid === 0), instance, "timer"), JSON.stringify(now));
				await m.must(`${user}systemctl --user stop ${instance}`);
				now = await jobs();
				t.ok("the stopped instance leaves the list while its template exists", !now.some((j) => j.name === instance), JSON.stringify(now));
				await m.must(`${user}rm ${template}.timer ${template}.service && ${user}systemctl --user daemon-reload`);

				for (const [unit, script, why] of [
					["g8-long", "import asyncio; asyncio.run(asyncio.sleep(600))", "timer"],
					["g8-udp", "import socket; s=socket.socket(type=socket.SOCK_DGRAM); s.bind((\"127.0.0.1\",0)); s.recvfrom(1)", "network"],
					["g8-short", "import asyncio\nwhile True: asyncio.run(asyncio.sleep(2))", ""],
				]) {
					await m.must(`systemd-run -q --unit=${unit} python3 -I -c '${script}'`);
					const pid = Number(await m.must(`systemctl show ${unit} -p MainPID --value`));
					if (!Number.isSafeInteger(pid) || pid <= 1) throw new Error(`${unit} has no main process`);
					// Wait for Python to finish startup and enter the wait we are testing.
					const call = unit === "g8-udp" ? "207" : "(22|441)";
					const waiting = await m.until(`grep -Eq '^${call} ' /proc/${pid}/syscall`, 60000, sh);
					t.ok(`${unit} entered its wait`, waiting, (await m.sh(`cat /proc/${pid}/syscall`, sh)).out);
					now = await jobs();
					if (why) {
						t.ok(`${unit} counts as ${why}`, now.some((j) => j.pid === pid && j.why === why), JSON.stringify(now));
					} else {
						await m.must(`systemctl is-active --quiet ${unit}`);
						t.ok("a two-second event loop wait leaves the list empty", now.length === 0, JSON.stringify(now));
					}
					await m.must(`systemctl stop ${unit}`);
				}
			}
			const at = performance.now();
			await jobs();
			t.info("one request with the start of the program", `${Math.round(performance.now() - at)} ms`);
		} finally {
			await m.kill();
		}
	},
};
