#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The dated package archives for the apt of a build, with a second source for each
# file (mirror.py). Sourced (bash), and a hook of mmdebstrap.

mirror_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# mirror_start [KEPT.env]: PODOS_MIRROR is the URL of a mirror that runs as long as this
# script. The URLs of a build are $PODOS_MIRROR/archive/debian/DATE (snapshot.debian.org) and
# $PODOS_MIRROR/ubuntu/DATE. KEPT.env names the tar with the packages of one image.
# PODOS_MIRROR_RECORD=DIR keeps the files, PODOS_MIRROR_KEPT=URL is another place of the tar.
mirror_start() {
	[ -z "${PODOS_MIRROR:-}" ] || return 0
	local d PACKAGES_URL='' PACKAGES_SHA256='' args=()
	d=$(mktemp -d "${TMPDIR:-/tmp}/podos-mirror.XXXXXX")
	# shellcheck disable=SC1090
	[ ! -f "${1:-}" ] || . "$1"
	[ -z "$PACKAGES_URL" ] || args+=(--kept "${PODOS_MIRROR_KEPT:-$PACKAGES_URL}" "$PACKAGES_SHA256")
	[ -z "${PODOS_MIRROR_RECORD:-}" ] || args+=(--record "$PODOS_MIRROR_RECORD")
	python3 -I "$mirror_dir/mirror.py" --parent $$ --dir "$d" "${args[@]}" </dev/null >/dev/null &
	disown $!
	for _ in $(seq 100); do [ ! -s "$d/port" ] || break; sleep 0.1; done
	[ -s "$d/port" ] || { echo "mirror.sh: the mirror does not start" >&2; return 1; }
	PODOS_MIRROR="http://127.0.0.1:$(cat "$d/port")"
	export PODOS_MIRROR
	# A proxy of the build host is for the mirror, not for the way to it.
	export no_proxy="${no_proxy:+$no_proxy,}127.0.0.1" NO_PROXY="${NO_PROXY:+$NO_PROXY,}127.0.0.1"
}

# mirror_name ROOT: the names of the real archives in the sources and the package lists
# of ROOT, so that an image does not depend on the mirror of its build.
mirror_name() {
	local f n at="${PODOS_MIRROR#http://}"
	for f in "$1/etc/apt/sources.list" "$1"/etc/apt/sources.list.d/*; do
		[ ! -f "$f" ] || sed -i "s|$PODOS_MIRROR/archive|https://snapshot.debian.org/archive|; s|$PODOS_MIRROR/ubuntu|https://snapshot.ubuntu.com/ubuntu|" "$f"
	done
	for f in "$1/var/lib/apt/lists/${at}_"*; do
		[ -e "$f" ] || continue
		n="${f##*/}" n="${n#"${at}_"}"
		case "$n" in archive_*) n="snapshot.debian.org_$n" ;; ubuntu_*) n="snapshot.ubuntu.com_$n" ;; esac
		mv "$f" "$1/var/lib/apt/lists/$n"
	done
}

# As a hook of mmdebstrap: mirror.sh ROOT.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	set -euo pipefail
	mirror_name "${1:?usage: mirror.sh ROOT}"
fi
