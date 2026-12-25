#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Put the parts of the VM (the artifacts vm-* of vm.yml) into one directory
# of release assets with SHA256SUMS and the release notes.
#
#   vm/release-assets.sh IN OUT
#
# IMAGE_RUN (environment): the run of vm.yml that made the image, when it was
# not this one. The notes name it.
# Exit codes: 0 done, 1 an input is missing or two copies differ, 64 usage.
set -euo pipefail
[ $# -eq 2 ] || { echo "usage: $0 IN OUT" >&2; exit 64; }
in="$1" out="$2"
mkdir -p "$out"
for f in "$in"/vm-*/*; do
	b=${f##*/}
	[ "$b" != SHA256SUMS ] || continue
	# The kernel has the names of a full release: TARGET-NAME.
	case "$f" in "$in"/vm-kernel/*) b="uml-inproc-$b" ;; esac
	# The source of passt comes from each architecture: the same bytes.
	if [ -e "$out/$b" ]; then cmp -s "$f" "$out/$b" || { echo "vm assets: $b differs between two builds" >&2; exit 1; }; fi
	cp "$f" "$out/$b"
done
# The scripts for a GPU of the host (vm/README.md): the launcher runs them.
for f in devices.sh driver-files.sh cuda.py; do cp "$(dirname "$0")/gpu/$f" "$out/vm-gpu-$f"; done
# The names are a contract: launchers pin a tag, these names and the sums.
names="passt-linux-amd64 vm-state-linux-amd64 ubuntu-vm-amd64.ext4.zst ubuntu-vm-amd64-artifact.json vm-gpu-devices.sh vm-gpu-driver-files.sh vm-gpu-cuda.py"
[ ! -f "$out/uml-inproc-linux" ] || names="$names uml-inproc-modules.builtin uml-inproc-modules.builtin.modinfo"
for b in $names; do
	[ -s "$out/$b" ] || { echo "vm assets: no $b in $in" >&2; exit 1; }
done
(cd "$out" && rm -f SHA256SUMS && for f in *; do case $f in RELEASE-NOTES.md) ;; *) sha256sum -- "$f" ;; esac; done >../vm-sums && mv ../vm-sums SHA256SUMS)
{
	echo "Parts of a VM that is an ordinary process: no /dev/kvm, no root, no namespace (vm/README.md)."
	awk '/^## /{ on = ($0 == "## vm releases"); next } on { sub(/^###/, "##"); print }' "$(dirname "$0")/../docs/changes.md"
	echo "## The parts"
	echo
	echo "* \`ubuntu-vm-amd64.ext4.zst\`: the root disk, Ubuntu 24.04 server with Docker, Podman, Tailscale and Node.js. Unpack it with \`zstd -d --long=27\`. It holds no key, no machine id and no state of any machine (vm/image/audit.sh)."
	echo "* \`passt-linux-ARCH\`: its network, one static program, with the patches of vm/passt/patches. \`passt-*.tar.xz\` is its source."
	echo "* \`vm-state-linux-ARCH\`: saves the disk of a running machine as a directory, and restores it on another host (vm/STATE.md)."
	echo "* \`vm-gpu-devices.sh\`, \`vm-gpu-driver-files.sh\`, \`vm-gpu-cuda.py\`: for a machine with an NVIDIA GPU of the host (vm/README.md, uml-smp only)."
	echo
	if [ -f "$out/uml-inproc-linux" ]; then
		echo "* \`uml-inproc-linux\`: its kernel, one static program. **Guest programs and the guest kernel are not protected from each other**: each program in the guest can read and write the kernel and each other program, with the rights of the host user that runs it. Use one machine for one person, one agent or one job (kernels/README.md, uml-inproc). It passes its checks on hosts with Linux 6.12, 6.18 and 7.3 (TODO/core.md, T-095). \`vm-state\` can save it while it runs."
		echo "  Known: a program that seals a new memfd while memory is very short can get EBUSY. An old runc (1.1) then fails to start a container: start it again. The runc of this image does not do this."
		echo "  Known: while the host is short of memory and a program of the guest reads /proc/meminfo some 50 times in a second, the kernel can end another program than the one that takes the memory."
		echo
		echo "The three parts booted together in this run. The image and passt also booted with uml-smp of the same commit."
	else
		echo "\`vm-state\` saves a *running* machine only with a kernel that has \`ubd.dirty=\` (patch 0049). With another kernel, save after the machine has powered off."
		echo
		echo "The image and passt booted together in this run, with uml-smp of the same commit."
	fi
	[ -z "${IMAGE_RUN:-}" ] || printf '\nThe image comes from run %s of vm.yml: `vm/image/` is the same there and here.\n' "$IMAGE_RUN"
	echo
	echo '```text'
	cat "$out/SHA256SUMS"
	echo '```'
	for f in "$out"/*.BUILDINFO.txt; do echo; echo '```text'; cat "$f"; echo '```'; done
} >"$out/RELEASE-NOTES.md"
