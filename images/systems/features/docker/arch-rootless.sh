#!/bin/sh
# SPDX-License-Identifier: 0BSD
# The Arch package ships the daemon without its rootless launcher.
set -eu
dest=${1:?launcher destination}
sum=200203633806081a401e60aefdf68a8fa73fc7dc80aa854c52a69d47710a3488
url=https://raw.githubusercontent.com/moby/moby/docker-v29.10.2/contrib/dockerd-rootless.sh
mkdir -p "$(dirname "$dest")"
if [ -f "$dest" ] && printf '%s  %s\n' "$sum" "$dest" | sha256sum --check --status; then
	chmod 755 "$dest"
	exit 0
fi
temp=$(mktemp "$(dirname "$dest")/.rootless.XXXXXX")
trap 'rm -f "$temp"' EXIT
curl -qfsSL --max-time 120 --retry 2 "$url" -o "$temp"
printf '%s  %s\n' "$sum" "$temp" | sha256sum -c -
chmod 755 "$temp"
mv "$temp" "$dest"
