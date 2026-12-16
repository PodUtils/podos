#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Put the parts of the VM (the artifacts vm-* of vm.yml) into one directory
# of release assets with SHA256SUMS and the release notes.
#
#   vm/release-assets.sh IN OUT
#
# Exit codes: 0 done, 1 an input is missing or two copies differ, 64 usage.
set -euo pipefail
[ $# -eq 2 ] || { echo "usage: $0 IN OUT" >&2; exit 64; }
in="$1" out="$2"
mkdir -p "$out"
for f in "$in"/vm-*/*; do
	b=${f##*/}
	[ "$b" != SHA256SUMS ] || continue
	# The source of passt comes from each architecture: the same bytes.
	if [ -e "$out/$b" ]; then cmp -s "$f" "$out/$b" || { echo "vm assets: $b differs between two builds" >&2; exit 1; }; fi
	cp "$f" "$out/$b"
done
for b in passt-linux-amd64 ubuntu-vm-amd64.ext4.zst ubuntu-vm-amd64-artifact.json; do
	[ -s "$out/$b" ] || { echo "vm assets: no $b in $in" >&2; exit 1; }
done
(cd "$out" && rm -f SHA256SUMS && for f in *; do case $f in RELEASE-NOTES.md) ;; *) sha256sum -- "$f" ;; esac; done >../vm-sums && mv ../vm-sums SHA256SUMS)
{
	echo "Parts of a VM that is an ordinary process: no /dev/kvm, no root, no namespace (vm/README.md)."
	echo
	echo "* \`ubuntu-vm-amd64.ext4.zst\`: the root disk, Ubuntu 24.04 server with Docker, Podman, Tailscale and Node.js. Unpack it with \`zstd -d --long=27\`. It holds no key, no machine id and no state of any machine (vm/image/audit.sh)."
	echo "* \`passt-linux-ARCH\`: its network, one static program, with the patches of vm/passt/patches. \`passt-*.tar.xz\` is its source."
	echo
	echo "The image and passt booted together in this run, with the uml-smp kernel of vm/boot/kernel.env."
	echo
	echo '```text'
	cat "$out/SHA256SUMS"
	echo '```'
	for f in "$out"/*.BUILDINFO.txt; do echo; echo '```text'; cat "$f"; echo '```'; done
} >"$out/RELEASE-NOTES.md"
