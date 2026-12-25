#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The table test of the mirror of the dated archives (mirror.py, mirror.sh), with servers
# of this machine (no network). Exit codes: 0 pass, 1 a case failed.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
t=$(mktemp -d)
server=''
# shellcheck disable=SC2086 # two numbers
trap 'kill $server; rm -rf "${t:?}"' EXIT
bad=0
say() { if [ "$2" = "$3" ]; then echo "mirror-test: $1: pass"; else echo "mirror-test: $1: fail: want $2, got $3" >&2; bad=1; fi; }
cat >"$t/server.py" <<'P'
import http.server, sys, time
class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def do_GET(self):
        host, path = self.path.lstrip("/").split("/", 1)
        print(host, path, file=open(sys.argv[1], "a"))
        if path.endswith("none") or host == "empty": return self.send_error(404)
        if host == "e503": return self.send_error(503)
        if host == "still": time.sleep(300)
        if host == "moved":
            self.send_response(302); self.send_header("Location", "/good/" + path); self.send_header("Content-Length", "0"); self.end_headers(); return
        body = f"{host} {path}\n".encode().replace(b"moved", b"good")
        self.send_response(200); self.send_header("Last-Modified", "Tue, 01 Dec 2026 00:00:00 GMT"); self.send_header("Content-Length", str(len(body) + (100 if host == "cut" else 0))); self.end_headers()
        self.wfile.write(body)
        self.close_connection = host == "cut"
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H); s.daemon_threads = True
print(s.server_port, flush=True); s.serve_forever()
P
python3 -I "$t/server.py" "$t/asked" >"$t/port" & server=$!
for _ in $(seq 50); do [ -s "$t/port" ] || sleep 0.1; done
at="http://127.0.0.1:$(cat "$t/port")"
mkdir -p "$t/tmp" "$t/kept/archive/d" && echo "kept archive/d/f" >"$t/kept/archive/d/f"
echo "kept plus" >"$t/kept/archive/d/a+b~1.deb"
tar -C "$t/kept" -cf "$t/kept.tar" ./archive/d
kept_env() { printf 'PACKAGES_URL=file://%s\nPACKAGES_SHA256=%s\n' "$t/kept.tar" "${1:-$(sha256sum <"$t/kept.tar" | cut -c1-64)}" >"$t/kept.env"; }
kept_env
# ask HOSTS PATH [VARIABLE=VALUE...]: the code and the body that a build gets.
ask() {
	local hosts="$1" path="$2"
	shift 2
	env TMPDIR="$t/tmp" PODOS_FETCH_WAIT=0 PODOS_FETCH_STALL=2 PODOS_MIRROR_HOSTS="archive=$hosts" "$@" bash -c '
		set -euo pipefail; . "$1/mirror.sh"; mirror_start "$2"; curl -qsS -w "%{http_code}" "$PODOS_MIRROR$3"; [ -z "${TWICE:-}" ] || curl -qsS "$PODOS_MIRROR$3"' \
		_ "$here" "${KEPT_ENV-$t/kept.env}" "$path" 2>"$t/err" | sed -E '/^ *<|^$/d' | tr '\n' ' '
}
f=/archive/d/f
say "the first host" "good archive/d/f 200" "$(ask "$at/good,$at/second" $f)"
say "a redirect" "good archive/d/f 200" "$(ask "$at/moved" $f)"
for h in e503 still cut; do say "$h: the second host" "second archive/d/f 200" "$(ask "$at/$h,$at/second" $f)"; done
: >"$t/asked"
say "a bad host" "second archive/d/f 200second archive/d/f " "$(ask "$at/e503,$at/second" $f TWICE=1)"
say "is asked once, not for each file" 1 "$(grep -c e503 "$t/asked")"
say "no host: the copy" "kept archive/d/f 200" "$(ask "$at/e503" $f)"
say "a host that has lost the file: the copy" "kept archive/d/f 200" "$(ask "$at/empty" $f)"
say "a name that apt escapes" "kept plus 200" "$(ask "$at/e503" /archive/d/a%2bb%7e1.deb)"
say "the copy alone" "kept archive/d/f 200" "$(ask "$at/good" $f PODOS_KEPT_ONLY=1)"
say "a file that no source has" "404" "$(ask "$at/good" /archive/d/none | grep -o '[0-9]*$')"
say "no host and no copy" "503" "$(KEPT_ENV='' ask "$at/e503" $f | grep -o '[0-9]*$')"
# A proxy sees CONNECT for an https host, and never a request for the mirror itself.
: >"$t/connect"
python3 -I -c 'import socket, sys
s = socket.create_server(("127.0.0.1", 0)); print(s.getsockname()[1], flush=True)
while True:
    c, _ = s.accept(); line = c.recv(4096).split(b"\r\n")[0].decode(); print(line, file=open(sys.argv[1], "a")); c.sendall(b"HTTP/1.1 502 no\r\n\r\n"); c.close()' "$t/connect" >"$t/proxy" &
server="$server $!"
for _ in $(seq 50); do [ -s "$t/proxy" ] || sleep 0.1; done
p="http://127.0.0.1:$(cat "$t/proxy")"
say "a proxy that fails: the copy" "kept archive/d/f 200" "$(ask https://archive.invalid $f https_proxy="$p" http_proxy="$p" no_proxy= NO_PROXY=)"
say "the proxy is asked for the host alone" "CONNECT archive.invalid:443" "$(sort -u "$t/connect" | sed 's/ HTTP.*//')"
kept_env "$(printf '0%.0s' $(seq 64))"
say "a copy with another SHA-256 is not used" "503" "$(ask "$at/e503" $f | grep -o '[0-9]*$')"
say "a path outside the archives" "404" "$(ask "$at/good" /other/f | grep -o '[0-9]*$')"
ask "$at/good" $f PODOS_MIRROR_RECORD="$t/record" >/dev/null
say "the record" "good archive/d/f" "$(cat "$t/record$f")"
ask "$at/good" /archive/d/c%2bd%7e1.deb PODOS_MIRROR_RECORD="$t/record" >/dev/null
say "with the time of the server" 1796083200 "$(stat -c %Y "$t/record$f")"
say "which the build gets" "Tue, 01 Dec 2026 00:00:00 GMT" "$(PODOS_MIRROR_HOSTS="archive=$at/good" bash -c '. "$1/mirror.sh"; mirror_start; curl -qsSI -X GET "$PODOS_MIRROR$2"' _ "$here" $f | tr -d '\r' | sed -n "s/^Last-Modified: //p")"
say "the record has the real name" "c+d~1.deb f " "$(cd "$t/record/archive/d" && printf '%s ' *)"
# The names in an image do not depend on the mirror.
r="$t/root" l="$t/root/var/lib/apt/lists"
mkdir -p "$r/etc/apt" "$l"
echo "deb http://127.0.0.1:7/archive/debian/D trixie main" >"$r/etc/apt/sources.list"
touch "$l/127.0.0.1:7_archive_debian_D_dists_trixie_InRelease" "$l/127.0.0.1:7_ubuntu_D_dists_x_InRelease"
# As mmdebstrap runs it: from sh, by its path.
PODOS_MIRROR=http://127.0.0.1:7 sh -c "'$here/mirror.sh' \"\$1\"" exec "$r"
say "the sources of an image" "deb https://snapshot.debian.org/archive/debian/D trixie main" "$(cat "$r/etc/apt/sources.list")"
say "the lists of an image" "snapshot.debian.org_archive_debian_D_dists_trixie_InRelease snapshot.ubuntu.com_ubuntu_D_dists_x_InRelease " "$(cd "$l" && printf '%s ' *)"
# The tar of the packages of an image (kept-debs.sh), in a small copy of the repository.
g="$t/repo"
mkdir -p "$g/kernels" "$g/images/tools" "$g/images/systems/ubuntu" "$t/rec/ubuntu/D/pool/main/a" "$t/rec/ubuntu/D/dists/x"
cp "$here/../../kernels/lib.sh" "$here/../../kernels/toolchain.env" "$g/kernels/"
cp "$here/kept-debs.sh" "$g/images/tools/"
printf 'UBUNTU_SUITE=x\nUBUNTU_SNAPSHOT=D\nUBUNTU_COMPONENTS=main\n' >"$g/images/systems/ubuntu/system.env"
echo a >"$g/images/systems/ubuntu/packages.list"
echo deb >"$t/rec/ubuntu/D/pool/main/a/a_1.deb" && echo index >"$t/rec/ubuntu/D/dists/x/InRelease"
debs() { (cd "$t" && bash "$g/images/tools/kept-debs.sh" "$@" >"$t/debs.log" 2>&1); echo $?; }
u=images/systems/ubuntu
say "debs: no copy" 1 "$(debs check $u)"
say "debs: put, with relative names" 0 "$(debs put $u rec debs-out)"
say "debs: the copy is that of the pins" 0 "$(debs check $u)"
. "$g/$u/kept.env"
say "debs: the tag and the file" "$(cat "$t/debs-out/tag")/$(cd "$t/debs-out" && ls ./*.tar | cut -c3-)" "${PACKAGES_URL#*/download/}"
say "debs: the SHA-256" "$(sha256sum <"$t/debs-out/${PACKAGES_URL##*/}" | cut -c1-64)" "$PACKAGES_SHA256"
cp "$g/$u/kept.env" "$t/kept.env"
say "debs: the mirror gives a package from it" "deb 200" "$(ask "$at/e503" /ubuntu/D/pool/main/a/a_1.deb PODOS_MIRROR_HOSTS="ubuntu=$at/e503" PODOS_MIRROR_KEPT="file://$t/debs-out/${PACKAGES_URL##*/}")"
echo "# a comment" >>"$g/$u/packages.list"
say "debs: a comment in the list changes nothing" 0 "$(debs check $u)"
echo b >>"$g/$u/packages.list"
say "debs: one package more" 1 "$(debs check $u)"
mkdir -p "$t/rec/ubuntu/D/pool/multiverse/n" && echo deb >"$t/rec/ubuntu/D/pool/multiverse/n/n_1.deb"
say "debs: no copy of multiverse" 1 "$(debs put $u rec debs-out2)"
sleep 2.5
say "no server and no file of one is left" "" "$(ls "$t/tmp")"
exit "$bad"
