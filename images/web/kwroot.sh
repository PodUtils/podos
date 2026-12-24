#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Make the root image of the unkernel bundle from the root tar of the image
# web: an erofs file system with the label kwroot, which the base initramfs
# of the bundle mounts under a writable overlay.
#
#   images/web/kwroot.sh build ROOT.tar OUT      write OUT.erofs and OUT.json
#   images/web/kwroot.sh record ROOT.tar BUNDLE  boot it on the kernel bundle
#                                                and write boot-files.arm64
#
# The layout is that of the images of upstream (guest/lib/image.sh at
# kernels/unkernel/pin.env): zstd, all inodes first, then the files that a
# boot reads (boot-files.arm64), then the rest, and a header that says how
# much of the image a page fetches ahead. OUT.json says what a host must know
# of the system (README.md, "The descriptions"). The tools of upstream come from a
# sparse checkout with the podos patches of kernels/unkernel for them; zig
# builds mkfs.erofs (upstream pins zig for x86_64 and aarch64 hosts).
# `record` also needs node 24.20 or later on PATH; do it after a change of
# what a boot runs.
#
# Variables, for another system than this Debian: KWROOT_NAME (letters and digits; the
# name of the directory with the changes on the disk of a user), KWROOT_DIR
# (with cmdline and boot-files.ARCH), KWROOT_VERSION (the default is
# /etc/debian_version of the root), KWROOT_CHECKS (the parts of system/run.mjs,
# general,systemd,debian), KWROOT_FOLDERS (a directory in the home of the
# account, empty for none), WEB_UID, SOURCE_DATE_EPOCH.
# PODOS_WORK (default .work/images). KW_EROFS_COMPRESS and
# KW_EROFS_OPTS of upstream give a fast build for a test
# (zstd,level=1 and -C65536).
# Exit codes: 0 done, 1 a step failed, 2 a pin is wrong, 64 usage.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
mode="${1:-}"
[ $# -eq 3 ] && [ -f "$2" ] && { [ "$mode" = build ] || [ "$mode" = record ]; } || {
	echo "usage: $0 build ROOT.tar OUT | record ROOT.tar BUNDLE" >&2
	exit 64
}
tar="$(realpath "$2")" arg="$(realpath -m "$3")"
epoch="${SOURCE_DATE_EPOCH:-}" uid="${WEB_UID:-}"
. "$repo/kernels/lib.sh"
. "$repo/kernels/unkernel/pin.env"
. "$repo/images/pin.env"
. "$here/settings.env"
SOURCE_DATE_EPOCH="${epoch:-$SOURCE_DATE_EPOCH}" WEB_UID="${uid:-$WEB_UID}"
dir="$(realpath "${KWROOT_DIR:-$here}")"
work="${PODOS_WORK:-$repo/.work/images}/kwroot"
src="$work/unkernel" name="${KWROOT_NAME:-debian}"
case $name in *[!a-z0-9]*) die "KWROOT_NAME $name: letters and digits only" 64 ;; esac

# The sources of upstream at the pin, with the patches for the image tools and
# those for js/core, which `record` boots the bundle with.
sources() {
	local p u="$repo/kernels/unkernel/patches/unkernel" want list
	mapfile -t list < <(grep -lE '^\+\+\+ b/(guest/lib/image\.sh|guest/tools/|kernel/tools/env\.sh|js/core/)' "$u"/*.patch)
	[ "${#list[@]}" -gt 0 ] || die "no patches for the image tools in $u"
	want="$UNKERNEL_COMMIT $(cat "${list[@]}" | sha256sum | cut -c1-16)"
	[ "$(cat "$src/.podos" 2>/dev/null)" != "$want" ] || return 0
	log "the image tools of $UNKERNEL_REPO at ${UNKERNEL_COMMIT:0:8}" >&2
	mkdir -p "$src"
	git -C "$src" init -q
	git -C "$src" remote add origin "$UNKERNEL_REPO" 2>/dev/null || true
	git -C "$src" sparse-checkout set guest kernel/tools js include src
	git -C "$src" fetch -q --depth 1 --filter=blob:none origin "$UNKERNEL_COMMIT"
	git -C "$src" checkout -q --force --detach FETCH_HEAD
	[ "$(git -C "$src" rev-parse HEAD)" = "$UNKERNEL_COMMIT" ] || die "$src is not at $UNKERNEL_COMMIT" 2
	for p in "${list[@]}"; do
		git -C "$src" apply "$p" || die "patch does not apply: ${p##*/}"
	done
	printf '%s\n' "$want" >"$src/.podos"
}

# The image id, and the two files that the base initramfs and the SDK read
# (usr/lib/kw-distro, usr/lib/kw-image), added to a copy of the tar.
tag_tar() {
	python3 -I - "$1" "$2" "$name" "$SOURCE_DATE_EPOCH" "${KWROOT_VERSION:-}" <<'PY'
import hashlib, io, shutil, sys, tarfile
src, dst, name, epoch, version = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), sys.argv[5]
h = hashlib.sha256()
with open(src, "rb") as f:
    while block := f.read(1 << 20):
        h.update(block)
if not version:
    with tarfile.open(src) as t:
        version = t.extractfile("./etc/debian_version").read().decode().strip()
image = f"{name}-{version}-{h.hexdigest()[:16]}"
shutil.copyfile(src, dst)
with tarfile.open(dst, "a", format=tarfile.PAX_FORMAT) as t:
    for path, text in (("./usr/lib/kw-distro", name), ("./usr/lib/kw-image", image)):
        info = tarfile.TarInfo(path)
        data = (text + "\n").encode()
        info.size, info.mode, info.mtime = len(data), 0o644, epoch
        t.addfile(info, io.BytesIO(data))
print(image)
PY
}

# The descriptor of OUT.erofs.
descriptor() {
	python3 -I - "$1" "$2" "$name" "$dir/cmdline" "$3" "$WEB_UID" "${KWROOT_CHECKS:-general,systemd,debian}" "${KWROOT_FOLDERS-$WEB_FOLDERS}" <<'PY'
import hashlib, json, os, re, sys, tarfile
out, image, name, cmdline, tar, uid, checks, folders = sys.argv[1:]
h = hashlib.sha256()
with open(out + ".erofs", "rb") as f:
    while block := f.read(1 << 20):
        h.update(block)
with tarfile.open(tar) as t:
    users = t.extractfile("./etc/passwd").read().decode().splitlines()
    names = set(t.getnames())
user = next(u.split(":") for u in users if u.split(":")[2] == uid)
words = open(cmdline).read().strip()
# Where the host mounts folders of the PC (9p, as root). No field: no such place.
place = {"folders": {"path": f"{user[5]}/{folders}", "uid": int(user[2]), "gid": int(user[3])}} if folders else {}
# The longest silence of the words for the setup, if the root has them.
setup = {"settings": 300} if "./usr/lib/podos/guest-settings" in names else {}
if "./usr/lib/podos/guest-ports" in names:
    setup["container-ports"] = 30
if "./usr/lib/podos/guest-packages" in names:
    setup.update({"install": 900, "remove": 600, "check": 180, "try": 150, "manual": 180})
if "./usr/lib/podos/guest-import/__main__.py" in names:
    setup["import"] = 600
json.dump({
    "schema": "podos-machine-1", "engine": "unkernel", "arch": "arm64",
    "root": {"asset": os.path.basename(out) + ".erofs", "size": os.path.getsize(out + ".erofs"),
             "sha256": h.hexdigest(), "id": image, "name": name},
    "disks": {"base": {"label": "kwroot"}, "changes": {"label": "kwdata"}, "packages": {"label": "webpkgs"},
              "layers": {"label": "kwlayer-"}},
    "cmdline": words, "console": re.search(r"console=(\S+)", words).group(1),
    "user": {"name": user[0], "uid": int(user[2]), "home": user[5]},
    "agent": {"path": "/usr/lib/podos/guest", "version": 2,
              # Options that an older program does not know.
              "abilities": ["new-link", "new-link-ms"] if "./usr/lib/podos/guest-links" in names else [],
              "limits": {"ready": 120, "checkpoint": 10, "suspend": 20, "resume": 20, "identity": 60, "stop": 30, "space": 10, "serve": 0, "maintain": 600, "template": 300, **setup}},
    **place, "checks": checks.split(","),
}, open(out + ".json", "w"), indent=1)
PY
}

sources
export KW_DISTRO_OUT="$work/out" KW_DISTRO_DIR="$work/layout" KW_BASE_OUT="$work/base"
mkdir -p "$KW_DISTRO_OUT" "$KW_DISTRO_DIR" "$KW_BASE_OUT"
cp "$dir/boot-files.arm64" "$KW_DISTRO_DIR/boot-files"
if [ "$mode" = record ]; then
	export KW_DISTRO_TRACE=1
	cp "$arg" "$KW_BASE_OUT/unkernel.wasm"
fi
# shellcheck disable=SC1091
. "$src/guest/lib/env.sh"
# shellcheck disable=SC1091
. "$src/guest/lib/image.sh"
# The functions of upstream read these. A traced boot is slow, and the work of
# each day, 15 s after a boot, must not get into the list.
# shellcheck disable=SC2034
KW_TRACE_BOOT=(--net --mem 512 --append "$(cat "$dir/cmdline") systemd.mask=guest-maintenance.timer systemd.mask=guest-repair.timer")
# The settings of a user belong to the first start of a machine.
# shellcheck disable=SC2034
KW_BOOT_SCRIPT='/usr/lib/podos/guest ready; /usr/lib/podos/guest settings --host web --name User --zone Etc/UTC --keyboard us --language C.UTF-8' \
	KW_BOOT_FILES=usr/share/terminfo/x/xterm-256color
mzblocks=0
id=$(tag_tar "$tar" "$KW_DISTRO_OUT/$name.tar")
uuid=$(printf '%s' "$id" | sha256sum | sed -E 's/^(.{8})(.{4}).(.{3}).(.{3})(.{12}).*/\1-\2-4\3-8\4-\5/')
# shellcheck disable=SC2154 # guest: env.sh of upstream sets it
bin=$("$guest/tools/erofs-utils.sh")
log "erofs $id"
tmp="$KW_DISTRO_OUT/$name.erofs.tmp"
distro_erofs "$name" "$KW_DISTRO_OUT/$name.tar" "$uuid" "$SOURCE_DATE_EPOCH" "$bin"
distro_hint "$tmp" "$name" "$id" "$bin" "$KW_DISTRO_OUT/$name.boot" "$mzblocks" "$KW_DISTRO_OUT/$name.warm"
"$bin/fsck.erofs" "$tmp" >/dev/null || die "the erofs image is broken"
# The file capabilities and the other extended attributes of the root are in the
# image: a file without its own would only fail in the hands of a user.
while read -r f; do
	grep -q 'Xattr size: [1-9]' < <("$bin/dump.erofs" --path="$f" "$tmp") || die "$f has lost its extended attributes"
done < <(python3 -I -c 'import sys, tarfile
for m in tarfile.open(sys.argv[1]):
    if m.isreg() and any(k.startswith("SCHILY.xattr.") for k in m.pax_headers): print(m.name.removeprefix("."))' "$tar")
if [ "$mode" = record ]; then
	{
		echo "# SPDX-License-Identifier: 0BSD"
		echo "# The files that a boot of the image web on the unkernel bundle reads up to"
		echo "# the prompt, and guest settings after it: the image has them first, and a page"
		echo "# fetches them in one request. Recorded by images/web/kwroot.sh record; do not edit by hand."
		grep -v '^#' "$KW_DISTRO_DIR/boot-files"
	} >"$dir/boot-files.arm64"
	log "recorded $dir/boot-files.arm64"
else
	# The header has at 24 how much a page fetches before the first start. 0:
	# there are no boot files, and a page fetches the whole image.
	ahead=$(od -An -t u8 -j 24 -N 8 "$tmp" | tr -d ' ')
	[ "$ahead" -gt 0 ] || die "no boot files in $dir/boot-files.arm64: run $0 record first"
	log "a page fetches $((ahead >> 20)) of $(($(stat -c %s "$tmp") >> 20)) MiB before the first start"
	mv "$tmp" "$arg.erofs"
	descriptor "$arg" "$id" "$tar"
fi
rm -f "${KW_DISTRO_OUT:?}/${name:?}.erofs.tmp" "${KW_DISTRO_OUT:?}/${name:?}.tar" \
	"${KW_DISTRO_OUT:?}/${name:?}.boot" "${KW_DISTRO_OUT:?}/${name:?}.warm"
