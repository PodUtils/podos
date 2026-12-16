#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Run three fresh boots. The no-trap line and the clock result are both mandatory.
# Usage: [ZIG=/path/to/zig] bash vdso-fast.sh /path/to/uml /new/output/dir
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
image=$(realpath "${1:?pass a UML kernel}")
[[ -x "$image" ]]
out=${2:?pass a new output directory}
mkdir "$out"
out=$(realpath "$out")
cc=(cc)
if [[ -n ${ZIG:-} ]]; then cc=("$ZIG" cc -target x86_64-linux-musl); fi
mkdir "$out/root"
"${cc[@]}" -static -Os -Wall -Wextra -Werror "$here/vdso-pid1.c" "$here/../bench.c" -o "$out/root/init"
(cd "$out/root" && printf 'init\n' | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -n > "$out/init.cpio.gz"
sha256sum "$image" "$out/root/init" "$out/init.cpio.gz"

for n in 1 2 3; do
	d="$out/$n"
	mkdir -p "$d/home" "$d/tmp"
	log="$d/console.log"
	rc=0
	(cd "$d"; HOME="$d/home" TMPDIR="$d/tmp" timeout -k 3s 45s "$image" \
		mem=512M ncpus=2 seccomp=on initrd="$out/init.cpio.gz" rdinit=/init \
		con0=fd:0,fd:1 con=null vdso_hostclock=on panic=-1 </dev/null) >"$log" 2>&1 || rc=$?
	echo "clock trial $n: host exit $rc"
	grep -aE 'vDSO clock:|UML userspace mode:|podos-boot: vdso:|PODOS-CLOCK-|reboot: Power down' "$log" || :
	if [[ $rc != 0 ]] || ! grep -aFq "vDSO clock: the host's, no trap" "$log" ||
		! grep -aFq 'UML userspace mode: seccomp, ncpus 2' "$log" ||
		! grep -aFq 'podos-boot: vdso: 6 clocks in order' "$log" ||
		! grep -aFq 'PODOS-CLOCK-PASS' "$log" || ! grep -aFq 'reboot: Power down' "$log"; then
		echo "clock trial $n: no fast-path pass" >&2
		tail -n 60 "$log" >&2
		exit 1
	fi
done
