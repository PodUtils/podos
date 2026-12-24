// SPDX-License-Identifier: 0BSD
// General check 6: the limit of the host for the disk (the operation space).
// A system without the ability passes with a note.
export default {
	title: "space: programs and root get \"no space left\" at the limit of the host, and the disk stays good",
	async run({ t, cfg, host, Machine }) {
		if (!cfg.machine.agent.limits.space) return t.info("this system has no operation space");
		const sh = { shell: "sh" }, MIB = 1048576;
		const avail = async (m) => Number(await m.must("stat -f -c '%a %S' / | { read -r a s; echo $((a * s)); }", sh));
		const m = await Machine.start(host, { disk: "g-space" });
		await m.ready();
		const before = await avail(m);
		const r = await m.mustOp("space 67108864");
		t.ok("avail and used are in the result", Math.abs(r.avail - 64 * MIB) < 8192 && r.used > 0, JSON.stringify(r));
		t.ok("statfs shows the limit at once, on the root too", Math.abs((await avail(m)) - 64 * MIB) < MIB, String(await avail(m)));
		const user = await m.sh("dd if=/dev/zero of=@HOME@/g6 bs=1048576 count=100 2>&1; stat -c %s @HOME@/g6", { shell: "sh", user: "@USER@" });
		const size = Number(user.out.split("\n").at(-1));
		t.ok("a program of the user gets no space left at the limit", /[Nn]o space left/.test(user.out) && size > 56 * MIB && size <= 64 * MIB, user.out);
		const root = await m.sh("dd if=/dev/zero of=/root/g6 bs=1048576 count=10 2>&1; sync; stat -c %s /root/g6", sh);
		t.ok("root gets no space left too", /[Nn]o space left/.test(root.out), root.out);
		// What is in the cache is written later. Many small files, then a sync:
		// the file system must have room for its own blocks.
		await m.must("rm -f @HOME@/g6 /root/g6; sync", sh);
		// A service that starts beside this check can take 4 MiB at once: journald
		// asks for 8 MiB for each new file, and ext4 gives it what is left.
		let same = 0;
		for (let last = "", i = 0; same < 6 && i < 120; i++) {
			const now = await m.must("stat -f -c %f /data", sh);
			same = now === last ? same + 1 : 0;
			last = now;
			await new Promise((r) => setTimeout(r, 500));
		}
		t.ok("the disk comes to rest", same === 6);
		await m.mustOp("space 4194304");
		const small = await m.sh("mkdir /root/g6d; i=0; while [ $i -lt 3000 ]; do i=$((i + 1)); echo $i-abcdefghijklmnop >/root/g6d/$i || break; done 2>/dev/null; echo $i; sync; echo sync-$?; bad=0; for f in /root/g6d/*; do n=${f##*/}; [ \"$(cat $f)\" = $n-abcdefghijklmnop ] || [ $n = $i ] || bad=$((bad + 1)); done; echo bad-$bad", { shell: "sh", timeout: 240000 });
		t.ok("small files until the limit, then a sync: what a program could write is whole", /sync-0/.test(small.out) && /bad-0/.test(small.out) && Number(small.out.split("\n")[0]) < 3000,
			`${small.out}\n${(await m.sh("find /data -type f -size +2000k -mmin -1 -exec ls -ls {} + | head -8; stat -f -c '%f of %b free' /data; cat /sys/fs/ext4/*/reserved_clusters", sh)).out}`);
		const state = "grep -E ' (/data|/) ' /proc/mounts | cut -d' ' -f4 | cut -d, -f1; dmesg | grep -iE 'EXT4-fs (error|warning)|delayed block allocation failed|I/O error' | head -5; cat /sys/fs/ext4/*/errors_count";
		const s = await m.sh(state, sh);
		t.ok("the file system has no error and is writable", s.out === "rw\nrw\n0", s.out);
		await m.must("rm -r /root/g6d; sync", sh);
		await m.mustOp("space none");
		t.ok("none ends the limit", Math.abs((await avail(m)) - before) < 32 * MIB, `${before} ${await avail(m)}`);
		await m.mustOp("stop");
		if (!(await m.port.exited(90000))) await m.kill();
		const b = await m.again({ append: `bunix.free=${32 * MIB}` });
		const booted = await b.ready();
		t.ok("a cold boot with bunix.free has the limit, and the disk was clean", booted.ok && Math.abs((await avail(b)) - 32 * MIB) < 8 * MIB && !(await b.sh("dmesg | grep -i 'recovery'", sh)).ok, `${JSON.stringify(booted)} ${await avail(b)} ${(await b.sh("dmesg | grep -i ext4", sh)).out}`);
		const line = await b.must(`printf 'f 16777216\\n' | ${cfg.machine.agent.path} serve`, sh);
		t.ok("serve: f sets the limit", JSON.parse(line).ok && Math.abs(JSON.parse(line).avail - 16 * MIB) < 8192, line);
		await b.kill();
	},
};
