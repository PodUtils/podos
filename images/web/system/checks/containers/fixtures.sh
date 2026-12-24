#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Copy the pinned arm64 images into the package disk before mkfs.ext4.
set -eu
dest=${1:?usage: fixtures.sh DIRECTORY}
mkdir -p "$dest/oci"
while read -r name tag digest; do
	ref=docker.io/library/$name
	skopeo --override-arch arm64 copy --retry-times 5 --src-no-creds "docker://$ref@sha256:$digest" \
		"docker-archive:$dest/oci/$name.new:$ref:$tag"
	mv "$dest/oci/$name.new" "$dest/oci/$name.tar"
done <<'IMAGES'
hello-world linux 5099b89d7666cc2186cad769ddc262ddc7c335b33f5fe79f9ffe50a01282b23e
nginx 1.28-alpine 1be286f7dd7d6e6be04f46e8df36d0084b05aa3d7fd3c6ebda3e1eff4e5b665d
redis 7.4-alpine 52d1ea8a654b10f06af3ecda4e9dbcd035c7868b5c49ee7975de917f81de13db
IMAGES
