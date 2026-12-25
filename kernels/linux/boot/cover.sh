#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The host side of the coverage checks of a UML target (T-071; cover.c),
# for check.sh (sourced; it sets target, dir, image, here and timeout_s).
# shellcheck shell=bash disable=SC2154

# pool_watch CONSOLE PIDFILE OUT: when /init prints its "forkburst" line,
# write one line for each stub process (uml-userspace, a child of the UML
# process) to OUT: "STUBPID STATE MAPS THREADS", MAPS the number of mappings
# of a memory file, THREADS the number of host threads (patch 0067). Bounded by $timeout_s; it ends when the UML process ends.
pool_watch() {
	local con="$1" pidf="$2" out="$3" uml="" p c st pp
	: >"$out"
	for _ in $(seq $((timeout_s * 10))); do
		grep -aq 'podos-boot: forkburst:' "$con" 2>/dev/null && break
		# The caller can run under set -e: no pid file yet is no fault.
		if [ -z "$uml" ]; then uml="$(cat "$pidf" 2>/dev/null || true)"
		elif ! [ -d "/proc/$uml" ]; then return 0; fi
		sleep 0.1
	done
	# The guest sleeps for the sample: let the stub kills of the exits end.
	sleep 0.3
	uml="$(cat "$pidf" 2>/dev/null)" || return 0
	for p in /proc/[0-9]*; do
		read -r _ c st pp _ <"$p/stat" 2>/dev/null || continue
		if [ "$c" != "(uml-userspace)" ] || [ "$pp" != "$uml" ]; then continue; fi
		echo "${p#/proc/} $st $(awk '$6 ~ /\/(vm_file-|#[0-9]+$|memfd:uml-physmem)/ { n++ } END { print n + 0 }' "$p/maps" 2>/dev/null) $(find "$p/task" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l)" >>"$out"
	done
}

# pool_check CONSOLE OUT MODE THREADS: after a burst of forks, the stubs that live
# (not zombies) are at most the guest processes with memory, one lazy MM
# for each CPU and the stub pool (8 in seccomp mode, patch 0020), and no
# stub keeps the many mappings of a process that ended.
pool_check() {
	local con="$1" out="$2" md="$3" line live ncpus pool=0 n z maps b t big
	line="$({ grep -a 'podos-boot: forkburst:' "$con" || true; } | tail -n 1)"
	[ -n "$line" ] || return 0
	live="$(echo "$line" | sed -n 's/.* live \([0-9]*\) ncpus \([0-9]*\);.*/\1/p')"
	ncpus="$(echo "$line" | sed -n 's/.* live \([0-9]*\) ncpus \([0-9]*\);.*/\2/p')"
	[ "$md" = ptrace ] || pool=8
	n="$(awk '$2 != "Z"' "$out" | wc -l)"
	z="$(awk '$2 == "Z"' "$out" | wc -l)"
	# A margin of 4 for the stubs of processes that still end on a slow
	# host; a leak of the burst gives about 64 more.
	b=$((live + ncpus + pool + 4))
	maps="$(awk '$2 != "Z" { s += $3; if ($3 > m) m = $3 } END { printf "%d (at most %d in one stub)", s, m }' "$out")"
	echo "boot check $target: forkburst: $n stubs after 64 forks and exits ($z zombies), bound $b ($live processes, $ncpus CPUs, pool $pool, margin 4); memory-file mappings of the stubs: $maps"
	if [ -z "$live" ] || [ "$n" = 0 ] || [ "$n" -gt "$b" ]; then
		echo "boot check $target: fail: forkburst: $n stubs live, more than the bound or none" >&2
		exit 1
	fi
	# At most uml_threads= host threads (default 1), and one for each stub of
	# the pool: it takes no stub that had more.
	t="$(awk '$2 != "Z" && $4 > m { m = $4 } END { print m + 0 }' "$out")"
	echo "boot check $target: forkburst: at most $t host threads in one stub (uml_threads=$4)"
	if [ "$t" -gt "$4" ]; then
		echo "boot check $target: fail: a stub has $t host threads, more than $4" >&2
		exit 1
	fi
	# The last process had 1200 mappings. Its stub is in the pool, where a stub
	# keeps at most 256 mappings of the MM that it served (patch 0111).
	big="$(awk '$2 != "Z" && $3 > 300' "$out" | wc -l)"
	if [ "$md" != ptrace ] && [ "$big" -gt 0 ]; then
		echo "boot check $target: fail: forkburst: $big stubs keep the mappings of a process that ended: $(awk '$2 != "Z" { print $3 }' "$out" | sort -n | tr '\n' ' ')" >&2
		exit 1
	fi
}

# smp4_boot: a second, short boot of uml-smp with 4 UML CPUs (ncpus=4):
# the TLB check, the huge-page splits, programs with threads and the burst of
# forks.
smp4_boot() {
	local d="$dir/smp4" rc w s
	rm -rf "$d" && mkdir -p "$d/uml" "$d/tmp"
	cp -a "$dir/root" "$d/root"
	printf '%s\n' "thpsplit" "tlbsmp ${UML_TLBSMP_S:-10}" forkframe "threads 10 8" "threads 5 24" "stackfork 5 3" "threadtrace 5" "threadexec 5" >"$d/root/checks"
	# The threads of one program run side by side (patch 0067). A host with
	# fewer than 4 CPUs cannot show it.
	[ "$(nproc)" -lt 4 ] || echo "sidebyside 4 ${UML_SIDE:-20}" >>"$d/root/checks"
	echo "forkburst 64 1500" >>"$d/root/checks"
	(cd "$d/root" && find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc --quiet --reproducible -R 0:0) | gzip -9n >"$d/init.cpio.gz"
	timeout_s=240 pool_watch "$d/console.log" "$d/uml/smp4/pid" "$d/pool.txt" & w=$!
	s=$(date +%s)
	set +e
	env TMPDIR="$dir/tmp" timeout -k 10 240 "$image" mem=1G ncpus=4 uml_threads=4 seccomp=on initrd="$d/init.cpio.gz" \
		con0=fd:0,fd:1 con=null uml_dir="$d/uml" umid=smp4 panic=-1 </dev/null >"$d/console.log" 2>&1
	rc=$?
	set -e
	wait "$w" 2>/dev/null || true
	rm -rf "${d:?}/uml" "${d:?}/root"
	grep -a 'podos-boot' "$d/console.log" | sed 's/^/boot check ncpus=4: /' || true
	if ! grep -aq 'PODOS-BOOT-OK' "$d/console.log" || ! grep -aqF 'UML userspace mode: seccomp, ncpus 4' "$d/console.log"; then
		echo "boot check $target: fail: ncpus=4: exit $rc; the last console lines:" >&2
		tail -n 30 "$d/console.log" >&2
		exit 1
	fi
	pool_check "$d/console.log" "$d/pool.txt" seccomp 4
	echo "boot check $target: ncpus=4: pass in $(($(date +%s) - s)) s (thpsplit, tlbsmp, threads, threadtrace, threadexec, sidebyside, forkburst)"
}
