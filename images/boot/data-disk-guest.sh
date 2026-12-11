#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Temporary guest probe for data-disk-boot.sh. Not part of the image.
set -eu
echo "podos-disk-proof: start"
finish() {
	rc=$?
	if [ "$rc" != 0 ]; then echo "podos-disk-proof: FAIL $rc"; fi
	sync
	systemctl --no-block poweroff
}
trap finish EXIT
phase=$(sed -n 's/.*podos.diskproof=\([a-z]*\).*/\1/p' /proc/cmdline)
case "$phase" in
first|second)
	systemctl is-active --quiet podos-data.service
	for unit in docker.service ssh.service systemd-user-sessions.service user@1000.service podos-seed.service; do
		for prop in After Requires; do
			systemctl show "$unit" -p "$prop" --value | tr ' ' '\n' | grep -Fxq podos-data.service
		done
	done
	want=$(cat /sys/class/block/ubdb/dev)
	for path in /home /var/lib/docker /workspace; do
		[ "$(findmnt -rn -M "$path" -o MAJ:MIN)" = "$want" ]
		marker=$path/.podos-persist-proof
		if [ "$phase" = first ]; then [ ! -e "$marker" ]; printf 'kept %s\n' "$path" >"$marker"; fi
		[ "$(cat "$marker")" = "kept $path" ]
	done
	[ "$(stat -c %u:%g /home/agent)" = 1000:1000 ]
	[ "$(stat -c %u:%g /workspace)" = 1000:1000 ]
	;;
default)
	! systemctl is-active --quiet podos-data.service || exit 1
	for path in /home /var/lib/docker /workspace; do ! mountpoint -q "$path" || exit 1; done
	systemctl is-active --quiet systemd-user-sessions.service
	;;
missing|ambiguous)
	systemctl is-failed --quiet podos-data.service
	if reason=$(/usr/lib/podos/data-disk 2>&1); then echo 'unexpected disk accepted'; exit 1; fi
	case "$phase:$reason" in
	missing:*'second UML disk is absent'|ambiguous:*'is ambiguous or does not select /dev/ubdb') ;;
	*) printf '%s\n' "$reason" >&2; exit 1 ;;
	esac
	printf 'podos-disk-proof: %s\n' "$reason"
	for path in /home /var/lib/docker /workspace; do ! mountpoint -q "$path" || exit 1; done
	[ "$(systemctl is-active docker.service || :)" != active ]
	;;
*) exit 2 ;;
esac
echo "podos-disk-proof: PASS $phase"
