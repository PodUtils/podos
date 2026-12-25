#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Check a published release of podos (release.yml) from its public assets.
#
#   scripts/verify-release.sh TAG [DIR] [--all] [--hypervisors] [--commit SHA]
#
# 1. SHA256SUMS and SHA256SUMS.sigstore.json: the keyless cosign signature
#    of SHA256SUMS by .github/workflows/release.yml at refs/heads/main, in
#    a run of the commit of TAG (the GitHub workflow SHA of the Fulcio
#    certificate). The commit comes from `git ls-remote` of TAG, or from
#    --commit (40 hex digits); it must start with the SHORT of the tag
#    (podos-DATE-SHORT). Needs cosign; without it the step says so and fails.
# 2. Each small asset (JSON, text, the Incus manifests; with --all each
#    asset) matches SHA256SUMS.
# 3. The rung lines (*-RUNG.json) of each image and architecture agree
#    (images/boot/compare.py).
# 4. Each file of each manifest (*-artifact.json) has the sum of
#    SHA256SUMS, and the digest of each set descriptor (set-ARCH-artifact.json)
#    recomputes (kernels/sets.py --verify).
#    Each kernel manifest holds (podos-artifact-2), also against its
#    TARGET-config and, with --all, its static program
#    (kernels/linux/bootreq.py --verify). A release with podos-artifact-1
#    fails here: check it with the script of the tree of its tag.
# 5. The release index release-index.json (T-044): its fields, its files
#    against SHA256SUMS, the signer and the commit of the tag
#    (scripts/release-index.py --verify). Releases before T-044 have none.
# 6. With --hypervisors: SHA256SUMS names each hypervisor asset that
#    hypervisors.yml builds (QEMU, its variants, Cloud Hypervisor,
#    Firecracker and arm64emu-user for each host architecture, r64m for
#    arm64, and the manifest of each, hypervisors/artifact.py). Releases before T-021 have none, and
#    releases before T-028 have no manifests, so the check is opt-in.
# DIR (default .work/release/TAG) keeps the downloads.
# Exit codes: 0 the release holds, 1 a check failed, 64 usage.
set -u

usage="usage: $0 TAG [DIR] [--all] [--hypervisors] [--commit SHA]"
[ "$#" -ge 1 ] || { echo "$usage" >&2; exit 64; }
tag="$1"
shift
all=0
hyp=0
dir=""
commit=""
while [ "$#" -gt 0 ]; do
	case "$1" in
	--all) all=1 ;;
	--hypervisors) hyp=1 ;;
	--commit) [ "$#" -ge 2 ] || { echo "$usage" >&2; exit 64; }; commit="$2"; shift ;;
	-*) echo "$usage" >&2; exit 64 ;;
	*) dir="$1" ;;
	esac
	shift
done
root=$(cd "$(dirname "$0")/.." && pwd)
dir="${dir:-$root/.work/release/$tag}"
base="https://github.com/PodUtils/podos/releases/download/$tag"
mkdir -p "$dir"
fail=0
get() { [ -f "$dir/$1" ] || curl -qfsSL --retry 3 -o "$dir/$1" "$base/$1"; }

get SHA256SUMS && get SHA256SUMS.sigstore.json || { echo "verify-release: $tag has no SHA256SUMS or no signature" >&2; exit 1; }
# The commit of the tag: the signer identity names only the branch, so the
# commit binds the signature to this release (as pod-release --commit).
short="${tag##*-}"
if [ -z "$commit" ]; then
	commit=$(git ls-remote https://github.com/PodUtils/podos.git "refs/tags/$tag" "refs/tags/$tag^{}" 2>/dev/null |
		awk '{ c = $1 } $2 ~ /\^\{\}$/ { p = $1 } END { print (p != "" ? p : c) }')
fi
case "$commit" in
"") echo "verify-release: cannot find the commit of the tag $tag; give --commit SHA" >&2; exit 1 ;;
*[!0-9a-f]*) echo "verify-release: the commit $commit is not 40 lowercase hex digits" >&2; exit 64 ;;
esac
[ "${#commit}" = 40 ] || { echo "verify-release: the commit $commit is not 40 lowercase hex digits" >&2; exit 64; }
case "$short" in
[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]*) ;;
*) echo "verify-release: the tag $tag does not end with a commit (podos-DATE-SHORT)" >&2; exit 64 ;;
esac
case "$commit" in "$short"*) ;; *)
	echo "verify-release: the commit $commit does not start with $short of the tag" >&2
	exit 1
	;;
esac
if command -v cosign >/dev/null; then
	if cosign verify-blob --bundle "$dir/SHA256SUMS.sigstore.json" \
		--certificate-identity "https://github.com/PodUtils/podos/.github/workflows/release.yml@refs/heads/main" \
		--certificate-oidc-issuer https://token.actions.githubusercontent.com \
		--certificate-github-workflow-sha "$commit" "$dir/SHA256SUMS" >/dev/null 2>&1; then
		echo "verify-release: the signature of SHA256SUMS holds (release.yml at main, commit $commit)"
	else
		echo "verify-release: the signature of SHA256SUMS does not hold for release.yml at main and the commit $commit" >&2
		fail=1
	fi
else
	echo "verify-release: cosign is not installed: the signature is not checked" >&2
	fail=1
fi

n=0
while read -r sum name; do
	case "$name" in
	*.json | *.txt | *.md | *.id | *.deb | *.manifest | *-config | SHA256SUMS*) ;;
	*) [ "$all" = 1 ] || continue ;;
	esac
	get "$name" || { echo "verify-release: cannot download $name" >&2; fail=1; continue; }
	if [ "$(sha256sum <"$dir/$name" | cut -c1-64)" = "$sum" ]; then
		n=$((n + 1))
	else
		echo "verify-release: $name does not match SHA256SUMS" >&2
		fail=1
	fi
done <"$dir/SHA256SUMS"
echo "verify-release: $n files match SHA256SUMS"

found=0
for image in agent-box agent-box-dev agent-box-browser agent-box-dind host web; do
	for arch in amd64 arm64; do
		set -- "$dir/$image-$arch"-*.json
		[ -e "$1" ] || continue
		found=1
		t="$dir/rungs-$image-$arch"
		rm -rf "$t" && mkdir -p "$t"
		for f in "$@"; do
			case "$f" in *-artifact.json) continue ;; esac
			cp "$f" "$t/${f##*-}"
		done
		echo "verify-release: $image $arch:"
		python3 -I "$root/images/boot/compare.py" "$t"/*.json || fail=1
	done
done
[ "$found" = 1 ] || { echo "verify-release: $tag has no rung lines" >&2; fail=1; }

# The manifests: each file of each *-artifact.json has its sum in
# SHA256SUMS, and each set digest recomputes (kernels/sets.py).
python3 -I "$root/kernels/sets.py" --verify "$dir" || fail=1

# Each kernel manifest, also against its .config (T-085).
python3 -I "$root/kernels/linux/bootreq.py" --verify "$dir" || fail=1

# The release index: in SHA256SUMS (so the signature covers it), and
# bound to the commit of the tag.
if awk '$2 == "release-index.json" { f = 1 } END { exit !f }' "$dir/SHA256SUMS"; then
	python3 -I "$root/scripts/release-index.py" --verify "$dir" --commit "$commit" || fail=1
else
	echo "verify-release: $tag has no release-index.json (a release before T-044)"
fi

# The hypervisor assets: one pattern per asset that hypervisors.yml makes
# (its matrix: pcache only on amd64 hosts, r64m only on arm64 hosts).
if [ "$hyp" = 1 ]; then
	m=0
	for p in qemu-system-x86_64-*-linux-amd64.tar.gz qemu-system-x86_64-*-linux-arm64.tar.gz \
		qemu-x86_64-*-linux-amd64.tar.gz qemu-aarch64-*-linux-arm64.tar.gz \
		qemu-img-*-linux-amd64.tar.gz qemu-img-*-linux-arm64.tar.gz \
		qemu-storage-daemon-*-linux-amd64.tar.gz qemu-storage-daemon-*-linux-arm64.tar.gz \
		qemu-nbd-*-linux-amd64.tar.gz qemu-nbd-*-linux-arm64.tar.gz libfuse-*.tar.xz \
		qemu-data-*-linux-amd64.tar.gz qemu-data-*-linux-arm64.tar.gz \
		qemu-pcache-riscv64-*-linux-amd64.tar.gz \
		qemu-pcid-system-x86_64-*-linux-amd64.tar.gz qemu-pcid-system-x86_64-*-linux-arm64.tar.gz \
		cloud-hypervisor-*-linux-amd64.tar.gz cloud-hypervisor-*-linux-arm64.tar.gz \
		firecracker-*-linux-amd64.tar.gz firecracker-*-linux-arm64.tar.gz \
		r64m-*-linux-arm64.tar.gz arm64emu-user-*-linux-amd64.tar.gz arm64emu-user-*-linux-arm64.tar.gz \
		qemu-amd64-artifact.json qemu-arm64-artifact.json qemu-pcache-amd64-artifact.json \
		qemu-pcid-amd64-artifact.json qemu-pcid-arm64-artifact.json \
		cloud-hypervisor-amd64-artifact.json cloud-hypervisor-arm64-artifact.json \
		firecracker-amd64-artifact.json firecracker-arm64-artifact.json \
		r64m-arm64-artifact.json arm64emu-user-amd64-artifact.json arm64emu-user-arm64-artifact.json; do
		if awk -v p="$p" 'BEGIN { gsub(/\./, "\\.", p); gsub(/\*/, ".*", p); p = "^" p "$" } $2 ~ p { f = 1 } END { exit !f }' "$dir/SHA256SUMS"; then
			m=$((m + 1))
		else
			echo "verify-release: no hypervisor asset $p" >&2
			fail=1
		fi
	done
	echo "verify-release: $m hypervisor assets of 35 are in SHA256SUMS"
fi
exit "$fail"
