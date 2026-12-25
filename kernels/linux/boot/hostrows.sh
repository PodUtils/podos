#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Boot a UML kernel on hosts that refuse things (T-210): each line of
# hostrows.txt is a container with the limits of one kind of host.
#
#   kernels/linux/boot/hostrows.sh TARGET IMAGE WORKDIR ZIG [NAME...]
#
# In each mode of TARGET (uml-smp*: seccomp and ptrace, uml-inproc:
# inproc) the kernel must do what the line says: it works, or it ends within
# some seconds with a fixed exit code and one line that names what the host
# refuses. A hang, a crash, or a panic is a fault. HOSTROWS_JOBS containers run
# at the same time (default: the CPUs of the host). A line that this host cannot
# make (no cgroups, no yama, no sudo) is skipped; HOSTROWS=require makes that a
# failure. HOSTROWS_S: the longest time for a guest (default 180 s; a thousand processes in
# ptrace mode took up to 62 s on a runner). HOSTROWS_NCPUS= gives ncpus= (default: none, the kernel chooses).
# HOSTROWS_OLD names the image of a released kernel, which runs in each row too: the
# new one must not do worse. HOSTROWS_RUNTIME names a runtime of Docker, for example runsc (gVisor), and
# HOSTROWS_TABLE another table. Docker runs the containers. The image is made here, so it needs no network.
# Each run has a new directory WORKDIR/TARGET/hosts.*, with the logs.
# Exit codes: 0 pass, 1 a line failed, 64 usage.
set -euo pipefail

[ $# -ge 4 ] || { echo "usage: $0 TARGET IMAGE WORKDIR ZIG [NAME...]" >&2; exit 64; }
target="$1" image="$(realpath "$2")" zig="$4"
mkdir -p "$3/$1"
d="$(mktemp -d "$(realpath "$3")/$1/hosts.XXXXXX")"
here="$(cd "$(dirname "$0")" && pwd)"
shift 4
case "$target" in
uml-smp*) modes="seccomp ptrace" ;;
uml-inproc) modes=inproc ;;
*) echo "hostrows.sh: $target is not a UML target" >&2; exit 64 ;;
esac
tag="podos-hosts-$target-$$"
chmod 755 "$d" && mkdir -p "$d/box" "$d/root" "$d/log"
"$zig" cc -target x86_64-linux-musl -static -Os -Werror -o "$d/box/hostneeds" "$here/hostneeds.c"
"$zig" cc -target x86_64-linux-musl -static -Os -Werror -o "$d/root/init" "$here/hosts-init.c"
cp "$d/root/init" "$d/box/hosts-init"
(cd "$d/root" && echo init | cpio -o -H newc --quiet -R 0:0) | gzip -9n >"$d/box/init.cpio.gz"
chmod -R a+rX "$d/box"
# The containers run as other users: each of them must reach the image.
case "$(stat -c %A "$image")$(stat -c %A "$(dirname "$image")")" in
*r[-w]xd*r[-w][xt]) ;;
*) echo "hostrows.sh: $image and its directory need the mode a+rX, and the image a+x" >&2; exit 64 ;;
esac
# A root with the directories of each image, and nothing in them.
mkdir -p "$d/fs/tmp" "$d/fs/box" "$d/fs/linux" "$d/fs/proc" "$d/fs/sys" "$d/fs/dev" "$d/fs/etc" && chmod 1777 "$d/fs/tmp"
tar -C "$d/fs" --numeric-owner --owner=0 --group=0 -c . | docker import - "$tag" >/dev/null
trap 'docker rmi -f "$tag" >/dev/null 2>&1 || true' EXIT
cgroups=yes
[ "$(docker info -f '{{.CgroupDriver}}' 2>/dev/null)" != none ] || cgroups=
yama0="$(cat /proc/sys/kernel/yama/ptrace_scope 2>/dev/null || true)"

# cannot DOCKER: why this host cannot make the line, or nothing.
cannot() {
	case "$1" in
	*--pids-limit* | *--cpus*) [ -n "$cgroups" ] || echo "this Docker has no cgroups" ;;
	*host:kernel.yama*) if [ -z "$yama0" ]; then echo "no yama"; elif ! sudo -n true 2>/dev/null; then echo "no sudo"; fi ;;
	esac
}

# rounds: the most work of a run of "spread" in the input, 0 for none.
rounds() { sed -nE 's/^hosts: spread: .* did ([0-9]+) rounds.*/\1/p' | sort -n | tail -n 1 | grep . || echo 0; }

# boot IMAGE LOG SECONDS NAME: start IMAGE in the container of one(); sets rc, ms and res.
boot() {
	local t0 line need
	rc=0 res=fault t0="$(date +%s%3N)"
	# shellcheck disable=SC2086 # $kernel is a list of words.
	timeout -k 5 "$3" docker run --rm --name "$4" ${HOSTROWS_RUNTIME:+--runtime=$HOSTROWS_RUNTIME} --network none -v "$d/box:/box:ro" \
		-v "$(dirname "$1"):/linux:ro" "${opts[@]}" "$tag" /box/hostneeds "$w" "/linux/$(basename "$1")" mem=512M initrd=/box/init.cpio.gz \
		con0=fd:0,fd:1 con=null umid=hosts panic=-1 $kernel </dev/null >"$2" 2>&1 || rc=$?
	ms=$(($(date +%s%3N) - t0))
	docker rm -f "$4" >/dev/null 2>&1 || true
	line="$(grep -a '^um: host: ' "$2" | sed 's/\r$//' || true)"
	if [ "$rc" = 124 ] || { [ "$rc" = 137 ] && [ "$ms" -ge $(($3 * 1000)) ]; }; then
		res=hang
	elif grep -aq 'HOST-BOOT-OK' "$2" && [ "$rc" = 0 ]; then
		res=ok
	elif grep -aq 'HOST-BOOT-OK' "$2" && [ "$rc" -lt 126 ]; then
		res="end:$rc"
	elif grep -aq 'HOST-BOOT-FAIL' "$2" && [ "$rc" = 0 ]; then
		res=partly
	elif grep -aq 'Kernel panic' "$2"; then
		res=panic
	elif [ -n "$line" ] && [ "$(echo "$line" | wc -l)" = 1 ] && [ "$ms" -lt 8000 ]; then
		need="${line#um: host: }"
		res="$rc:${need%%:*}"
	fi
}

# most WHAT LOG: the largest count of "hosts: WHAT: N of M" in LOG, 0 for none.
most() { sed -nE "s/^hosts: $1: ([0-9]+) of .*/\\1/p" "$2" | sort -n | tail -n 1 | grep . || echo 0; }

# ran RES: the guest came up and did its checks.
ran() { case "$1" in ok | partly | end:*) ;; *) return 1 ;; esac; }

# one MODE NAME DOCKER WORDS KERNEL WANT: boot, judge, and print one line. The
# released kernel (HOSTROWS_OLD) runs in the same row: where it ran, the new one
# must run too, with nine tenths of the processes and threads at least.
one() {
	local mode="$1" name="$2" w="$4" kernel="$5" want="$6" log="$d/log/$1-$2.log" o opts=() rc ms res line code=FAIL own=0 did old='' what new_res new_rc new_ms
	case "$3" in *--user*) ;; *) opts=(--user 4242:4242) ;; esac
	case "$3" in *--cap-add*) ;; *--user*0:0*) opts+=(--security-opt no-new-privileges) ;; *) opts+=(--cap-drop ALL --security-opt no-new-privileges) ;; esac
	for o in $3; do case "$o" in host:* | alone) ;; own) opts+=("$uid:$uid") ;; *) opts+=("$o") ;; esac; done
	case "$mode" in seccomp) kernel="seccomp=on $kernel" ;; ptrace) kernel="seccomp=off ncpus=1 $kernel" ;; esac
	[ "$mode" = ptrace ] || kernel="${HOSTROWS_NCPUS:+ncpus=$HOSTROWS_NCPUS} $kernel"
	if [[ "$kernel" == *hi.spread=* ]]; then
		own="$(docker run --rm ${HOSTROWS_RUNTIME:+--runtime=$HOSTROWS_RUNTIME} --network none -v "$d/box:/box:ro" "${opts[@]}" "$tag" /box/hosts-init -spread 3 8 | rounds)"
	elif [ -n "${HOSTROWS_OLD:-}" ]; then
		# Released kernels panic where they cannot make ~/.uml.
		local kernel="$kernel uml_dir=/tmp/uml/"
		boot "$(realpath "$HOSTROWS_OLD")" "$log.old" 25 "$tag-$mode-$name-old"
		old="$res" kernel="${kernel% uml_dir=*}"
	fi
	boot "$image" "$log" "${HOSTROWS_S:-180}" "$tag-$mode-$name"
	new_res="$res" new_rc="$rc" new_ms="$ms"
	case "$want" in
	ok:*) [ "$res" != ok ] || ! grep -aq "${want#ok:}" "$log" || code=pass ;;
	ok!*) [ "$res" != ok ] || grep -aq "${want#ok!}" "$log" || code=pass ;;
	ran) case "$res" in ok | partly) code=pass ;; esac ;;
	*) [ "$res" != "$want" ] || code=pass ;;
	esac
	line="$(grep -a '^um: host: ' "$log" | sed 's/\r$//' | sed -n 1p || true)"
	if ran "$res"; then
		line="$(grep -a '^hosts: \(cpus\|boot\|procs\|threads:\|sleepers\|spread\)' "$log" | sed 's/\r$//; s/^hosts: //' | sort -u | tr '\n' ';')"
	elif [ -z "$line" ]; then
		line="$(grep -a 'panic\|efused\|denied\|not permitted\|rror\|ailed' "$log" | sed 's/\r$//' | sed -n 1p || true)"
	fi
	if [ "$own" != 0 ]; then
		did="$(rounds <"$log")"
		[ $((did * 4)) -ge $((own * 3)) ] || code=FAIL
		line="$line $((did * 100 / own)) % of the work with no guest"
	fi
	# A first process that collects nothing: the kernel must not leave it many.
	did="$(sed -nE 's/^hostneeds: ([0-9]+) ended processes stay.*/\1/p' "$log")"
	[ "${did:-0}" -le 32 ] || code=FAIL line="$did ended processes stay; $line"
	if [ -n "$old" ]; then
		if ran "$old" && ! ran "$new_res"; then code=FAIL line="WORSE: the old kernel ran; $line"; fi
		for what in procs threads sleepers; do
			did="$(most $what "$log")" o="$(most $what "$log.old")"
			[ "$o" = 0 ] || old="$old $what $o"
			if ran "$new_res" && [ $((did * 10)) -lt $((o * 9)) ]; then code=FAIL line="WORSE: $did $what, the old kernel had $o; $line"; fi
		done
	fi
	printf '%s\t%s\t%s\t%s\texit %s\t%s.%s s\told: %s\t%s\n' "$code" "$mode" "$name" "$new_res" "$new_rc" $((new_ms / 1000)) \
		$((new_ms % 1000 / 100)) "${old:--}" "$(echo "$line" | cut -c1-260)" >>"$d/result.txt"
}

: >"$d/result.txt"
jobs="${HOSTROWS_JOBS:-$(nproc)}" uid=5000
rows() { grep -v '^#' "${HOSTROWS_TABLE:-$here/hostrows.txt}" | sed 's/ *| */|/g; s/ *$//'; }
# The lines with a sysctl of the host, and those that measure, come last, one after the other.
for pass in together alone; do
	# shellcheck disable=SC2034 # ${!m} reads the columns of the modes.
	while IFS='|' read -r name opt w kernel inproc seccomp ptrace; do
		[ $# -eq 0 ] || [[ " $* " == *" $name "* ]] || continue
		sysctl="$(echo "$opt" | grep -o 'host:[^ ]*' || true)"
		[ "$opt" != - ] || opt=
		[ "$kernel" != - ] || kernel=
		case "$pass $opt" in together*host:* | "together "*alone*) continue ;; alone*host:* | "alone "*alone*) wait ;; alone*) continue ;; esac
		why="$(cannot "$opt")"
		if [ -n "$why" ]; then
			printf 'skip\t-\t%s\t%s\n' "$name" "$why" >>"$d/result.txt"
			continue
		fi
		[ -z "$sysctl" ] || sudo sysctl -qw "${sysctl#host:}"
		for m in $modes; do
			want="${!m}"
			[ "$want" != - ] || continue
			while [ "$(jobs -rp | wc -l)" -ge "$([ $pass = alone ] && echo 1 || echo "$jobs")" ]; do wait -n || true; done
			uid=$((uid + 1))
			one "$m" "$name" "$opt" "$w" "$kernel" "$want" &
		done
	done < <(rows)
	wait
done
[ -z "$yama0" ] || [ "$(cat /proc/sys/kernel/yama/ptrace_scope)" = "$yama0" ] || sudo sysctl -qw "kernel.yama.ptrace_scope=$yama0"
sort -t "$(printf '\t')" -k2,2 -s "$d/result.txt" | sed "s/^/hosts $target: /"
bad="$(grep -c '^FAIL' "$d/result.txt" || true)" skip="$(grep -c '^skip' "$d/result.txt" || true)"
[ "$skip" = 0 ] || [ "${HOSTROWS:-}" != require ] || bad=$((bad + skip))
echo "hosts $target: $(grep -c '^pass' "$d/result.txt" || true) passed, $bad failed, $skip skipped (logs: $d/log)"
[ "$bad" = 0 ]
