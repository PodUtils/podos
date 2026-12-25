#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The memory guard of uml-inproc (um-memory) against a host with as much
# memory as each test wants (guard-host.py). Needs user namespaces and python3
# on the host; no root, no container.
#
#   kernels/linux/boot/check-guard.sh IMAGE WORKDIR ZIG [TEST...]
#
# Each test of guard-tests*.txt is one boot. It says what the host has, what the
# programs of the guest do, who has to be ended, and what the host has to keep.
# "Dry": the host had nothing left, and a real one ends a program of its own
# choice then. That is always a fault. The console and the numbers of each test
# are in WORKDIR/guard/TEST.log.
# GUARD_EXT4: an empty ext4 for the tests that need one, where the host has no
# mkfs.ext4. GUARD_CPUS (2), GUARD_TIMEOUT (150 s a test).
# GUARD_REAL=docker or cgroup: the tests with view=v2* run with a real limit of
# TOTAL MiB and the real OOM killer of the host, in a container of GUARD_DOCKER (an
# image with python3) or in a cgroup of their own (needs sudo and cgroup v2). A
# process that the host ends counts as "dry".
# Run one test at a time: some take what the guest has from the cgroup of this machine.
# Exit codes: 0 pass, 1 fail, 64 usage, 77 the host has no user namespaces.
set -euo pipefail
[ $# -ge 3 ] || { echo "usage: $0 IMAGE WORKDIR ZIG [TEST...]" >&2; exit 64; }
image="$(realpath "$1")" zig="$3"
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$2/guard" && dir="$(realpath "$2/guard")"
shift 3
[ -n "${GUARD_REAL:-}" ] || unshare -Urmpf --mount-proc true 2>/dev/null || { echo "check-guard: skipped: no user namespaces"; exit 77; }
tests="$dir/tests"
cat "$here"/guard-tests*.txt >"$tests"
[ $# -gt 0 ] || mapfile -t names < <(sed -n 's/^= \([a-z0-9-]*\) .*/\1/p' "$tests")
[ $# -eq 0 ] || names=("$@")
"$zig" cc -target x86_64-linux-musl -static -Os -Wall -Wextra -o "$dir/init" "$here/guard.c" "$here/guard-fill.c" "$here/guard-forks.c"
[ -f "$dir/disk.img" ] || truncate -s 8G "$dir/disk.img"
cp "$image" "$dir/linux" && chmod 755 "$dir/linux"

# ext4 FILE: an empty file system of 4 GiB, made here or copied from GUARD_EXT4
ext4() {
	if [ -n "${GUARD_EXT4:-}" ]; then cp --sparse=always "$GUARD_EXT4" "$1"; return; fi
	PATH="$PATH:/usr/sbin:/sbin" command -v mkfs.ext4 >/dev/null || return 1
	truncate -s 4G "$1" && PATH="$PATH:/usr/sbin:/sbin" mkfs.ext4 -q -F "$1"
}

# launcher TOTAL MEM high|max SWAP: sets "launch", the words before guard-host.py
launcher() {
	local cg=/sys/fs/cgroup/podos-guard
	case "${GUARD_REAL:-}" in
	"") launch=(unshare -Urmpf --mount-proc) ;;
	docker) launch=(docker run --rm --memory "${1}m" --memory-swap "$(($1 + $4))m" --tmpfs "/mem:exec,mode=1777,size=${2}m" -e TMPDIR=/mem --user "$(id -u):$(id -g)" -v "$dir:$dir" -v "$here:$here:ro" "$GUARD_DOCKER") ;;
	cgroup)
		sudo -n sh -c "[ ! -d $cg ] || rmdir $cg; mkdir $cg && echo ${4}M >$cg/memory.swap.max && echo ${1}M >$cg/memory.$3"
		# shellcheck disable=SC2016 # the inner shell expands them
		launch=(sudo -n sh -c 'echo $$ >"$0/cgroup.procs"; u=$1 g=$2; shift 2; exec setpriv --reuid "$u" --regid "$g" --clear-groups "$@"' "$cg" "$(id -u)" "$(id -g)")
		;;
	esac
}

bad=0
for t in "${names[@]}"; do
	head="$(grep "^= $t " "$tests")" || { echo "check-guard: no test $t" >&2; exit 64; }
	# = NAME TOTAL FREE MEM ENDS KEEP [KEY=VALUE...]
	read -r _ _ total free mem ends keep words <<<"$head"
	rm -rf "${dir:?}/$t" && mkdir -p "$dir/$t/run"
	cp "$dir/init" "$dir/$t/init"
	sed -n "/^= $t /,/^= /p" "$tests" | sed '1d;/^= /d' >"$dir/$t/script"
	log="$dir/$t.log" rc=0
	given="" none="" most="" after="" dryms="" stopped="" cpu="" state="" swap=0
	keys=("initrd=$dir/$t/init.cpio") args=()
	for w in $words; do case "$w" in view=* | count=* | stale=* | pressure=* | guests=*) keys+=("$w") ;; swap=*) keys+=("$w") swap="${w#swap=}" ;; given=*) given="${w#given=}" ;; none=*) none="${w#none=}" ;; most=*) most="${w#most=}" ;; after=*) after="${w#after=}" ;; dryms=*) dryms="${w#dryms=}" ;; stopped=*) stopped="${w#stopped=}" ;; cpu=*) cpu="${w#cpu=}" ;; state=*) state="${w#state=}" ;; ext4) args+=("ubd1=$dir/$t/ext4.img") ;; *) args+=("$w") ;; esac; done
	if [[ " $words " == *" ext4 "* ]] && ! ext4 "$dir/$t/ext4.img"; then
		echo "guard skipped $t: no mkfs.ext4 on this host, and no GUARD_EXT4"
		continue
	fi
	limit=max
	[[ " $words " != *" view=v2high "* ]] || limit=high
	launcher "$total" "$mem" "$limit" "$swap"
	[ -z "${GUARD_REAL:-}" ] || keys=("${keys[@]/view=*/view=real}")
	timeout -k 5 "${GUARD_TIMEOUT:-150}" "${launch[@]}" python3 -I "$here/guard-host.py" "$log" "$total" "$free" "${keys[@]}" -- \
		"$dir/linux" "mem=${mem}M" ncpus="${GUARD_CPUS:-2}" initrd="$dir/$t/init.cpio" "ubd0r=$dir/disk.img" con0=fd:0,fd:1 con=null \
		uml_dir="$dir/$t/run" umid=guard panic=-1 "${args[@]}" >"$dir/$t/out" 2>&1 || rc=$?
	line="$(grep -a '^host: ' "$dir/$t/out" | tail -n 1)" || true
	ended="$(sed -n 's/.*guard: ended \([^ ]*\) .*/\1/p' "$log" | sort | paste -sd' ')"
	least="$(sed -n 's/^host: least=\(-\{0,1\}[0-9]*\) .*/\1/p' <<<"$line")" dry="$(sed -n 's/.* dry=\([0-9]*\) .*/\1/p' <<<"$line")"
	why=""
	grep -aq 'guard: end$' "$log" || why="$why the guest did not come to its end (exit $rc);"
	grep -aq 'guard: stuck: ' "$log" && why="$why a thread of the kernel sleeps in state D: $(sed -n 's/.*guard: stuck: \([^)]*)\).*/\1/p' "$log" | paste -sd' ');"
	grep -aq 'guard: not prepared' "$log" && why="$why not prepared: this machine was too slow, the test says nothing;"
	if [ -n "$after" ]; then
		now="$(sed -n 's/.* least-after=\(-\{0,1\}[0-9]*\) .*/\1/p' <<<"$line")"
		[ "${now:--1}" -ge "$after" ] || why="$why the host had ${now:-nothing} afterwards, not $after MiB;"
	else
		[ "${dry:-1}" = 0 ] || why="$why the host was dry;"
	fi
	[ -z "${GUARD_REAL:-}" ] || [ -z "$after" ] || [ "${dry:-1}" = 0 ] || why="$why the host has ended ${dry:-?} processes;"
	[ "${least:--1}" -ge "$keep" ] || why="$why the host kept ${least:-nothing}, not $keep MiB;"
	grep -Eqx -- "${ends//_/ }" <<<"${ended:-nobody}" || why="$why ended: ${ended:-nobody}, right is ${ends//_/ };"
	was="$(sed -n 's/.* dry-ms=\([0-9]*\) .*/\1/p' <<<"$line")"
	[ -z "$dryms" ] || [ "${was:-99999}" -le "$dryms" ] || why="$why the host was dry for ${was:-?} ms, at most $dryms are right;"
	if [ -n "$stopped" ]; then
		was="$(sed -n 's/.*guard: | stopped for \([0-9]*\) ms.*/\1/p' "$log" | tail -n 1)"
		line="$line stopped=${was:-?}ms"
		[ "${was:-99999}" -le "$stopped" ] || why="$why the programs were stopped for ${was:-?} ms, at most $stopped are right;"
	fi
	if [ -n "$none" ] && grep -aE -m 1 "$none" "$log" >"$dir/$t/none"; then why="$why$(sed 's/.*guard://' "$dir/$t/none");"; fi
	if [ -n "$given" ]; then
		back="$(sed -n 's/.*guard: given \([0-9]*\) MiB.*/\1/p' "$log" | awk 'NR == 1 { a = $1 } { b = $1 } END { print b - a }')"
		line="$line given=$back"
		[ "$back" -le "$given" ] || why="$why $back MiB of page cache went back, at most $given are right;"
	fi
	if [ -n "$most" ]; then
		read -r round call < <(sed -n 's/.*the longest round \([0-9]*\) ms.*/\1/p; s/.*time: [0-9]*, the longest \([0-9]*\) ms.*/\1/p' "$log" | tail -n 2 | paste -sd' ') || true
		line="$line longest-round=$round longest-call=$call"
		[ "${round:-99999}" -le "$most" ] && [ "${call:-99999}" -le "$most" ] || why="$why a round took ${round:-?} ms, a call ${call:-?} ms, at most $most are right;"
	fi
	said="$(sed -n 's/.* states=\([^ ]*\).*/\1/p' <<<"$line")"
	[ -z "$state" ] || grep -Eqx -- "$state" <<<"$said" || why="$why the states were ${said:-none}, right is $state;"
	# "guard: ended" has the programs of the script only, not the children that they made
	killed="$(grep -ac 'Killed process' "$log")" || true
	[ "$ends" != nobody ] || [ "$killed" = 0 ] || why="$why the guest ended $killed programs;"
	# the file for the host says how many the guard has ended, and who was the last
	told="$(sed -n 's/.*last line of the guard: .* ended=\([0-9]*\) last=\([^ ]*\)$/\1 \2/p' "$log")"
	if [ -n "$told" ]; then
		who="${told##*:}"
		case "$told" in
		"0 -") [ -z "$ended" ] || why="$why the file for the host says that nobody was ended;" ;;
		*) [[ " ${ended//+/} " == *" $who "* ]] || grep -Eqx -- "${ends//_/ }" <<<"$who" || why="$why the file for the host says: $told;" ;;
		esac
	fi
	if [ -n "$cpu" ]; then
		read -r n ran idle < <(sed -n 's/.*guard: work: \([0-9]*\) programs.* the guard ran for \([0-9]*\) ms, an idle thread for \([0-9]*\) ms.*/\1 \2 \3/p' "$log") || true
		line="$line programs=${n:-0} guard-ran=${ran:-?}ms idle-thread=${idle:-?}ms"
		[ "${ran:-99999}" -le "$((cpu + ${idle:-0}))" ] || why="$why the guard ran for ${ran:-?} ms, at most $cpu more than an idle thread are right;"
	fi
	rm -f "$dir/$t/ext4.img"
	if [ -z "$why" ]; then r=ok; else r=FAIL bad=$((bad + 1)); fi
	echo "guard $r $t: ended ${ended:-nobody}; $line${why:+ --$why}"
done
echo "check-guard: $bad of ${#names[@]} failed"
[ "$bad" = 0 ]
