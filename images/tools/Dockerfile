# SPDX-License-Identifier: 0BSD
# The build container of images/tools/container.sh: Debian 13 with the tools
# of images/build.sh, from the snapshot of images/pin.env, so that each build
# host uses the same versions.
FROM debian:trixie-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979
ARG SNAPSHOT
RUN rm -f /etc/apt/sources.list.d/* \
	&& for host in snapshot snapshot-cloudflare; do \
		printf 'deb [check-valid-until=no] http://%s.debian.org/archive/debian/%s trixie main\n' "$host" "$SNAPSHOT" >/etc/apt/sources.list \
	&& apt-get -o Acquire::Retries=8 update \
	&& apt-get -o Acquire::Retries=8 install -y --no-install-recommends --allow-downgrades \
		mmdebstrap arch-test debian-archive-keyring qemu-user python3 erofs-utils e2fsprogs zstd xz-utils \
		bzip2 patch ca-certificates curl git && break; done \
	&& command -v mmdebstrap git patch \
	&& rm -rf /var/lib/apt/lists/*
