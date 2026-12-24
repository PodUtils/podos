// SPDX-License-Identifier: 0BSD
// Check 6: the limits of a unit hold.
export default {
	title: "cgroups: MemoryMax=, CPUQuota=, CPUWeight=, TasksMax=, AllowedCPUs=, IOWriteBandwidthMax=",
	async run({ t, shared }) {
		const m = await shared();
		t.info("controllers", await m.must("cat /sys/fs/cgroup/cgroup.controllers"));
		const mem = await m.sh(`systemd-run -q --wait --unit=t6-mem -p MemoryMax=64M -p MemorySwapMax=0 python3 -I -c 'b=bytearray(200<<20); print(len(b))'; systemctl show -P Result t6-mem; journalctl -b -u t6-mem --no-pager | tail -3; systemctl reset-failed t6-mem`);
		t.ok("MemoryMax=64M: a program that takes 200 MiB is killed (oom-kill)", mem.out.includes("oom-kill") && !mem.out.includes("209715200"), mem.out + mem.err);
		const small = await m.sh(`systemd-run -q --wait --pipe -p MemoryMax=64M python3 -I -c 'b=bytearray(20<<20); print(len(b))'`);
		t.ok("MemoryMax=64M: a program that takes 20 MiB runs", small.out === "20971520", small.err);
		// One device for each GiB: half of the memory, whatever the size of the machine.
		const zram = await m.must("cat /sys/module/zswap/parameters/enabled; awk '/^MemTotal/ { print $2 }' /proc/meminfo; swapon --show=NAME,SIZE --bytes --noheadings");
		const [zswap, total, ...swaps] = zram.split("\n"), part = swaps.reduce((n, l) => n + Number(l.trim().split(/\s+/)[1]), 0) / 1024 / Number(total);
		t.ok("zswap is off, and all swap is zram, half as large as the memory", zswap === "N" && swaps.length > 0 && swaps.every((l) => l.startsWith("/dev/zram")) && part > 0.45 && part < 0.55, `${part} ${zram}`);
		const swap = await m.sh(`systemd-run -q --wait --pipe -p MemoryMax=64M python3 -I -c 'b=bytearray(b"x")*(120<<20); print(len(b), sum(b[::4096]))'; swapon --show=NAME,SIZE,USED --noheadings`, { timeout: 180000 });
		t.ok("MemoryMax=64M with swap: a program that takes 120 MiB is swapped and ends by itself", swap.out.startsWith("125829120 3686400"), swap.out + swap.err);
		const quota = await m.sh(`s=$(date +%s%N); systemd-run -q --wait -p CPUQuota=20% --unit=t6-cpu -p RemainAfterExit=no sh -c 'timeout 6 sh -c "while :; do :; done"; cat /sys/fs/cgroup/system.slice/t6-cpu.service/cpu.stat >/run/t6-cpu'; e=$(date +%s%N)
			awk -v w=$((e - s)) '/^usage_usec/ { u = $2 } /^nr_throttled/ { n = $2 } END { printf "%.3f %d\\n", u * 1000 / w, n }' /run/t6-cpu`);
		const [share, throttled] = quota.out.split(" ").map(Number);
		t.ok("CPUQuota=20%: a busy loop gets 10 to 25% of one CPU, and cpu.stat counts throttled periods", share > 0.1 && share < 0.25 && throttled > 0, quota.out + quota.err);
		t.info("CPUQuota=20%", `share ${share}, throttled periods ${throttled}`);
		const weight = await m.sh(`for w in 100 300; do systemd-run -q --unit=t6-w$w -p CPUWeight=$w -p AllowedCPUs=0 sh -c 'while :; do :; done'; done; sleep 6
			for w in 100 300; do awk '/^usage_usec/ { print $2 }' /sys/fs/cgroup/system.slice/t6-w$w.service/cpu.stat; done; systemctl stop t6-w100 t6-w300`, { timeout: 60000 });
		const [low, high] = weight.out.split("\n").map(Number);
		t.ok("CPUWeight= 300 against 100: 2 to 4 times the CPU time", high / low > 2 && high / low < 4, `${weight.out} ${weight.err}`);
		t.info("CPUWeight= 300 against 100", `${(high / low).toFixed(2)} times`);
		const tasks = await m.sh(`systemd-run -q --wait --pipe --unit=t6-tasks -p TasksMax=5 bash -c 'for i in $(seq 12); do sleep 3 & done; cat /sys/fs/cgroup/system.slice/t6-tasks.service/pids.events' 2>&1`);
		t.ok("TasksMax=5: more forks fail", /max [1-9]/.test(tasks.out) || /Resource temporarily unavailable/.test(tasks.out), tasks.out);
		const cpus = await m.sh(`systemd-run -q --wait --pipe -p AllowedCPUs=0 sh -c 'cat /sys/fs/cgroup$(cut -d: -f3 /proc/self/cgroup)/cpuset.cpus.effective'`);
		t.ok("AllowedCPUs=0", cpus.out === "0", cpus.err || cpus.out);
		const io = await m.sh(`s=$(date +%s%N); systemd-run -q --wait -p 'IOWriteBandwidthMax=/data 4M' dd if=/dev/zero of=/data/t6-io bs=1M count=16 oflag=direct; e=$(date +%s%N); rm -f /data/t6-io; echo $(( (e - s) / 1000000 ))`, { timeout: 60000 });
		t.ok("IOWriteBandwidthMax=4M: 16 MiB take 3 to 6 s", Number(io.out) > 3000 && Number(io.out) < 6000, `${io.out} ms ${io.err}`);
		const acct = await m.sh(`systemd-run -q --wait --unit=t6-acct -p IOAccounting=yes -p RemainAfterExit=no sh -c 'dd if=/dev/zero of=/data/t6-acct bs=1M count=8 oflag=direct 2>/dev/null; grep -o "wbytes=[0-9]*" /sys/fs/cgroup/system.slice/t6-acct.service/io.stat >/run/t6-acct'; cat /run/t6-acct; rm -f /data/t6-acct`);
		t.ok("IOAccounting=: io.stat counts the 8 MiB", acct.out.split("\n").some((l) => Number(l.split("=")[1]) >= 8388608), acct.out + acct.err);
		// A weight counts only while requests wait for the disk. Tried with the scheduler BFQ: 800 against 100 gave
		// 604 to 594 in Node and 422 to 442 in Chrome, because the host answers each request at once.
		const heavy = await m.sh(`for w in 100 800; do : >/run/t6-w$w; systemd-run -q --unit=t6-w$w -p IOWeight=$w sh -c "while :; do dd if=/dev/zero of=/data/t6-w$w bs=64k count=32 oflag=direct conv=notrunc 2>/dev/null; echo x >>/run/t6-w$w; done"; done
			sleep 8; systemctl stop t6-w100 t6-w800; wc -l </run/t6-w800; wc -l </run/t6-w100; rm -f /data/t6-w*`, { timeout: 60000 });
		const [most, least] = heavy.out.split("\n").map(Number);
		t.limit("IOWeight=", least > 0 && most > 2 * least, `800 gets ${most} and 100 gets ${least}: no request waits for the disk (kernels/unkernel/OPTIONS.md)`);
	},
};
