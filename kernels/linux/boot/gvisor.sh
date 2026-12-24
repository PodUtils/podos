#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# Run a static program (a UML kernel) in a gVisor sandbox: runsc of the
# pinned release (gvisor.env) with the systrap platform, which needs no
# /dev/kvm. A host of this kind gives a signal handler no trap number and
# no error code of a page fault, and it delivers pending signals by number.
#
#   kernels/linux/boot/gvisor.sh WORKDIR FILES SECONDS PROGRAM [ARG...]
#
# FILES is a directory: the root of the sandbox is a copy of it, with a
# tmpfs on /tmp. PROGRAM is a path in it. With FILES "/" the sandbox sees the
# files of this host, writes to them, and has its network. The
# standard output of this script has all that the program prints. The output goes
# through a pipe: the sandbox writes a file at its own offset, over the lines of
# others. It needs root (sudo). GVISOR_NEWEST=1: the newest release of gVisor in
# place of the pinned one, with the digest that GitHub gives for the asset.
# Exit codes: that of the program, 124 after SECONDS, 1 no sandbox, 64 usage.
set -euo pipefail

[ $# -ge 4 ] || { echo "usage: $0 WORKDIR FILES SECONDS PROGRAM [ARG...]" >&2; exit 64; }
work="$1" files="$2" secs="$3"
shift 3
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../../lib.sh"
. "$here/gvisor.env"
if [ "${GVISOR_NEWEST:-}" = 1 ]; then
	new="$(curl -qfsSL --retry 3 ${GH_TOKEN:+-H "Authorization: Bearer $GH_TOKEN"} https://api.github.com/repos/google/gvisor/releases/latest |
		python3 -I -c 'import json, sys
for a in json.load(sys.stdin)["assets"]:
    if a["name"] == "gvisor-x86_64.tar.bz2": print(a["browser_download_url"], a["digest"].split(":")[1])')"
	[ -n "$new" ] || die "no newest release of gVisor"
	GVISOR_URL="${new% *}" GVISOR_SHA256="${new#* }"
fi
runsc="$work/gvisor-${GVISOR_SHA256:0:12}/runsc"
if [ ! -x "$runsc" ]; then
	f="$(fetch "$GVISOR_URL" "$GVISOR_SHA256")"
	rm -rf "${runsc%/*}" && mkdir -p "${runsc%/*}/x"
	tar -xjf "$f" -C "${runsc%/*}/x"
	f="$(find "${runsc%/*}/x" -type f -name runsc | head -n 1)"
	[ -n "$f" ] || die "no runsc in $GVISOR_URL"
	mv "$(dirname "$f")"/* "${runsc%/*}/"
fi
echo "gvisor: $("$runsc" --version | head -n 1), $GVISOR_URL" >&2
b="$(mktemp -d "$work/gvisor.XXXXXX")"
id="podos-$$"
trap 'sudo "$runsc" --root "$b/state" delete --force "$id" >/dev/null 2>&1 || true; sudo umount "$b/state/null-netns" 2>/dev/null || true; sudo rm -rf "$b"' EXIT
mkdir -p "$b/state"
if [ "$files" = / ]; then
	# Not "runsc do": it gives the sandbox an /etc/resolv.conf that only root can
	# read, and passt, which runs as another user, then has no DNS server.
	net=(--network=host --overlay2=none)
else
	net=(--network=none)
	cp -a "$files" "$b/rootfs"
	mkdir -p "$b/rootfs/tmp" "$b/rootfs/proc" "$b/rootfs/dev" "$b/rootfs/sys"
fi
python3 -I - "$b/config.json" "$files" "$PWD" "$@" <<'P'
import json, os, sys
spec = {
    "ociVersion": "1.0.0",
    "process": {
        "user": {"uid": 0, "gid": 0}, "args": sys.argv[4:], "cwd": "/",
        "env": ["PATH=/", "TMPDIR=/tmp", "HOME=/tmp"],
        "rlimits": [{"type": "RLIMIT_NOFILE", "hard": 4096, "soft": 1024}],
    },
    "root": {"path": "rootfs", "readonly": False},
    "hostname": "podos",
    "mounts": [
        {"destination": "/proc", "type": "proc", "source": "proc"},
        {"destination": "/dev", "type": "tmpfs", "source": "tmpfs"},
        {"destination": "/tmp", "type": "tmpfs", "source": "tmpfs"},
    ],
    "linux": {"namespaces": [{"type": t} for t in ("pid", "ipc", "uts", "mount", "network")]},
}
if sys.argv[2] == "/":
    caps = ["CAP_" + c for c in """CHOWN DAC_OVERRIDE DAC_READ_SEARCH FOWNER FSETID KILL SETGID SETUID SETPCAP
        SETFCAP NET_BIND_SERVICE NET_ADMIN NET_RAW SYS_CHROOT SYS_PTRACE SYS_ADMIN SYS_RESOURCE MKNOD""".split()]
    spec["process"].update(cwd=sys.argv[3], env=["PATH=" + os.environ["PATH"], "HOME=/root"],
                           capabilities={k: caps for k in ("bounding", "effective", "permitted")})
    spec["root"]["path"] = "/"
    spec["mounts"] = [m for m in spec["mounts"] if m["destination"] == "/proc"]
    spec["linux"]["namespaces"] = [n for n in spec["linux"]["namespaces"] if n["type"] != "network"]
json.dump(spec, open(sys.argv[1], "w"))
P
rc=0
sudo timeout -k 10 "$secs" "$runsc" --root "$b/state" --platform=systrap "${net[@]}" --ignore-cgroups \
	run --bundle "$b" "$id" </dev/null 2>&1 | cat || rc=$?
exit "$rc"
