# SPDX-License-Identifier: 0BSD
# The guest program of the checks of the user-mode emulators
# (r64m/check.sh, arm64emu-user/check.sh), sourced (sh): the static qemu-img
# of a podos release for each architecture, pinned by its SHA-256, and one
# workload whose output must be the same under an emulator and on the host.
# The caller defines die() and $work.
# shellcheck shell=sh disable=SC2154 # the caller sets $work

GUEST_RELEASE=podos-20261204-36fdae2
GUEST_VERSION=11.1.3
GUEST_AMD64_SHA256=cffa14e62afc745f5487beb70b5caa6a4814853f5bba92a03e3eeddab53c43a5
GUEST_ARM64_SHA256=88c6ea18d9c2dca5dcd898c7339fd8968c1b470ef57663b846d26ee56983950e

# guest_fetch ARCH DIR: DIR/bin/qemu-img, a static program for ARCH.
guest_fetch() {
	case $1 in
	amd64) g_sum=$GUEST_AMD64_SHA256 ;;
	arm64) g_sum=$GUEST_ARM64_SHA256 ;;
	*) die "no guest program for $1" ;;
	esac
	g_name=qemu-img-$GUEST_VERSION-linux-$1.tar.gz
	mkdir -p "$2"
	curl -qfsSL --retry 5 --max-time 300 -o "$2/$g_name" \
		"https://github.com/PodUtils/podos/releases/download/$GUEST_RELEASE/$g_name" ||
		die "cannot download $g_name of $GUEST_RELEASE"
	echo "$g_sum  $2/$g_name" | sha256sum -c --quiet - >/dev/null 2>&1 || die "$g_name has another SHA-256"
	tar -xzf "$2/$g_name" -C "$2" ./bin/qemu-img || die "$g_name has no ./bin/qemu-img"
	rm -f "$2/$g_name"
}

# guest_work DIR CMD...: run qemu-img as CMD in the empty directory DIR, each
# step with a time limit. The output goes to stdout with no size on disk
# (that depends on the file system); the messages of CMD go to
# $work/guest.err.
guest_work() {
	g_dir=$1
	shift
	(
		cd "$g_dir" || exit 1
		t() { timeout 120 "$@" 2>>"$work/guest.err"; }
		t "$@" --version | head -1
		t "$@" create -q -f qcow2 a.qcow2 64M
		t "$@" info a.qcow2 | grep -v 'disk size:'
		t "$@" convert -O raw a.qcow2 a.raw
		t "$@" convert -c -O qcow2 a.raw b.qcow2
		t "$@" check b.qcow2
		sha256sum a.raw
	)
}

# guest_compare NAME REF OUT: OUT (the output under the emulator) must be
# REF (the output of the program of the host).
guest_compare() {
	if ! cmp -s "$2" "$3"; then
		diff "$2" "$3" >&2 || true
		tail -n 20 "$work/guest.err" >&2
		die "$1: the output under the emulator is not the output on the host"
	fi
	if ! grep -q '^qemu-img version ' "$2" || ! grep -q 'No errors were found' "$2"; then
		die "$1: qemu-img of the host did not do the work"
	fi
}
