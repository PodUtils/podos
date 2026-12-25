#!/bin/sh
# SPDX-License-Identifier: 0BSD
# The customize hooks of the podos images: mmdebstrap runs them on the
# host, in order, with the root directory of the image (images/build.sh).
#
#   images/hooks/customize.sh base ROOT
#   images/hooks/customize.sh build ROOT RUST_TARBALL TRIPLE
#   images/hooks/customize.sh agent ROOT
#   images/hooks/customize.sh host ROOT PODSSH_BINARY
#   images/hooks/customize.sh dev ROOT DEV_INPUTS TRIPLE RUST_VERSION TARGETS
#   images/hooks/customize.sh browser|dind ROOT
#   images/hooks/customize.sh web ROOT
#
# Each step is deterministic: no time stamps, no random data, no keys.
# SOURCE_DATE_EPOCH is set by images/build.sh. Exit codes: 0 done, 1 a step
# failed, 64 usage.
set -eu

here=$(cd "$(dirname "$0")/.." && pwd)
step="${1:-}"
root="${2:-}"
[ -n "$step" ] && [ -d "$root" ] || { echo "usage: $0 base|build|agent|host|dev|browser|dind|web ROOT ..." >&2; exit 64; }
# One spelling of the root (no trailing slash, no symlink): the Rust
# installer writes it into its manifests, and the build step removes it.
root=$(cd "$root" && pwd -P)

die() { echo "customize: $*" >&2; exit 1; }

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
	# The seed (identity, keys, DNS, network files) runs only with a podos.seed
	# or podos.hostname key on the kernel command line.
	enable_unit podos-seed.service multi-user.target
	enable_unit podos-seed-run.service multi-user.target
	# networkd only configures the links that a .network file names (vec*).
	enable_unit systemd-networkd.service multi-user.target
	# user@UID.service needs pam_systemd.so (it sets XDG_RUNTIME_DIR).
	grep -q pam_systemd.so "$root/etc/pam.d/common-session" ||
		die "libpam-systemd did not add pam_systemd.so to common-session"
	# nss-myhostname resolves the current hostname, so /etc/hosts needs no
	# line for it and a changed hostname does not break sudo.
	grep -Eq '^hosts:.*myhostname' "$root/etc/nsswitch.conf" ||
		sed -i -E 's/^(hosts:[[:space:]]+files)/\1 myhostname/' "$root/etc/nsswitch.conf"
	grep -Eq '^hosts:.*myhostname' "$root/etc/nsswitch.conf" ||
		die "nsswitch.conf has no myhostname entry"
	# No host keys, no machine id: each machine makes its own at first boot.
	rm -f "$root"/etc/ssh/ssh_host_*
	: >"$root/etc/machine-id"
	rm -f "$root/var/lib/dbus/machine-id"
	echo podos >"$root/etc/hostname"
	printf '%s\n' "127.0.0.1	localhost" "::1	localhost ip6-localhost ip6-loopback" \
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
	# A failed requested disk must not redirect state to the system root.
	for unit in local-fs.target podos-seed.service docker.service systemd-user-sessions.service ssh.service; do
		d="$root/etc/systemd/system/$unit.requires"
		install -d -m 755 "$d"
		ln -sf ../podos-data.service "$d/podos-data.service"
	done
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
dev)
	# DEV_INPUTS (images/build.sh, step roots): rustup-init, dist/ (a local
	# dist mirror of the pinned toolchain), zig.tar.gz, node.tar.gz and bin/
	# (the bare static programs). Each file has its pin checked.
	in="${3:?DEV_INPUTS}"
	triple="${4:?TRIPLE}"
	ver="${5:?RUST_VERSION}"
	targets="${6:?TARGETS}"
	copy_files dev
	# Remove the Rust of the build layer: the rustup proxies take its names.
	for m in "$root"/usr/local/lib/rustlib/manifest-*; do
		sed -n 's#^\(file\|dir\):/##p' "$m"
	done | while read -r f; do
		case "$f" in usr/local/?*) rm -rf "${root:?}/$f" ;; *) echo "dev: $f is not in usr/local" >&2; exit 1 ;; esac
	done
	rm -rf "$root/usr/local/lib/rustlib"
	# rustup from the local mirror, with no network: rustup takes each dist
	# file only when its SHA-256 agrees with the pinned manifest.
	t=$(mktemp -d)
	install -m 755 "$in/rustup-init" "$t/rustup-init"
	set -- -c clippy -c rustfmt
	for x in $targets; do set -- "$@" -t "$x"; done
	unshare --net env -i PATH=/usr/bin:/bin HOME="$t" RUSTUP_HOME="$root/usr/local/rustup" \
		CARGO_HOME="$t/cargo" RUSTUP_DIST_SERVER="file://$in" "$t/rustup-init" -y --no-modify-path \
		--profile minimal --default-host "$triple" --default-toolchain "$ver" "$@" >"$t/log" 2>&1 ||
		{ tail -n 20 "$t/log" >&2; exit 1; }
	if grep -rlF "$root" "$root/usr/local/rustup" >&2; then echo "dev: rustup wrote the build path" >&2; exit 1; fi
	rm -rf "$root/usr/local/rustup/downloads" "$root/usr/local/rustup/tmp"
	install -m 755 "$t/cargo/bin/rustup" "$root/usr/local/bin/rustup"
	for p in "$t"/cargo/bin/*; do
		p=${p##*/}
		[ "$p" = rustup ] || ln -sf rustup "$root/usr/local/bin/$p"
	done
	rm -rf "$t"
	# The user agent owns the rustup home: it can add a component when it
	# has network. A shell with no RUSTUP_HOME finds it by ~/.rustup.
	chown -R 1000:1000 "$root/usr/local/rustup"
	for h in root home/agent etc/skel; do ln -sfn /usr/local/rustup "$root/$h/.rustup"; done
	chown -h 1000:1000 "$root/home/agent/.rustup"
	install -m 755 "$in"/bin/* "$root/usr/local/bin/"
	tar -xzf "$in/zig.tar.gz" -C "$root/usr/local" --no-same-owner --no-overwrite-dir
	tar -xzf "$in/node.tar.gz" -C "$root/usr/local" --no-same-owner --no-overwrite-dir
	echo agent-box-dev >"$root/etc/podos-image"
	;;
browser)
	rm -f "$root/var/log/fontconfig.log"
	echo agent-box-browser >"$root/etc/podos-image"
	;;
dind)
	copy_files dind
	# newuidmap and newgidmap of Debian are setuid. In a container without
	# CAP_SYS_ADMIN the kernel then refuses the map, because root does not own
	# the new namespace. With a file capability the program keeps the uid of the
	# user, and needs less. The value is cap_setuid+ep and cap_setgid+ep.
	python3 -I - "$root" <<'P'
import os, struct, sys
for name, bit in (("newuidmap", 7), ("newgidmap", 6)):
    path = f"{sys.argv[1]}/usr/bin/{name}"
    os.chmod(path, 0o755)
    os.setxattr(path, "security.capability", struct.pack("<5I", 0x02000001, 1 << bit, 0, 0, 0))
P
	echo agent-box-dind >"$root/etc/podos-image"
	;;
web) "$here/hooks/web.sh" "$root" ;;
*) echo "usage: $0 base|build|agent|host|dev|browser|dind|web ROOT ..." >&2; exit 64 ;;
esac
