// SPDX-License-Identifier: 0BSD
// General check 2: the disk of the user keeps its files.
export default {
	title: "disk: files stay after a stop, and after a kill with a check point before it",
	async run({ t, host, Machine }) {
		const sh = { shell: "sh" };
		let m = await Machine.start(host, { disk: "g-disk" });
		await m.ready();
		await m.must("echo one >@HOME@/g2; mkdir -p /opt/g2; echo two >/opt/g2/file; rm -f /etc/motd", sh);
		await m.mustOp("stop");
		if (!(await m.port.exited(90000))) await m.kill();
		m = await m.again();
		await m.ready();
		t.ok("after a stop: files of the user and of the system, and a removed file", (await m.sh("cat @HOME@/g2 /opt/g2/file; test ! -e /etc/motd && echo gone", sh)).out === "one\ntwo\ngone");
		// Programs replace a file of the image by a write and a rename, with
		// no sync. Then another program syncs a file of its own, and the
		// rename is on the disk. After a kill the file has the old or the new
		// text, never none.
		const list = "for f in /etc/services /etc/protocols /etc/passwd /etc/group /etc/profile; do";
		const old = (await m.must(`${list} [ ! -s $f ] || cksum $f; done`, sh)).split("\n");
		await m.must(`${list} [ ! -s $f ] || { cat $f >$f.g2; echo '# g2' >>$f.g2; mv $f.g2 $f; }; done`, sh);
		const now = (await m.must(`${list} [ ! -s $f ] || cksum $f; done; dd if=/dev/zero of=/var/tmp/g2 bs=1 count=1 conv=fsync 2>/dev/null`, sh)).split("\n");
		await m.kill();
		m = await m.again();
		await m.ready();
		const after = (await m.sh(`${list} cksum $f 2>&1; done`, sh)).out.split("\n").filter((l) => !/No such/.test(l) || old.some((o) => l.includes(o.split(" ")[2])));
		t.ok("after a kill: a file of the image that a rename has replaced has all of its old or its new text", after.length >= old.length && after.every((l) => old.includes(l) || now.includes(l)), `${old.join("; ")}\n${after.join("; ")}`);
		await m.must("echo three >@HOME@/g2", sh);
		await m.mustOp("checkpoint");
		await m.kill();
		m = await m.again();
		await m.ready();
		t.ok("after a kill: what was there at the check point", (await m.sh("cat @HOME@/g2", sh)).out === "three");
		await m.must("dd if=/dev/urandom of=@HOME@/g2-big bs=65536 count=256 2>/dev/null; cksum <@HOME@/g2-big >@HOME@/g2-sum", sh);
		await m.mustOp("stop");
		if (!(await m.port.exited(90000))) await m.kill();
		m = await m.again();
		await m.ready();
		t.ok("16 MiB of random data come back", (await m.sh("test \"$(cksum <@HOME@/g2-big)\" = \"$(cat @HOME@/g2-sum)\" && echo same", sh)).out === "same");
		await m.kill();
	},
};
