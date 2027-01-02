#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Build one podos userland image for one architecture (docs/design.md,
# section 4): roots by mmdebstrap from a pinned Debian snapshot, OCI layers
# by a deterministic tar diff, and the formats OCI, erofs and ext4.
#
#   images/build.sh IMAGE ARCH [all|roots|layers|formats|check|smoke|dist|profile]
#
#   IMAGE  agent-box; agent-box-dev, agent-box-browser or agent-box-dind
#          (agent-box with one more layer: dev, browser or dind); host; or web
#          (images/web/README.md)
#   ARCH   amd64 or arm64 (the host must run the architecture: natively, or
#          with qemu-user in binfmt_misc)
#
# Steps (all: in this order):
#   roots    mmdebstrap: base, base+build, base+build+LEAF... (root tars)
#   layers   the OCI layers base, build and each LEAF (tools/layerdiff.py);
#            web has no layer build
#   formats  IMAGE-ARCH.oci.tar, IMAGE-ARCH.erofs, IMAGE-ARCH.ext4 (dist
#            publishes the ext4 image as IMAGE-ARCH.ext4.zst); for web on
#            arm64 also web-arm64.kwroot.erofs (images/web/kwroot.sh)
#   check    the trust line (tools/trustcheck.py)
#   smoke    run the tools of the image in a chroot of its root; check
#            that a shell that is not interactive prints nothing, and
#            that the units have no ordering cycle (boot/units.sh)
#   dist     move the formats to $OUT with the package list and SHA256SUMS
#
# Needs root (mmdebstrap --mode=root, chroot, an ext4 tree with owners),
# mmdebstrap, debian-archive-keyring, erofs-utils, e2fsprogs, zstd, python3.
# Variables: PODOS_WORK (default .work/images), PODOS_DL, PODOS_MMDEBSTRAP_MODE
# (default root; unshare on a container host that refuses mknod), OUT
# (default $PODOS_WORK/out/IMAGE-ARCH).
# Exit codes: 0 done, 1 a step failed, 2 a checksum is wrong, 3 the trust
# check failed, 4 the smoke test failed, 64 usage.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/.." && pwd)"
image="${1:-}" arch="${2:-}" step="${3:-all}"
case "$image:$arch" in
agent-box:a??64 | agent-box-dev:a??64 | agent-box-browser:a??64 | agent-box-dind:a??64 | host:a??64 | web:a??64) ;;
*) echo "usage: $0 agent-box|agent-box-dev|agent-box-browser|agent-box-dind|host|web amd64|arm64 [all|roots|layers|formats|check|smoke|dist|profile]" >&2; exit 64 ;;
esac
work="${PODOS_WORK:-$repo/.work/images}"
. "$repo/kernels/lib.sh"
. "$here/pin.env"
export SOURCE_DATE_EPOCH
# The layers below the leaves, the leaf layers of the image, the image
# below the last leaf (its root tar is the lower side of the last layer), and
# the user of the image (uid 1000).
stack="base build" user=agent
case "$image" in
agent-box) leaves="agent" below=build ;;
agent-box-*) leaves="agent ${image#agent-box-}" below=agent-box ;;
host) leaves="host" below=build user="" ;;
web) stack="base" leaves="web" below=base user="$(. "$here/web/settings.env" && echo "$WEB_USER")"
	components="$(. "$here/web/settings.env" && echo "$WEB_COMPONENTS")" ;;
esac
w="$work/$arch"
out="${OUT:-$work/out/$image-$arch}"
mkdir -p "$w"

case "$arch" in
amd64) triple=x86_64-unknown-linux-gnu ;;
arm64) triple=aarch64-unknown-linux-gnu ;;
*) echo "build.sh: unknown architecture $arch (amd64 or arm64)" >&2; exit 64 ;;
esac
pkgs() { { grep -v -e '^#' -e '^$' "$here/layers/$1.list" || true; } | paste -sd, -; }
. "$here/tools/mirror.sh"
hook="$here/hooks/customize.sh"

# mmdebstrap_root OUT LAYER...: a root tar with the packages and the hooks
# of each LAYER, in order.
mmdebstrap_root() {
	local outtar="$1" inc="" parts=main l p
	shift
	mirror_start
	local snap="$PODOS_MIRROR/archive"
	local hooks=(--customize-hook="\"$here/tools/mirror.sh\" \"\$1\"")
	for l in "$@"; do
		p="$(pkgs "$l")"
		[ -z "$p" ] || inc="$inc,$p"
		case "$l" in
		base) hooks+=(--customize-hook="\"$hook\" base \"\$1\"") ;;
		build) hooks+=(--customize-hook="\"$hook\" build \"\$1\" \"$rust\" $triple") ;;
		agent) hooks+=(--customize-hook="\"$hook\" agent \"\$1\"") ;;
		host) hooks+=(--customize-hook="\"$hook\" host \"\$1\" \"$podssh\"") ;;
		web) hooks+=(--customize-hook="\"$hook\" web \"\$1\"") parts="$components" ;;
		browser | dind) hooks+=(--customize-hook="\"$hook\" $l \"\$1\"") ;;
		dev) hooks+=(--customize-hook="\"$hook\" dev \"\$1\" \"$devin\" $triple $RUST_VERSION \"$RUST_MUSL_TARGETS\"") ;;
		esac
	done
	log "mmdebstrap $arch: $*"
	mmdebstrap --mode="${PODOS_MMDEBSTRAP_MODE:-root}" --variant=minbase --architectures="$arch" --include="${inc#,}" \
		--keyring=/usr/share/keyrings/debian-archive-keyring.gpg \
		--aptopt='Acquire::Check-Valid-Until "false"' --skip=output/dev --skip=cleanup/apt/lists \
		"${hooks[@]}" "$DEBIAN_SUITE" "$outtar.tmp.tar" \
		"deb [check-valid-until=no] $snap/debian/$DEBIAN_SNAPSHOT $DEBIAN_SUITE $parts" \
		"deb [check-valid-until=no] $snap/debian/$DEBIAN_SNAPSHOT $DEBIAN_SUITE-updates $parts" \
		"deb [check-valid-until=no] $snap/debian-security/$DEBIAN_SNAPSHOT $DEBIAN_SUITE-security $parts" \
		>"$outtar.log" 2>&1 || { tail -n 30 "$outtar.log" >&2; die "mmdebstrap failed ($*)"; }
	mv "$outtar.tmp.tar" "$outtar"
}

# pinned NAME: fetch NAME_URL_ARCH with NAME_SHA256_ARCH of pin.env.
pinned() { local u="${1}_URL_$arch" s="${1}_SHA256_$arch"; fetch "${!u}" "${!s}"; }

# Stage only the dev profile's compiler and runtime. Use the same archives
# and layout as hooks/customize.sh. Never use Zig from the kernel profile.
step_profile() {
	local d="$w/profile-tools" p upper f dir version expected
	for p in zig node; do
		upper=${p^^}
		dir="$d/$p"
		if [[ ! -x "$dir/bin/$p" ]]; then
			f=$(pinned "$upper")
			mkdir -p "$d"
			local stage
			stage=$(mktemp -d "$d/$p.XXXXXXXX")
			tar --no-same-owner -xzf "$f" -C "$stage" || { rm -rf "$stage"; die "cannot extract $p"; }
			[[ ! -e "$dir" ]] || { rm -rf "$stage"; die "incomplete image profile: $dir"; }
			mv -T "$stage" "$dir" || { rm -rf "$stage"; die "cannot install $p"; }
		fi
		if [[ $p == zig ]]; then
			expected=$ZIG_VERSION
			version=$("$dir/bin/$p" version) || die "image: cannot run $p"
		else
			expected=v$NODE_VERSION
			version=$("$dir/bin/$p" --version) || die "image: cannot run $p"
		fi
		[[ $version == "$expected" ]] || die "image: expected $p $expected, got $version" 2
	done
	if [[ ${PODOS_PROFILE_SMOKE:-0} == 1 ]]; then
		local tmp
		tmp=$(mktemp -d)
		( trap 'rm -rf "$tmp"' EXIT
		  printf '%s\n' 'int main(void) { return 0; }' >"$tmp/test.c"
		  timeout 60 "$d/zig/bin/zig" cc -static "$tmp/test.c" -o "$tmp/test"
		  timeout 5 "$tmp/test"
		  timeout 5 "$d/node/bin/node" --eval 'if (1 + 1 !== 2) process.exit(1)'
		)
	fi
}

# link SRC DST: a hard link, or a copy across file systems.
link() { ln -f "$1" "$2" 2>/dev/null || cp "$1" "$2"; }

# The inputs of the dev step (hooks/customize.sh dev) in $devin: rustup,
# a dist mirror of the pinned toolchain for rustup, and the static programs.
dev_inputs() {
	local f u s n
	devin="$w/dev-inputs"
	rm -rf "$devin" && mkdir -p "$devin/bin" "$devin/dist"
	f=$(pinned RUSTUP) && link "$f" "$devin/rustup-init"
	f=$(fetch "$RUST_MANIFEST_URL" "$RUST_MANIFEST_SHA256")
	link "$f" "$devin/dist/channel-rust-$RUST_VERSION.toml"
	(cd "$devin/dist" && sha256sum "channel-rust-$RUST_VERSION.toml" >"channel-rust-$RUST_VERSION.toml.sha256")
	# shellcheck disable=SC2086
	python3 -I "$here/tools/rustdist.py" "$f" "$triple" $RUST_MUSL_TARGETS >"$w/rustdist.txt"
	while read -r u s; do
		case "$u" in https://static.rust-lang.org/dist/*) ;; *) die "rustdist: $u is not on static.rust-lang.org" ;; esac
		f=$(fetch "$u" "$s")
		mkdir -p "$(dirname "$devin/${u#https://static.rust-lang.org/}")"
		link "$f" "$devin/${u#https://static.rust-lang.org/}"
	done <"$w/rustdist.txt"
	for n in CARGO_ZIGBUILD CARGO_DENY ACTIONLINT SHELLCHECK; do
		f=$(pinned "$n") && link "$f" "$devin/bin/$(echo "$n" | tr 'A-Z_' 'a-z-')"
	done
	f=$(pinned ZIG) && link "$f" "$devin/zig.tar.gz"
	f=$(pinned NODE) && link "$f" "$devin/node.tar.gz"
}

step_roots() {
	[ -f "$w/root-base.tar" ] || mmdebstrap_root "$w/root-base.tar" base
	if [ "$stack" != base ]; then
		rust="$(pinned RUST)"
		podssh="$(pinned PODSSH)"
		[ -f "$w/root-build.tar" ] || mmdebstrap_root "$w/root-build.tar" base build
	fi
	if [ "$below" = agent-box ]; then
		[ -f "$w/root-agent-box.tar" ] || mmdebstrap_root "$w/root-agent-box.tar" base build agent
	fi
	[ "$image" != agent-box-dev ] || dev_inputs
	# shellcheck disable=SC2086
	mmdebstrap_root "$w/root-$image.tar" $stack $leaves
	[ -z "${devin:-}" ] || rm -rf "$devin"
}

# The layer files of the image, in order.
layer_files() {
	local l
	for l in $stack $leaves; do printf '%s\n' "$w/layer-$l.tar"; done
}

step_layers() {
	python3 -I "$here/tools/layerdiff.py" - "$w/root-base.tar" "$w/layer-base.tar" "$SOURCE_DATE_EPOCH"
	[ "$stack" = base ] ||
		python3 -I "$here/tools/layerdiff.py" "$w/root-base.tar" "$w/root-build.tar" "$w/layer-build.tar" "$SOURCE_DATE_EPOCH"
	if [ "$below" = agent-box ]; then
		python3 -I "$here/tools/layerdiff.py" "$w/root-build.tar" "$w/root-agent-box.tar" "$w/layer-agent.tar" "$SOURCE_DATE_EPOCH"
	fi
	python3 -I "$here/tools/layerdiff.py" "$w/root-$below.tar" "$w/root-$image.tar" "$w/layer-${leaves##* }.tar" "$SOURCE_DATE_EPOCH"
}

# A UUID from the name, so that each rebuild gives the same file system.
uuid() { printf '%s' "podos-$1" | sha256sum | sed -E 's/^(.{8})(.{4})(.{4})(.{4})(.{12}).*/\1-\2-\3-\4-\5/'; }

step_formats() {
	local id="$image-$arch" tree="$w/tree-$image" mb
	rm -rf "$w/oci-$image" && mkdir -p "$w/oci-$image"
	log "OCI $id"
	mapfile -t layers < <(layer_files)
	python3 -I "$here/tools/oci.py" "$w/oci-$image" "$arch" "$SOURCE_DATE_EPOCH" "$image:debian13" \
		"${layers[@]}" >"$w/$id.manifest-digest"
	python3 -I "$here/tools/ocicheck.py" "$w/oci-$image" || die "the OCI layout of $id is broken"
	tar --sort=name --mtime="@$SOURCE_DATE_EPOCH" --owner=0 --group=0 --numeric-owner \
		-C "$w/oci-$image" -cf "$w/$id.oci.tar" .
	rm -rf "$w/oci-$image"
	log "erofs $id"
	rm -f "$w/$id.erofs"
	mkfs.erofs --quiet --tar=f -zlz4hc -T "$SOURCE_DATE_EPOCH" -U "$(uuid "$id")" -L podos \
		"$w/$id.erofs" "$w/root-$image.tar"
	log "ext4 $id"
	rm -rf "$tree" && mkdir -p "$tree"
	tar -xpf "$w/root-$image.tar" --numeric-owner --xattrs --xattrs-include='*' -C "$tree"
	# Room for the first boot of a VM (keys, logs, a swap file): 1 GiB
	# more than the tree needs. The file is sparse.
	mb=$(( $(du -sm "$tree" | cut -f1) * 13 / 10 + 1024 ))
	rm -f "$w/$id.ext4"
	E2FSPROGS_FAKE_TIME="$SOURCE_DATE_EPOCH" mke2fs -q -t ext4 -L podos -U "$(uuid "$id")" \
		-E "hash_seed=$(uuid "$id-hash"),root_owner=0:0" -d "$tree" "$w/$id.ext4" "${mb}M"
	# mke2fs -d copies atime and ctime from the extracted tree (the time of
	# the extraction): set both to SOURCE_DATE_EPOCH on each inode.
	(cd "$tree" && find . -mindepth 1 -printf '%P\n') | LC_ALL=C sort |
		awk -v t="@$SOURCE_DATE_EPOCH" 'BEGIN { print "sif / atime " t; print "sif / ctime " t }
			{ gsub(/"/, "\\\""); print "sif \"/" $0 "\" atime " t; print "sif \"/" $0 "\" ctime " t }' \
			>"$w/$id.times"
	E2FSPROGS_FAKE_TIME="$SOURCE_DATE_EPOCH" debugfs -w -f "$w/$id.times" "$w/$id.ext4" >/dev/null 2>"$w/$id.times.log"
	rm -f "$w/$id.times"
	[ "$id" != web-arm64 ] || "$here/web/kwroot.sh" build "$w/root-web.tar" "$w/$id.kwroot"
}

step_check() {
	# Each variant keeps the trust line of agent-box.
	local line="$image"
	[ "$below" != agent-box ] || line=agent-box
	python3 -I "$here/tools/trustcheck.py" "$w/root-$image.tar" "$line" || exit 3
}

step_smoke() {
	local tree="$w/tree-$image" cmds rc out
	[ -d "$tree/usr" ] || die "no tree: run the formats step first"
	case "$image" in
	agent-box) cmds='id agent; rustc --version; cargo --version; docker --version; nft --version; wg --version; sudo -V | sed -n 1p; test -x /usr/lib/podos/swapfile' ;;
	host) cmds='podssh --version; rustc --version; nft --version' ;;
	web) cmds="id $user"'; sudo -V | sed -n 1p; systemctl --version | sed -n 1p; networkctl --version | sed -n 1p; resolvectl --version | sed -n 1p; test -s /usr/lib/udev/hwdb.bin; apt-cache policy nginx | grep Candidate' ;;
	agent-box-dev) cmds="id agent; test -x /usr/lib/podos/swapfile; su - agent -c 'sh /podos-smoke.sh ${triple/-gnu/-musl} $RUST_VERSION'" ;;
	agent-box-browser) cmds="su - agent -c 'sh /podos-smoke.sh'" ;;
	agent-box-dind) cmds="sh /podos-smoke.sh" ;;
	esac
	# A new UTS namespace with the host name of the image (etc/hosts): the
	# output must not hold the name of the build host. A new network
	# namespace: no tool may reach the network (the dev tools work offline).
	local run=(unshare --uts --net /bin/sh -c 'hostname podos && exec chroot "$1" /bin/sh -ec "$2"' - "$tree")
	case "$image" in agent-box-browser | agent-box-dind) run=("$here/boot/boxrun.sh" "$tree" /bin/sh -ec) ;; esac
	[ "$below" != agent-box ] || install -m 755 "$here/boot/${image#agent-box-}smoke.sh" "$tree/podos-smoke.sh"
	log "smoke $image-$arch: $cmds"
	# /proc: glibc resolves $ORIGIN of a program (rustc) through it.
	mount -t proc proc "$tree/proc"
	# /dev: a recursive bind of the host /dev, for the nodes that the tools
	# open (cargo, zig). Not a tmpfs with mknod: a container host mounts a
	# new tmpfs with nodev, and binds each node of its /dev on its own. The
	# rm of the tree below checks first that no mount is left in it.
	mkdir -p "$tree/dev"
	mount --rbind /dev "$tree/dev"
	mount --make-rslave "$tree/dev"
	rc=0
	"${run[@]}" "$cmds" >"$w/smoke-$image.txt" 2>&1 || rc=$?
	# A shell that is not interactive prints nothing on stdout (no motd, no
	# banner of a profile file): scripts parse its output (GitHub #21).
	local sh quiet='bash -l -c true;sh -c true;sh -l -c true'
	[ -z "$user" ] || quiet="$quiet;su - $user -c true;su $user -c 'bash -l -c true'"
	while IFS= read -r sh; do
		out=$(chroot "$tree" /bin/sh -c "$sh" 2>/dev/null </dev/null) || true
		out=${out:0:200}
		if [ -n "$out" ]; then
			echo "quiet shell: $sh: stdout is not empty: $out" >>"$w/smoke-$image.txt"
			rc=4
		else
			echo "quiet shell: $sh: no stdout" >>"$w/smoke-$image.txt"
		fi
	done <<<"${quiet//;/$'\n'}"
	umount "$tree/proc"
	# In a user namespace (tools/container.sh) the mounts below /dev are one
	# locked group: umount takes them only together with the top one.
	umount -R "$tree/dev" 2>/dev/null || umount -l "$tree/dev"
	rm -f "$tree/podos-smoke.sh"
	# No ordering cycle in the units of the image, and the cycle fixture
	# must make the unit check fail.
	"$here/boot/units.sh" "$tree" >>"$w/smoke-$image.txt" 2>&1 || rc=4
	"$here/boot/units.sh" --self-test "$tree" >>"$w/smoke-$image.txt" 2>&1 || rc=4
	cat "$w/smoke-$image.txt"
	[ "$rc" = 0 ] || exit 4
	! grep -q " $tree/" /proc/mounts || die "a mount is left in $tree"
	rm -rf "$tree"
}

step_dist() {
	local id="$image-$arch" f ext4sum ext4size
	rm -rf "$out" && mkdir -p "$out"
	for f in oci.tar erofs; do mv "$w/$id.$f" "$out/"; done
	if [ "$id" = web-arm64 ]; then
		for f in kwroot.erofs kwroot.json; do mv "$w/$id.$f" "$out/"; done
	fi
	# The ext4 image is mostly free space, and a release asset is at most
	# 2 GiB: publish it compressed (zstd, one thread, the same bytes each
	# time for one zstd version). The hash of the ext4 itself goes to
	# BUILDINFO: it does not depend on the zstd version.
	ext4sum=$(sha256sum <"$w/$id.ext4" | cut -c1-64)
	ext4size=$(stat -c %s "$w/$id.ext4")
	zstd -q -T1 -10 --no-progress -f "$w/$id.ext4" -o "$out/$id.ext4.zst"
	rm -f "$w/$id.ext4"
	tar -xOf "$w/root-$image.tar" ./var/lib/dpkg/status |
		awk '/^Package:/ { p = $2 } /^Version:/ { print p " " $2 }' | LC_ALL=C sort >"$out/$id.packages.txt"
	{
		echo "image $id: Debian $DEBIAN_SUITE at snapshot $DEBIAN_SNAPSHOT, SOURCE_DATE_EPOCH $SOURCE_DATE_EPOCH"
		echo "OCI manifest $(cat "$w/$id.manifest-digest")"
		echo "ext4 (decompressed) sha256 $ext4sum, $ext4size bytes; $(zstd -V | sed -n 1p)"
		[ "$stack" = base ] || echo "Rust $RUST_VERSION; podssh $PODSSH_VERSION"
		[ "$image" != agent-box-dev ] || echo "rustup $RUSTUP_VERSION; zig $ZIG_VERSION;" \
			"cargo-zigbuild $CARGO_ZIGBUILD_VERSION; cargo-deny $CARGO_DENY_VERSION; actionlint $ACTIONLINT_VERSION;" \
			"shellcheck $SHELLCHECK_VERSION; node $NODE_VERSION"
		(cd "$here" && sha256sum pin.env layers/*.list hooks/*.sh web/*.list tools/*.py boot/*smoke.sh boot/boxrun.sh)
		# The fixture of units.sh has two ordering cycles, and systemd names the
		# unit that it breaks first in a random order: leave those lines out, so
		# that two builds of one commit give the same BUILDINFO (T-107).
		[ -f "$w/smoke-$image.txt" ] && { grep -v ' podos-cycle-[ab]\.service' "$w/smoke-$image.txt" || true; } | sed 's/^/smoke: /'
	} >"$out/$id.BUILDINFO.txt"
	(cd "$out" && sha256sum -- * | grep -v ' SHA256SUMS$' >SHA256SUMS)
	log "artifacts of $id in $out"
	cat "$out/SHA256SUMS"
}

case "$step" in
profile) [[ $image == agent-box-dev ]] || die "profile requires agent-box-dev" 64; step_profile ;;
all) step_roots; step_layers; step_formats; step_check; step_smoke; step_dist ;;
roots) step_roots ;;
layers) step_layers ;;
formats) step_formats ;;
check) step_check ;;
smoke) step_smoke ;;
dist) step_dist ;;
*) echo "usage: $0 IMAGE ARCH [all|roots|layers|formats|check|smoke|dist|profile]" >&2; exit 64 ;;
esac
