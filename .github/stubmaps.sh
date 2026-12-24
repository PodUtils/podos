#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Temporary (stubmaps.yml): print the whole map of each stub of UML boots
# with personality() refused.
set -uo pipefail
uname -a; cat /proc/sys/kernel/randomize_va_space; sudo cat /proc/sys/vm/mmap_rnd_bits; cat /sys/devices/system/clocksource/clocksource0/current_clocksource
echo "== a plain program, 12 times: vvar, vdso, stack"
for _ in $(seq 12); do awk '/vvar|vdso|stack/ { printf "%s %s  ", $1, $6 } END { print "" }' /proc/self/maps; done
work="$PWD/.work/linux"; mkdir -p "$work/tools" art; export work
bash -c '. kernels/lib.sh; ensure_zig "$work/tools"' || exit 1
zig="$work/tools/zig/zig"; b=kernels/linux/boot
gh run download 51518603958 -R "$GITHUB_REPOSITORY" -D art; find art -type f | head -40
"$zig" cc -target x86_64-linux-musl -static -Os -o noperso $b/noperso.c || exit 1
mkdir -p root; "$zig" cc -target x86_64-linux-musl -static -Os -o root/init $b/{init,kcheck,net,bench,umlmem,tlbsmp,unmap2,inproc,hostvdso,sigbus,nxjump,cover,fusemap}.c || exit 1
printf '%s\n' "vdso" "hostvdso 0" "badexec 2500" >root/checks; (cd root && printf 'checks\ninit\n' | cpio -o -H newc --quiet) >init.cpio
for t in uml uml-smp; do
	k="$(find art -type f \( -path "*/$t/linux" -o -path "*$t-linux" -o -path "*linux-$t/linux" -o -path "*kernel-$t/linux" \) | head -1)"
	echo "== $t: $k"; [ -n "$k" ] || continue; chmod 755 "$k"
	w=(); [ "$t" = uml ] || w=(ncpus=2 seccomp=on)
	for i in 1 2 3; do
		d="$(mktemp -d)"; ./noperso "$PWD/$k" mem=512M "${w[@]}" initrd=init.cpio con0=fd:0,fd:1 con=null uml_dir="$d" umid=b panic=-1 </dev/null >"$d/log" 2>&1 &
		n=0
		for _ in $(seq 100); do
			sleep 0.1; grep -aq 'podos-boot: idle' "$d/log" || continue
			u="$(cat "$d/b/pid" 2>/dev/null)" || break
			n=$((n + 1)); [ $n -le 2 ] || break
			for p in $(pgrep -P "$u"); do echo "-- $t boot $i sample $n $(date +%T.%N | cut -c1-12) pid $p comm $(cat /proc/$p/comm) $(grep -E '^(State|VmSize|Seccomp):' /proc/$p/status | tr '\n\t' '  ')"
				if [ $i = 1 ] && [ $n = 1 ]; then cat /proc/$p/maps; else awk '{ print $1, $2, $6 }' /proc/$p/maps | grep -E '\[' | tr '\n' ';'; echo; fi; done
			sleep 0.4
		done
		wait; grep -a "podos-boot\|vDSO clock\|PODOS" "$d/log"
	done
done
