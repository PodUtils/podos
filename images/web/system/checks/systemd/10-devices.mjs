// SPDX-License-Identifier: 0BSD
// Check 10: udev, networkd and resolved.
export default {
	title: "devices and network: udev, a USB plug, a HID device, networkd, resolved",
	async run({ t, cfg, shared }) {
		const m = await shared();
		// The host may give the disks in another order: only the role counts.
		const disks = await m.sh(`for r in base changes; do d=$(readlink -f /dev/disk/by-role/$r); systemctl is-active "dev-$(basename $d).device" "$(systemd-escape -p --suffix=device /dev/disk/by-role/$r)"; blkid -o value -s LABEL $d; done; findmnt -no SOURCE /data; readlink -f /dev/disk/by-role/changes`);
		const [a1, a2, base, c1, c2, changes, mounted, dev] = disks.out.split("\n");
		const roles = cfg.machine.disks;
		t.ok("udev has made the units and the links of the disks by role", [a1, a2, c1, c2].every((x) => x === "active") && base === roles.base.label && changes === roles.changes.label && mounted === dev, `${disks.out}\n${(await m.sh("ls -l /dev/disk/*; cat /proc/partitions")).out}`);
		await m.must("systemd-run -q --unit=t10-mon -p StandardOutput=file:/run/t10-mon udevadm monitor --udev --subsystem-match=usb --subsystem-match=hidraw --subsystem-match=input");
		await m.until("grep -q 'will print' /run/t10-mon", 15000);
		await m.port.usbPlug();
		t.ok("udevadm monitor sees a USB device that is plugged in", await m.until("grep -q 'add .*usb' /run/t10-mon", 20000), (await m.sh("cat /run/t10-mon; dmesg | tail -5")).out);
		const node = await m.sh("ls /dev/bus/usb/001/ | tail -1");
		t.ok("the device has its node and its udev entry", node.out !== "001" && (await m.sh(`udevadm info /dev/bus/usb/001/${node.out} | grep -q ID_VENDOR_ID`)).ok, node.out);
		await m.port.usbUnplug();
		t.ok("udevadm monitor sees the unplug", await m.until("grep -q 'remove .*usb' /run/t10-mon", 20000));
		// A keyboard through uhid, as the page gives a device of WebHID.
		await m.must(`cat >/run/t10-hid.py <<'E'
import os, struct, time
rd = bytes([0x05,1,9,6,0xa1,1,5,7,0x19,0xe0,0x29,0xe7,0x15,0,0x25,1,0x75,1,0x95,8,0x81,2,0x95,1,0x75,8,0x81,1,0x95,6,0x75,8,0x15,0,0x25,0x65,5,7,0x19,0,0x29,0x65,0x81,0,0xc0])
f = os.open("/dev/uhid", os.O_RDWR)
os.write(f, struct.pack("<I128s64s64sHHIIII4096s", 11, b"t10 keyboard", b"t10", b"", len(rd), 3, 0x1234, 0x5678, 1, 0, rd))
time.sleep(1000)
E
systemd-run -q --unit=t10-hid python3 -I /run/t10-hid.py`);
		t.ok("a HID device of the page (uhid) is a hidraw node and an input device", await m.until("ls /dev/hidraw0 && grep -q 't10 keyboard' /proc/bus/input/devices && udevadm info -q property /dev/hidraw0 | grep -qx SUBSYSTEM=hidraw", 20000), (await m.sh("dmesg | tail -5; ls /dev/hidraw*; systemctl status t10-hid --no-pager")).out);
		t.ok("udev marks it as a keyboard", await m.until("for e in /dev/input/event*; do udevadm info -q property $e; done | grep -q ID_INPUT_KEYBOARD=1", 10000));
		await m.sh("systemctl stop t10-hid t10-mon; rm -f /run/t10-*");
		t.ok("networkd has a lease: the link is routable", await m.until("networkctl status eth0 --no-pager | grep -q 'State: routable'", 30000), (await m.sh("networkctl status eth0 --no-pager")).out);
		t.info("the address", await m.must("ip -4 -br addr show eth0"));
		t.ok("resolved answers for the name of the machine", (await m.sh("resolvectl query $(hostname)")).ok);
		t.ok("resolved has the DNS server of the lease, and /etc/resolv.conf names resolved", (await m.sh("resolvectl dns eth0 | grep -q 10.0.2.3 && grep -q 127.0.0.53 /etc/resolv.conf")).ok, (await m.sh("resolvectl dns; cat /etc/resolv.conf")).out);
		const name = await m.sh("getent ahostsv4 deb.debian.org | head -1", { timeout: 30000 });
		t.ok("a name of the Internet resolves through the host", /^\d+\./.test(name.out), name.err);
		t.ok("the queueing discipline is fq_codel", (await m.sh("cat /proc/sys/net/core/default_qdisc")).out === "fq_codel");
	},
};
