#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Can the image of an earlier run of vm.yml stand for a build of this commit
# (the input image_run)? The recipe is pinned, so the same vm/image/ gives the
# same bytes. The Ubuntu snapshot server can be down for hours.
#
#   vm/earlier-image.sh RUN        (in a checkout; needs gh, GH_TOKEN and jq)
#
# Exit codes: 0 yes, 1 no, 64 usage.
set -euo pipefail
[ $# -eq 1 ] && [[ $1 =~ ^[0-9]+$ ]] || { echo "usage: $0 RUN" >&2; exit 64; }
no() { echo "earlier-image: run $run: $*" >&2; exit 1; }
run=$1
cd "$(dirname "$0")/.."
repo=${GITHUB_REPOSITORY:-$(gh repo view --json nameWithOwner --jq .nameWithOwner)}
r=$(gh api "repos/$repo/actions/runs/$run") || no "GitHub does not give it"
is() { [ "$(jq -r "$1" <<<"$r")" = "$2" ] || no "$1 is $(jq -r "$1" <<<"$r"), not $2"; }
is .path .github/workflows/vm.yml
is .event workflow_dispatch
is .head_repository.full_name "$repo"
# What main publishes, main has built: another branch can have another vm.yml.
[ "${GITHUB_REF:-}" != refs/heads/main ] || is .head_branch main
ok=$(gh api "repos/$repo/actions/runs/$run/jobs?per_page=100" --jq '[.jobs[] | select(.name == "image")][0].conclusion')
[ "$ok" = success ] || no "its job image ended with ${ok:-nothing}"
sha=$(jq -r .head_sha <<<"$r")
git cat-file -e "$sha^{commit}" 2>/dev/null || git fetch -q --depth 1 origin "$sha" || no "no commit $sha"
git diff --quiet "$sha" HEAD -- vm/image || no "vm/image/ of $sha is not that of this commit: $(git diff --name-only "$sha" HEAD -- vm/image | tr '\n' ' ')"
echo "earlier-image: run $run ($sha) has the same vm/image/"
