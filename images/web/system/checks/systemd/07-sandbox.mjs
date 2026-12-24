// SPDX-License-Identifier: 0BSD
// Check 7: the sandbox options of a unit do what they say. systemd skips an
// option that the kernel cannot do without an error, so each test looks at
// the effect.
const quote = (s) => `'${s.replaceAll("'", `'\\''`)}'`;
export default {
	title: "sandbox: system call filter, file system, users, network, devices",
	async run({ t, shared }) {
		const m = await shared();
		// The unit runs `script`; the test passes when the output is `want`.
		const box = async (name, props, script, want, o = {}) => {
			const r = await m.sh(`systemd-run -q --wait --pipe ${props.map((p) => `-p '${p}'`).join(" ")} bash -c ${quote(script)} 2>/dev/null`, o);
			const good = want instanceof RegExp ? want.test(r.out) : r.out === want;
			return { name, good, detail: `got ${JSON.stringify(r.out)} (exit ${r.code})` };
		};
		const ok = (r) => t.ok(r.name, r.good, r.detail);
		ok(await box("SystemCallFilter=~uname blocks uname(2)", ["SystemCallFilter=~uname", "SystemCallErrorNumber=EPERM"], "uname -r >/dev/null 2>&1 && echo open || echo blocked", "blocked"));
		ok(await box("SystemCallFilter=@system-service lets a normal program run", ["SystemCallFilter=@system-service"], "uname -s", "Linux"));
		ok(await box("ProtectSystem=strict: no write to /etc, /usr and /var", ["ProtectSystem=strict"], "for d in /etc /usr /var; do touch $d/t7 2>/dev/null && echo $d; done; echo end", "end"));
		const disk = await m.must("readlink -f /dev/disk/by-role/base");
		await m.must("touch /tmp/t7-marker; mkdir -p @HOME@ && echo x >@HOME@/t7");
		ok(await box("PrivateTmp=yes: the files of /tmp of the system are not there", ["PrivateTmp=yes"], "test -e /tmp/t7-marker && echo seen || echo hidden", "hidden"));
		ok(await box("ProtectHome=yes: /home is empty", ["ProtectHome=yes"], "test -e @HOME@/t7 && echo seen || echo hidden", "hidden"));
		ok(await box("DynamicUser=yes: a transient user with a name", ["DynamicUser=yes", "StateDirectory=t7"], "test $(id -u) -ge 61184 && test $(id -u) -le 65519 && id -un >/dev/null && touch /var/lib/t7/x && echo good", "good"));
		ok(await box("PrivateNetwork=yes: only lo", ["PrivateNetwork=yes"], "ls /sys/class/net; cat /proc/net/dev | grep -c :", /^(?!.*eth0)[\s\S]*1$/));
		ok(await box("PrivateUsers=yes: the other users are nobody", ["PrivateUsers=yes"], "stat -c %U @HOME@", "nobody"));
		ok(await box("PrivateDevices=yes: no disk node", ["PrivateDevices=yes"], `test -e ${disk} && echo seen || echo hidden; test -c /dev/null && echo null`, "hidden\nnull"));
		ok(await box("DevicePolicy=closed: a new node of a disk does not open (device program of the cgroup)", ["DevicePolicy=closed"],
			`n=$(sed s/:/\\ / /sys/class/block/${disk.slice(5)}/dev); mknod /dev/t7 b $n 2>/dev/null && head -c1 /dev/t7 >/dev/null 2>&1 && echo open || echo blocked; rm -f /dev/t7`, "blocked"));
		ok(await box("DeviceAllow=block-*: the same node opens", ["DevicePolicy=closed", `DeviceAllow=${disk} rwm`], `head -c1 ${disk} >/dev/null 2>&1 && echo open || echo blocked`, "open"));
		ok(await box("NoNewPrivileges=yes: sudo cannot get root", ["NoNewPrivileges=yes", "User=@USER@"], "sudo -n true 2>/dev/null && echo root || echo no", "no"));
		ok(await box("RestrictAddressFamilies=AF_UNIX: no IPv4 socket", ["RestrictAddressFamilies=AF_UNIX"], "python3 -I -c 'import socket; socket.socket()' 2>/dev/null && echo open || echo blocked", "blocked"));
		ok(await box("RestrictNamespaces=yes: no new namespace", ["RestrictNamespaces=yes"], "unshare -m true 2>/dev/null && echo open || echo blocked", "blocked"));
		ok(await box("MemoryDenyWriteExecute=yes: no page that is writable and executable", ["MemoryDenyWriteExecute=yes"],
			"python3 -I -c 'import mmap; mmap.mmap(-1, 4096, prot=7)' 2>/dev/null && echo open || echo blocked", "blocked"));
		ok(await box("ProtectKernelTunables=yes: /proc/sys is read-only", ["ProtectKernelTunables=yes"], "echo 1 2>/dev/null >/proc/sys/vm/swappiness && echo open || echo blocked", "blocked"));
		await m.must("systemd-run -q --unit=t7-http --working-directory=/run python3 -I -m http.server 7700 --bind 127.0.0.1; for i in $(seq 100); do curl -so /dev/null http://127.0.0.1:7700/ && break; sleep 0.1; done");
		const open = await box("IPAddressDeny=", [], "curl -so /dev/null -m 5 http://127.0.0.1:7700/ && echo open || echo blocked", "open");
		const deny = await box("IPAddressDeny=any: no IP traffic", ["IPAddressDeny=any"], "curl -so /dev/null -m 5 http://127.0.0.1:7700/ && echo open || echo blocked", "blocked");
		t.ok("the control of the next test: a unit with no IP filter reaches the server", open.good, open.detail);
		ok(deny);
		ok(await box("IPAddressDeny=any with IPAddressAllow=localhost: the loopback is open", ["IPAddressDeny=any", "IPAddressAllow=localhost"], "curl -so /dev/null -m 5 http://127.0.0.1:7700/ && echo open || echo blocked", "open"));
		ok(await box("SocketBindDeny=any: no program can listen", ["SocketBindDeny=any"], "timeout 5 python3 -I -c 'import socket; s=socket.socket(); s.bind((\"127.0.0.1\", 7701))' 2>/dev/null && echo open || echo blocked", "blocked"));
		ok(await box("RestrictNetworkInterfaces=eth0: the loopback is closed", ["RestrictNetworkInterfaces=eth0"], "curl -so /dev/null -m 5 http://127.0.0.1:7700/ && echo open || echo blocked", "blocked"));
		await m.sh("systemctl stop t7-http; rm -f /tmp/t7-marker @HOME@/t7");
	},
};
