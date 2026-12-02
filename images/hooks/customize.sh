#!/bin/sh
# SPDX-License-Identifier: 0BSD
# The customize hooks of the podos images: mmdebstrap runs them on the
# host, in order, with the root directory of the image (images/build.sh).
#
#   images/hooks/customize.sh base ROOT
#   images/hooks/customize.sh build ROOT RUST_TARBALL TRIPLE
#   images/hooks/customize.sh agent ROOT
#   images/hooks/customize.sh host ROOT PODSSH_BINARY
#
# Each step is deterministic: no time stamps, no random data, no keys.
# SOURCE_DATE_EPOCH is set by images/build.sh. Exit codes: 0 done, 1 a step
# failed, 64 usage.
set -eu

here=$(cd "$(dirname "$0")/.." && pwd)
step="${1:-}"
root="${2:-}"
[ -n "$step" ] && [ -d "$root" ] || { echo "usage: $0 base|build|agent|host ROOT ..." >&2; exit 64; }
# One spelling of the root (no trailing slash, no symlink): the Rust
# installer writes it into its manifests, and the build step removes it.
root=$(cd "$root" && pwd -P)

# copy_files LAYER: the files of images/files/LAYER into ROOT, owner root.
copy_files() {
	(cd "$here/files/$1" && find . -type d | sort | while read -r d; do
		install -d -m 755 "$root/$d"
	done)
	(cd "$here/files/$1" && find . -type f | sort | while read -r f; do
		if [ -x "$f" ]; then m=755; else m=644; fi
		install -m "$m" "$f" "$root/$f"
	done)
}

# enable_unit UNIT TARGET: what `systemctl enable` does, without systemctl.
enable_unit() {
	install -d -m 755 "$root/etc/systemd/system/$2.wants"
	ln -sf "/etc/systemd/system/$1" "$root/etc/systemd/system/$2.wants/$1"
}

case "$step" in
base)
	copy_files base
	enable_unit podos-ssh-keys.service multi-user.target
	enable_unit podos-verify.service multi-user.target
	# No host keys, no machine id: each machine makes its own at first boot.
	rm -f "$root"/etc/ssh/ssh_host_*
	: >"$root/etc/machine-id"
	rm -f "$root/var/lib/dbus/machine-id"
	echo podos >"$root/etc/hostname"
	printf '%s\n' "127.0.0.1	localhost" "127.0.1.1	podos" "::1	localhost ip6-localhost ip6-loopback" \
		"ff02::1	ip6-allnodes" "ff02::2	ip6-allrouters" >"$root/etc/hosts"
	# mmdebstrap copies the resolv.conf of the build host: that breaks
	# reproducibility and leaks the host. The runtime supplies DNS.
	rm -f "$root/etc/resolv.conf"
	echo "# podos: the runtime (container engine or podvm) writes this file." >"$root/etc/resolv.conf"
	;;
build)
	tarball="${3:?RUST_TARBALL}"
	triple="${4:?TRIPLE}"
	t=$(mktemp -d)
	tar -xJf "$tarball" -C "$t" --strip-components=1
	"$t/install.sh" --prefix=/usr/local --destdir="$root" --disable-ldconfig \
		--components="rustc,cargo,rust-std-$triple,clippy-preview,rustfmt-preview" >/dev/null
	rm -rf "$t"
	# The installer logs the paths of this host, and writes them into its
	# manifests (file:/tmp/mmdebstrap.XXXX/usr/...): drop the log, and keep
	# the paths of the image only.
	rm -f "$root/usr/local/lib/rustlib/install.log"
	for m in "$root"/usr/local/lib/rustlib/manifest-*; do
		sed -i -E "s#^(file|dir):$root/#\1:/#" "$m"
	done
	;;
agent)
	copy_files agent
	chmod 440 "$root/etc/sudoers.d/agent"
	enable_unit podos-swapfile.service swap.target
	echo agent-box >"$root/etc/podos-image"
	chroot "$root" useradd --create-home --uid 1000 --user-group --shell /bin/bash \
		--groups sudo,docker agent
	install -d -m 755 -o 1000 -g 1000 "$root/workspace"
	install -d -m 710 -o 0 -g 0 "$root/var/lib/docker"
	;;
host)
	podssh="${3:?PODSSH_BINARY}"
	install -m 755 "$podssh" "$root/usr/local/bin/podssh"
	echo host >"$root/etc/podos-image"
	;;
*) echo "usage: $0 base|build|agent|host ROOT ..." >&2; exit 64 ;;
esac
