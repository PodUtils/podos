// SPDX-License-Identifier: 0BSD
// Check 11: systemd in a container of the machine, and podman with the
// systemd cgroup driver. The packages come from the package disk
// (packages.sh); the root of the containers is the image itself.
export const PACKAGES = `d=/run/t-packages; mountpoint -q $d || { mkdir -p $d && mount -o ro /dev/disk/by-label/webpkgs $d; }
printf 'deb [trusted=yes] file:%s ./\\n' $d >/etc/apt/sources.list.d/t-packages.list
mkdir -p /run/t-empty; opt="-o Dir::Etc::sourcelist=/etc/apt/sources.list.d/t-packages.list -o Dir::Etc::sourceparts=/run/t-empty -o APT::Get::List-Cleanup=0"
apt-get $opt -q update >/dev/null; export DEBIAN_FRONTEND=noninteractive; apt-get $opt -q -y --no-install-recommends install `;
const IMAGE = "/run/kw-lower/kw/distro";
export default {
	title: "containers: systemd-nspawn boots a nested tree, podman runs with the systemd cgroup driver",
	async run({ t, cfg, host, Machine }) {
		if (!cfg.packages) throw new Error("this check needs --packages (images/web/system/packages.sh)");
		const m = await Machine.start(host, { disk: "containers", packages: true, mem: Math.max(cfg.mem, 768) });
		t.ok("the machine is running", (await m.booted()) === "running");
		const inst = await m.sh(`set -e
${PACKAGES} systemd-container podman crun
for program in systemd-nspawn podman crun; do command -v "$program" >/dev/null; done`, { timeout: 900000 });
		t.ok("apt installs systemd-container, podman and crun", inst.ok, (inst.out + "\n" + inst.err).trim().slice(-900));
		if (!inst.ok) {
			await m.kill();
			return;
		}
		await m.must(`systemd-run -q --unit=t11-ns -p Delegate=yes systemd-nspawn --quiet --keep-unit --register=yes --machine=t11 --directory=${IMAGE} --volatile=overlay --boot --private-network --console=pipe`);
		const up = await m.until("machinectl show t11 -p State --value | grep -qx running && systemctl -M t11 is-system-running 2>/dev/null | grep -E 'running|degraded'", 240000);
		const state = await m.sh("systemctl -M t11 is-system-running; systemctl -M t11 --failed --no-legend --plain");
		t.ok("systemd-nspawn --boot: the nested systemd is running", up && state.out === "running", `${state.out} ${state.err}\n${(await m.sh("journalctl -u t11-ns --no-pager | tail -25")).out}`);
		t.ok("machinectl lists the machine, and its PID 1 is systemd", (await m.sh("machinectl list --no-legend | grep -q t11 && test \"$(readlink /proc/$(machinectl show t11 -p Leader --value)/exe)\" = /usr/lib/systemd/systemd")).ok);
		await m.sh("machinectl poweroff t11; for i in $(seq 60); do machinectl show t11 >/dev/null 2>&1 || break; sleep 0.5; done");
		const pod = await m.sh(`podman --cgroup-manager=systemd --runtime crun run --rm --network none --memory 64m --rootfs ${IMAGE}:O sh -c 'cat /proc/self/cgroup; cat /sys/fs/cgroup/memory.max; . /etc/os-release; echo $ID; head -c1 /dev/null && echo null' 2>&1`, { timeout: 180000 });
		t.ok("podman run (systemd cgroup driver, crun, device program)", /debian/.test(pod.out) && /null/.test(pod.out), pod.out);
		t.ok("podman --memory sets memory.max", /67108864/.test(pod.out), pod.out);
		await m.kill();
	},
};
