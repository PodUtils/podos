#!/bin/bash
# SPDX-License-Identifier: 0BSD
# The settings of ubuntu-vm, inside the root (vm/image/build.sh runs it by
# chroot, after the packages and the files of vm/image/files).
set -euo pipefail
# It makes users and masks services: never on the build host.
[ -e /tmp/podos/settings.sh ] && [ "$(cat /etc/hostname)" = ubuntu-vm ] || { echo "settings.sh: not in the root of a build" >&2; exit 64; }
export LC_ALL=C.UTF-8
sed -i 's/^# *\(en_US.UTF-8 UTF-8\)/\1/' /etc/locale.gen
locale-gen >/dev/null
update-locale LANG=en_US.UTF-8
ln -sfn /usr/share/zoneinfo/Etc/UTC /etc/localtime
echo Etc/UTC >/etc/timezone

useradd -m -u 1000 -U -s /bin/bash -G adm,sudo,docker,systemd-journal,users agent
passwd -l agent >/dev/null
passwd -l root >/dev/null
grep -q '^agent:' /etc/subuid || { echo agent:100000:65536 >>/etc/subuid; echo agent:100000:65536 >>/etc/subgid; }
mkdir -p /var/lib/systemd/linger && touch /var/lib/systemd/linger/agent
install -d -m 700 -o agent -g agent /home/agent/.ssh
install -d -m 700 /root/.ssh
chmod 440 /etc/sudoers.d/90-agent
chmod 600 /etc/netplan/50-podos-vm.yaml
chmod 755 /etc/update-motd.d/55-podos-vm
# Each login ran five programs for the notice, and waited for them. Now vm-seed
# writes /run/motd.dynamic at boot and later, and a login only prints it.
sed -i 's#pam_motd.so *motd=/run/motd.dynamic$#& noupdate#' /etc/pam.d/sshd /etc/pam.d/login
[ "$(cat /etc/pam.d/sshd /etc/pam.d/login | grep -c 'motd=/run/motd.dynamic noupdate$')" = 2 ]
install -d -m 755 /etc/podos-vm

systemctl enable -q podos-vm-grow podos-vm-seed podos-vm-tailnet podos-vm-alive podos-vm-gpu ssh.service systemd-networkd systemd-resolved \
	systemd-timesyncd docker containerd cron fstrim.timer tailscaled
systemctl disable -q ssh.socket 2>/dev/null || true
# For hardware, a second machine, or a download in the first minutes.
for u in lvm2-monitor.service blk-availability.service open-iscsi.service iscsid.socket serial-getty@ttyS0.service \
	e2scrub_reap.service motd-news.timer udisks2.service dmesg.service setvtrgb.service console-setup.service \
	keyboard-setup.service nfs-client.target nfs-blkmap.service rpcbind.service rpcbind.socket; do
	systemctl disable -q "$u" 2>/dev/null || true
done
# finalrd copies a root into /run for a shutdown with an initramfs, LVM or iSCSI.
# This machine has none, and a power-off waited up to 30 s for it.
systemctl mask -q finalrd.service getty@tty1.service systemd-udev-settle.service setvtrgb.service

# podos-vm-gpu writes the CDI file, with the path of the driver from the seed. The
# unit of the package would write a second one with the same devices, and Docker
# then takes neither.
systemctl mask -q nvidia-cdi-refresh.path nvidia-cdi-refresh.service

mkdir -p /usr/share/podos
dpkg-query -W -f '${Package} ${Version}\n' | LC_ALL=C sort >/usr/share/podos/ubuntu-vm.packages
apt-get clean
: >/etc/machine-id
# The day of the last change of each password: the day of the build else.
sed -i -E "s/^([^:]*:[^:]*):[0-9]*:/\1:$((SOURCE_DATE_EPOCH / 86400)):/" /etc/shadow

# update-info-dir takes the info files in the order of the directory, which
# differs between two build hosts. Take them in the order of their names.
rm -f /usr/share/info/dir /usr/share/info/dir.old
for f in /usr/share/info/*.info.gz; do install-info "$f" /usr/share/info/dir; done
