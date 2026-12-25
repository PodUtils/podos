#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Flatten the output directories of the kernel builds into one directory
# of release assets with one SHA256SUMS and the release notes.
#
#   kernels/release-assets.sh IN OUT
#
# IN holds one directory per build: kernel-TARGET (kernels/linux/build.sh
# OUT), lkl (kernels/lkl/build.sh OUT) or unkernel (kernels/unkernel/build.sh
# OUT). Each asset of a Linux target gets the prefix TARGET-, each LKL asset
# the prefix lkl-; the unkernel assets keep their names,
# which the unkernel SDK expects (unkernel.wasm, NAME.erofs, distros.json).
# Exit codes: 0 done, 1 an input is missing or a manifest is wrong, 64 usage.
set -euo pipefail

[ $# -eq 2 ] || { echo "usage: $0 IN OUT" >&2; exit 64; }
in="$1" out="$2"
rm -rf "$out" && mkdir -p "$out"
notes="$out/RELEASE-NOTES.md"
found=0
uml_smp=0

{
	# What a consumer must change comes first.
	awk '/^## /{ on = ($0 == "## podos releases"); next } on { sub(/^###/, "##"); print }' "$(dirname "$0")/../docs/changes.md"
	echo "## The builds"
	echo
	echo "Kernels of podos, built by kernels/linux/build.sh and kernels/unkernel/build.sh."
	echo "Each Linux target passed its config check and its QEMU boot check before upload."
	echo
} >"$notes"

for d in "$in"/*/; do
	d="${d%/}"
	name="${d##*/}"
	case "$name" in
	kernel-*)
		t="${name#kernel-}"
		case "$t" in uml-smp*) uml_smp=1 ;; esac
		for f in "$d"/*; do
			b="${f##*/}"
			case "$b" in
			SHA256SUMS) continue ;;
			*.deb) cp "$f" "$out/$b" ;;
			*) cp "$f" "$out/$t-$b" ;;
			esac
		done
		;;
	lkl)
		for f in "$d"/*; do
			b="${f##*/}"
			[ "$b" = SHA256SUMS ] || cp "$f" "$out/lkl-$b"
		done
		;;
	unkernel)
		for f in "$d"/*; do
			b="${f##*/}"
			case "$b" in
			SHA256SUMS) continue ;;
			config-* | BUILDINFO.txt | smoke.txt) cp "$f" "$out/unkernel-$b" ;;
			*) cp "$f" "$out/$b" ;;
			esac
		done
		;;
	*) continue ;;
	esac
	found=1
	b="$d/BUILDINFO.txt"
	# What the build is. The rest (each input, patch and tool with its SHA-256) is in
	# the asset: GitHub takes notes of at most 125,000 characters.
	if [ -f "$b" ]; then
		{
			echo "### $name"
			echo
			echo '```text'
			grep -vE '^[0-9a-f]{64}  ' "$b" | cut -c1-400 || true
			echo '```'
			echo
			echo "Each input, patch and tool: \`${name#kernel-}-BUILDINFO.txt\`."
			echo
		} >>"$notes"
	fi
done
[ "$found" = 1 ] || { echo "release-assets.sh: no build output in $in" >&2; exit 1; }
# Each manifest of a kernel or a library holds (T-085).
python3 -I "$(dirname "$0")/linux/bootreq.py" --verify "$out" >&2 || { echo "release-assets.sh: a kernel manifest is wrong" >&2; exit 1; }
# The trust note of seccomp mode (T-068, kernels/README.md).
if [ "$uml_smp" = 1 ]; then
	{
		echo "## Trust inside a uml-smp guest"
		echo
		echo "With seccomp=on, uml-smp and uml-smp-bbr3 require one trust domain."
		echo "Trust the image and all code and users in the guest as guest root. Do not share the guest between tenants."
		echo "For untrusted code use the one-CPU uml target in ptrace mode inside an outer sandbox, or use a VM."
		echo
	} >>"$notes"
fi
# release.yml adds some 60,000 characters for the images and the manifests.
[ "$(wc -m <"$notes")" -le 50000 ] || { echo "release-assets.sh: the notes of the kernels are too long: $(wc -m <"$notes") characters, at most 50000" >&2; exit 1; }
(
	cd "$out"
	for f in *; do
		case "$f" in SHA256SUMS | SHA256SUMS.tmp | RELEASE-NOTES.md) ;; *) sha256sum -- "$f" ;; esac
	done >SHA256SUMS.tmp
	mv SHA256SUMS.tmp SHA256SUMS
)
cat "$out/SHA256SUMS"
