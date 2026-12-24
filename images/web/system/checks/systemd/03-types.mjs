// SPDX-License-Identifier: 0BSD
// Check 3: each type of unit does its work.
const units = `
d=/run/systemd/system
cat >$d/t3-notify.service <<'E'
[Service]
Type=notify
NotifyAccess=all
ExecStart=/bin/sh -c 'sleep 0.3; echo up >/run/t3-notify; systemd-notify --ready --status=serving; exec sleep 1000'
E
cat >$d/t3-reload.service <<'E'
[Service]
Type=notify-reload
NotifyAccess=all
ExecStart=/bin/bash -c 'trap "systemd-notify --reloading; echo reloaded >>/run/t3-reload; systemd-notify --ready" HUP; systemd-notify --ready; while :; do sleep 0.1; done'
E
cat >$d/t3-once.service <<'E'
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c 'echo once >>/run/t3-once'
E
cat >$d/t3-watch.path <<'E'
[Path]
PathExists=/run/t3-trigger
Unit=t3-watched.service
E
cat >$d/t3-watched.service <<'E'
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/touch /run/t3-watched
E
cat >$d/run-t3\\\\x2dmnt.mount <<'E'
[Mount]
What=tmpfs
Where=/run/t3-mnt
Type=tmpfs
Options=size=1M
E
cat >$d/run-t3\\\\x2dauto.mount <<'E'
[Mount]
What=tmpfs
Where=/run/t3-auto
Type=tmpfs
E
cat >$d/run-t3\\\\x2dauto.automount <<'E'
[Automount]
Where=/run/t3-auto
E
cat >$d/t3-part.slice <<'E'
[Slice]
MemoryMax=100M
E
systemctl daemon-reload
`;
export default {
	title: "unit types: notify, notify-reload, oneshot, path, mount, automount, swap, scope, slice",
	async run({ t, shared }) {
		const m = await shared();
		await m.must(units);
		const run = async (name, script, o) => { const r = await m.sh(script, o); return t.ok(name, r.ok, `exit ${r.code}: ${r.err || r.out}`); };
		await run("notify: start waits for READY=1 and keeps the status", `systemctl start t3-notify && test -e /run/t3-notify &&
			test "$(systemctl show -P SubState t3-notify)" = running && test "$(systemctl show -P StatusText t3-notify)" = serving`);
		await run("notify-reload: reload waits for the program", `systemctl start t3-reload && systemctl reload t3-reload && grep -q reloaded /run/t3-reload && systemctl is-active t3-reload`);
		await run("oneshot with RemainAfterExit: active, and a second start runs nothing", `systemctl start t3-once && systemctl start t3-once && systemctl is-active t3-once && test "$(wc -l </run/t3-once)" = 1`);
		await run("path: the file starts the service", `systemctl start t3-watch.path && test ! -e /run/t3-watched && touch /run/t3-trigger &&
			for i in $(seq 50); do [ -e /run/t3-watched ] && exit 0; sleep 0.1; done; exit 1`);
		await run("mount: mounted and unmounted", `u='run-t3\\x2dmnt.mount'; systemctl start "$u" && findmnt -no FSTYPE /run/t3-mnt | grep -qx tmpfs && systemctl stop "$u" && ! mountpoint -q /run/t3-mnt`);
		await run("automount: the first access mounts", `u='run-t3\\x2dauto'; systemctl start "$u.automount" && ! systemctl -q is-active "$u.mount" && ls /run/t3-auto && systemctl is-active "$u.mount"`);
		await run("swap: a swap unit on the persistent disk", `f=/data/t3-swap; fallocate -l 8M $f && chmod 600 $f && mkswap $f >/dev/null && printf '[Swap]\\nWhat=%s\\n' $f >'/run/systemd/system/data-t3\\x2dswap.swap' &&
			systemctl daemon-reload && systemctl start 'data-t3\\x2dswap.swap' && grep -q $f /proc/swaps && systemctl stop 'data-t3\\x2dswap.swap' && ! grep -q $f /proc/swaps && rm $f`);
		await run("scope: systemd-run --scope puts the program in its own cgroup", `systemd-run -q --scope --unit=t3-sc cat /proc/self/cgroup | grep -q '/t3-sc.scope$'`);
		await run("slice: the limit of the slice is in the cgroup tree", `systemd-run -q --slice=t3-part.slice --unit=t3-insl sleep 30 && test "$(cat /sys/fs/cgroup/t3.slice/t3-part.slice/memory.max)" = 104857600 && systemctl stop t3-insl`);
		// Faults that podvm met with this kernel on other roots (its T-2256 and
		// T-2258): special files, and a root that stays writable.
		await run("a FIFO and a socket node work on /, /tmp and /data", `for d in /var/lib /tmp /data; do rm -f $d/t3-f $d/t3-s; mkfifo $d/t3-f && (echo through >$d/t3-f &) && read -r x <$d/t3-f && test "$x" = through &&
			python3 -I -c 'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' $d/t3-s && test -S $d/t3-s && rm $d/t3-f $d/t3-s || exit 1; done`);
		await run("ReadOnlyPaths=/: a write gives EROFS", `systemd-run -q --wait --pipe -p ReadOnlyPaths=/ sh -c 'touch /var/lib/t3-ro 2>&1; test ! -e /var/lib/t3-ro' | grep -q 'Read-only file system'`);
		await run("a file that was absent shows at once after another process makes it", `for i in $(seq 20); do test ! -e /data/t3-n$i && (touch /data/t3-n$i) && test -e /data/t3-n$i || exit 1; done; rm /data/t3-n*`);
		await m.sh("systemctl stop t3-notify t3-reload t3-once t3-watch.path t3-watched 'run-t3\\x2dauto.automount' 'run-t3\\x2dauto.mount'; rm -f /run/t3-* 2>/dev/null; rm -f /run/systemd/system/*t3*; systemctl daemon-reload");
	},
};
