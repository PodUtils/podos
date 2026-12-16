#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Bounded, unprivileged host check. Input: a built agent-box amd64 image with
# the candidate data-disk unit installed. The inputs are never opened for writing.
# Output: a new private directory with console logs for all five boots.
set -euo pipefail
if [[ $# != 5 ]]; then echo "usage: $0 KERNEL KERNEL_SHA256 IMAGE.ext4 IMAGE_SHA256 NEW_DIR" >&2; exit 64; fi
kernel=$(realpath "$1"); kpin=$2; base=$(realpath "$3"); bpin=$4; work=$5
[[ -f $base && -f $kernel && $kpin =~ ^[a-f0-9]{64}$ && $bpin =~ ^[a-f0-9]{64}$ ]]
printf '%s  %s\n' "$kpin" "$kernel" "$bpin" "$base" | sha256sum -c
mkdir -m 700 -- "$work"
work=$(realpath "$work")
here=$(cd "$(dirname "$0")" && pwd)
# debugfs command files below use quoted paths.
case "$work$here" in *'"'*|*$'\n'*|*','*) echo 'unsupported work path' >&2; exit 64 ;; esac
cp --sparse=always --reflink=auto -- "$base" "$work/template.ext4"
chmod u+w "$work/template.ext4"
cat >"$work/probe.service" <<'UNIT'
[Unit]
Description=Temporary UML state disk acceptance check
DefaultDependencies=no
Wants=podos-data.service systemd-udevd.service systemd-udev-trigger.service systemd-remount-fs.service
After=podos-data.service systemd-udevd.service systemd-udev-trigger.service systemd-remount-fs.service
After=docker.service systemd-user-sessions.service
Conflicts=shutdown.target
Before=shutdown.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/podos-disk-proof
StandardOutput=tty
StandardError=inherit
TTYPath=/dev/console
UNIT
debugfs -w -f - "$work/template.ext4" >"$work/install.log" 2>&1 <<CMDS
write "$here/data-disk-guest.sh" /usr/local/sbin/podos-disk-proof
sif /usr/local/sbin/podos-disk-proof mode 0100755
write "$work/probe.service" /etc/systemd/system/podos-disk-proof.service
CMDS
debugfs -R 'stat /usr/local/sbin/podos-disk-proof' "$work/template.ext4" 2>/dev/null | grep -F 'Mode:  0755'
chmod a-w "$work/template.ext4"
tpin=$(sha256sum <"$work/template.ext4" | cut -c1-64)
for i in data duplicate; do
	truncate -s 64M "$work/$i.ext4"
	mkfs.ext4 -q -L PODOS_STATE -F "$work/$i.ext4"
done
for phase in first second missing ambiguous default; do
	dir="$work/$phase"; mkdir -p "$dir/home" "$dir/tmp"
	root="$work/boot.ext4"
	cp --reflink=auto --sparse=always -- "$work/template.ext4" "$root"
	printf '%s  %s\n' "$tpin" "$root" | sha256sum -c
	chmod u+w "$root"
	args=("ubd0=$root" "ubd1=$work/data.ext4" podos.data=disk:PODOS_STATE)
	if [[ $phase = default ]]; then args=("ubd0=$root"); fi
	if [[ $phase = missing ]]; then args=("ubd0=$root" podos.data=disk:PODOS_STATE); fi
	if [[ $phase = ambiguous ]]; then args+=("ubd2r=$work/duplicate.ext4"); fi
	if [[ $phase = first || $phase = second || $phase = default ]]; then
		args+=(systemd.wants=podos-disk-proof.service)
	else
		args+=(systemd.unit=podos-disk-proof.service)
	fi
	(
		cd "$dir"
		export HOME="$dir/home" TMPDIR="$dir/tmp"
		exec timeout --kill-after=5s 190s "$kernel" umid=diskproof mem=1G ncpus=2 seccomp=on \
			root=/dev/ubda rw con0=fd:0,fd:1 con=null console=tty0 panic=-1 "${args[@]}" \
			"podos.diskproof=$phase" systemd.mask=podos-swapfile.service \
			systemd.mask=systemd-networkd-wait-online.service systemd.mask=systemd-time-wait-sync.service
	) </dev/null >"$dir/console.log" 2>&1 &
	pid=$!
	# The test launches the guest and client in the same network namespace.
	if [[ $phase = first && -n ${UML_MCONSOLE:-} ]]; then
		socket="$dir/home/.uml/diskproof/mconsole"
		for ((i=0; i<60; i++)); do [[ ! -S $socket ]] || break; sleep .1; done
		if [[ ! -S $socket ]]; then
			echo 'no UML mconsole socket: check host datagram permissions and the guest namespace' >&2
			wait "$pid" || :
			exit 1
		fi
		guestpid=$(cat "${socket%/*}/pid" 2>/dev/null || :)
		if [[ ! $guestpid =~ ^[1-9][0-9]*$ || ! /proc/$guestpid/ns/net -ef /proc/self/ns/net ]]; then
			echo 'mconsole: cannot verify a matching guest network namespace' >&2
			wait "$pid" || :
			exit 1
		fi
		timeout --kill-after=1s 4s "$UML_MCONSOLE" "$socket" version >"$dir/mconsole.log" ||
			{ echo 'mconsole version failed: check the UML network namespace' >&2; wait "$pid" || :; exit 1; }
		grep -F 'Linux' "$dir/mconsole.log"
	fi
	wait "$pid"
	grep -aF "podos-disk-proof: PASS $phase" "$dir/console.log"
	grep -aF 'reboot: Power down' "$dir/console.log"
	rm -- "$root"
done
e2fsck -fn "$work/data.ext4"
printf '%s  %s\n' "$bpin" "$base" "$tpin" "$work/template.ext4" | sha256sum -c
