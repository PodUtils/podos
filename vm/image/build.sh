#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Build ubuntu-vm: the root disk of a VM that is an ordinary process
# (vm/README.md). Ubuntu 24.04 from a pinned snapshot, with Docker, Podman,
# Tailscale and Node.js, as one ext4 file system with no partition table.
#
#   vm/image/build.sh [all|root|disk|dist]
#
# Steps (all: in this order):
#   root  mmdebstrap: the packages (packages.list, the packages of pin.env),
#         the files (files/) and the settings (settings.sh): root.tar
#   disk  audit.sh on the unpacked root, then the ext4 file system
#   dist  ubuntu-vm-amd64.ext4.zst with its package list, BUILDINFO, the
#         manifest and SHA256SUMS in $OUT
# Needs root, mmdebstrap, ubuntu-keyring (or the keyring of an Ubuntu
# host), e2fsprogs, zstd, acl, libcap2-bin. amd64 only.
# Variables: PODOS_WORK (default .work/vm), PODOS_DL, OUT, AUDIT_WORDS
# (audit.sh), PODOS_MMDEBSTRAP_MODE (default root; unshare on a container
# host that refuses mknod), ZSTD_LEVEL (default 19).
# Exit codes: 0 done, 1 a step failed, 2 a checksum is wrong, 3 the audit
# found something, 64 usage.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
step="${1:-all}"
work="${PODOS_WORK:-$repo/.work/vm}"
. "$repo/kernels/lib.sh"
. "$here/pin.env"
. "$repo/images/tools/mirror.sh"
export SOURCE_DATE_EPOCH
id=ubuntu-vm-amd64
w="$work/image"
out="${OUT:-$work/out/$id}"
mkdir -p "$w"
export PATH="$PATH:/usr/sbin:/sbin"
# A UUID from a name, so that each rebuild gives the same file system.
uuid() { printf '%s' "podos-$1" | sha256sum | sed -E 's/^(.{8})(.{4})(.{4})(.{4})(.{12}).*/\1-\2-\3-\4-\5/'; }

# inputs DIR: what the hooks of mmdebstrap copy into the root.
inputs() {
	local d="$1" n u s f t="$1/files"
	rm -rf "${d:?}" && mkdir -p "$d/debs" "$t"
	for n in $DEBS; do
		u="${n}_URL" s="${n}_SHA256"
		f="$(fetch "${!u}" "${!s}")"
		cp "$f" "$d/debs/"
	done
	cp -R "$here/files/." "$t/"
	# A checkout can have other modes: 0755 for directories and programs.
	find "$t" -type d -exec chmod 755 {} +
	find "$t" -type f -exec chmod 644 {} +
	chmod 755 "$t/usr/lib/podos/vm-seed" "$t/usr/lib/podos/vm-gpu" "$t/usr/sbin/mount.hostfs" "$t/usr/lib/systemd/system-shutdown/podos-vm"
	f="$(fetch "$DOCKER_KEY_URL" "$DOCKER_KEY_SHA256")"
	install -D -m 644 "$f" "$t/etc/apt/keyrings/docker.asc"
	f="$(fetch "$NODE_KEY_URL" "$NODE_KEY_SHA256")"
	install -D -m 644 "$f" "$t/etc/apt/keyrings/nodesource.asc"
	f="$(fetch "$TAILSCALE_KEY_URL" "$TAILSCALE_KEY_SHA256")"
	install -D -m 644 "$f" "$t/usr/share/keyrings/tailscale-archive-keyring.gpg"
	f="$(fetch "$NVIDIA_KEY_URL" "$NVIDIA_KEY_SHA256")"
	install -D -m 644 "$f" "$t/etc/apt/keyrings/nvidia-container-toolkit.asc"
	printf '%s\n' "127.0.0.1 localhost" "::1 ip6-localhost ip6-loopback" "fe00::0 ip6-localnet" "ff00::0 ip6-mcastprefix" \
		"ff02::1 ip6-allnodes" "ff02::2 ip6-allrouters" >"$t/etc/hosts"
	echo ubuntu-vm >"$t/etc/hostname"
	tar -C "$t" --owner=0 --group=0 --numeric-owner -cf "$d/files.tar" .
	install -m 755 "$here/settings.sh" "$here/clean.sh" "$here/hook.sh" "$d/"
}

step_root() {
	local inc mirror comp="main universe" d="$w/in"
	mirror_start "$here/kept.env"
	mirror="$PODOS_MIRROR/ubuntu/$UBUNTU_SNAPSHOT"
	inputs "$d"
	inc="$(grep -v -e '^#' -e '^$' "$here/packages.list" | paste -sd, -)"
	log "mmdebstrap $UBUNTU_SUITE at $UBUNTU_SNAPSHOT"
	mmdebstrap --mode="${PODOS_MMDEBSTRAP_MODE:-root}" --variant=minbase --architectures=amd64 --include="$inc" \
		--components="${comp// /,}" --keyring=/usr/share/keyrings/ubuntu-archive-keyring.gpg \
		--aptopt='Acquire::Check-Valid-Until "false"' --aptopt='APT::Install-Recommends "true"' --aptopt='Acquire::Retries "8"' \
		--dpkgopt=force-unsafe-io --skip=output/dev --customize-hook="'$d/hook.sh' \"\$1\" '$d'" \
		"$UBUNTU_SUITE" "$w/root.tmp.tar" \
		"deb [check-valid-until=no] $mirror $UBUNTU_SUITE $comp" \
		"deb [check-valid-until=no] $mirror $UBUNTU_SUITE-updates $comp" \
		"deb [check-valid-until=no] $mirror $UBUNTU_SUITE-security $comp" \
		>"$w/mmdebstrap.log" 2>&1 || { tail -n 40 "$w/mmdebstrap.log" >&2; die "mmdebstrap failed"; }
	mv "$w/root.tmp.tar" "$w/root.tar"
	log "root.tar: $(du -m "$w/root.tar" | cut -f1) MiB, sha256 $(sha256sum <"$w/root.tar" | cut -c1-64)"
}

step_disk() {
	local tree="$w/tree" img="$w/disk.ext4"
	rm -rf "${tree:?}" "${img:?}" && mkdir -p "$tree"
	# A build directory can give its rights to all that is made in it.
	setfacl -b -k "$tree" 2>/dev/null || true
	tar -xpf "$w/root.tar" --numeric-owner --xattrs --xattrs-include='*' -C "$tree"
	grep -q cap_net_raw < <(getcap "$tree/usr/bin/ping") || die "the capabilities of the files are lost"
	"$here/audit.sh" "$tree" || exit 3
	cp "$tree/usr/share/podos/ubuntu-vm.packages" "$w/packages.txt"
	log "ext4 $id"
	# The group descriptors have room to grow to some TB (resize2fs).
	E2FSPROGS_FAKE_TIME="$SOURCE_DATE_EPOCH" mke2fs -q -t ext4 -L podos-vm -U "$(uuid "$id")" -m 1 -i 32768 \
		-O '^orphan_file,^metadata_csum_seed' -E "hash_seed=$(uuid "$id-hash"),root_owner=0:0,lazy_itable_init=1,nodiscard" \
		-d "$tree" "$img" 8G
	# mke2fs -d copies atime and ctime of the extraction: set them.
	(cd "$tree" && find . -mindepth 1 -printf '%P\n') | LC_ALL=C sort |
		awk -v t="@$SOURCE_DATE_EPOCH" 'BEGIN { print "sif / atime " t; print "sif / ctime " t }
			{ gsub(/"/, "\\\""); print "sif \"/" $0 "\" atime " t; print "sif \"/" $0 "\" ctime " t }' >"$w/times"
	# The kernel does not fill the empty inode tables in the background: the file
	# of the host stays small. A default of the disk, not a word for each launcher.
	echo "ssv mount_opts noinit_itable" >>"$w/times"
	E2FSPROGS_FAKE_TIME="$SOURCE_DATE_EPOCH" debugfs -w -f "$w/times" "$img" >/dev/null 2>"$w/times.log"
	grep -q "^Mount options: *noinit_itable" < <(dumpe2fs -h "$img" 2>/dev/null) || die "debugfs did not set the mount options"
	e2fsck -fn "$img" >"$w/e2fsck.log" 2>&1 || { cat "$w/e2fsck.log" >&2; die "e2fsck: the image is not clean"; }
	rm -rf "${tree:?}"
}

step_dist() {
	local img="$w/disk.ext4"
	rm -rf "${out:?}" && mkdir -p "$out"
	EXT4_SUM=$(sha256sum <"$img" | cut -c1-64)
	EXT4_SIZE=$(stat -c %s "$img")
	export EXT4_SUM EXT4_SIZE
	log "zstd -${ZSTD_LEVEL:-19}"
	# A window of 128 MiB: unpack with zstd -d --long=27.
	zstd -q -f -T0 "-${ZSTD_LEVEL:-19}" --long=27 "$img" -o "$out/$id.ext4.zst"
	cp "$w/packages.txt" "$out/$id.packages.txt"
	{
		echo "image $id: Ubuntu $UBUNTU_SUITE at snapshot $UBUNTU_SNAPSHOT, SOURCE_DATE_EPOCH $SOURCE_DATE_EPOCH"
		echo "ext4 (decompressed) sha256 $EXT4_SUM, $EXT4_SIZE bytes; $(zstd -V | sed -n 1p)"
		(cd "$here" && sha256sum pin.env packages.list ./*.sh && find files -type f | LC_ALL=C sort | xargs sha256sum)
	} >"$out/$id.BUILDINFO.txt"
	python3 -I "$here/artifact.py" "$out" "$id" "$SOURCE_DATE_EPOCH" || die "cannot write the manifest"
	(cd "$out" && sha256sum -- * | grep -v ' SHA256SUMS$' >SHA256SUMS)
	log "artifacts of $id in $out"
	cat "$out/SHA256SUMS"
}

case "$step" in
all) step_root; step_disk; step_dist ;;
root) step_root ;;
disk) step_disk ;;
dist) step_dist ;;
*) echo "usage: $0 [all|root|disk|dist]" >&2; exit 64 ;;
esac
