#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The table test of the copies that podos keeps: fetch() and fetch_commit() of
# lib.sh and kept.sh, with files of this machine as the two sources (no network).
# One line for each case. Exit codes: 0 pass, 1 a case failed.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
t=$(mktemp -d)
trap 'rm -rf "${t:?}"' EXIT
export KEPT_BASE="file://$t/store" KEPT_LIST="$t/kept.list" PODOS_FETCH_WAIT=0 PODOS_WORK="$t/work"
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
mkdir -p "$t/first" "$t/store/tag"
echo right >"$t/first/a"
sum=$(sha256sum <"$t/first/a" | cut -c1-64)
bad=0
say() { # say NAME WANT GOT
	if [ "$2" = "$3" ]; then echo "kept-test: $1: pass"; else echo "kept-test: $1: fail: want $2, got $3" >&2; bad=1; fi
}
get() { # get URL [VARIABLE=VALUE...]: the exit code of fetch, and what it has
	local url="$1" out rc
	shift
	rm -rf "$t/dl"
	out=$(env "$@" PODOS_DL="$t/dl" bash -c 'set -euo pipefail; . "$1/lib.sh"; f=$(fetch "$2" "$3"); cat "$f"' _ "$here" "$url" "$sum" 2>"$t/err")
	rc=$?
	echo "$rc $out"
}

: >"$KEPT_LIST"
say "the first source is right" "0 right" "$(get "file://$t/first/a")"
say "no first source and no copy" "1 " "$(get "file://$t/none/a")"
say "wrong bytes and no copy" "2 " "$(echo wrong >"$t/first/w"; get "file://$t/first/w")"
printf '%s\n%s\n' "$sum file MIT x file://$t/first/a" "# a comment" >"$t/sources.list"
bash "$here/kept.sh" check "$t/sources.list" 2>/dev/null
say "check: a file with no copy" 1 $?
bash "$here/kept.sh" put "$t/sources.list" "$t/store/tag" tag >/dev/null 2>&1
say "put: the copy and its line" "$sum tag/${sum:0:12}-a" "$(cat "$KEPT_LIST")"
bash "$here/kept.sh" check "$t/sources.list"
say "check: each file has a copy" 0 $?
bash "$here/kept.sh" same "$t/store/tag" tag >/dev/null 2>&1
say "same: the files of the list" 0 $?
bash "$here/kept.sh" same "$t/first" tag >/dev/null 2>&1
say "same: other files" 2 $?
cp -R "$t/store/tag" "$t/more" && echo x >"$t/more/more"
bash "$here/kept.sh" same "$t/more" tag >/dev/null 2>&1
say "same: one file more than the list" 2 $?
bash "$here/kept.sh" put "$t/sources.list" "$t/again" tag2 >/dev/null 2>&1
say "put: a second time adds nothing" "1 " "$(wc -l <"$KEPT_LIST" | tr -d ' ') $(ls "$t/again")"
say "no first source: the copy" "0 right" "$(get "file://$t/none/a")"
say "one line names the copy" 1 "$(grep -c 'the copy of podos' "$t/err")"
say "wrong bytes in the first source: the copy" "0 right" "$(get "file://$t/first/w")"
say "the copy alone" "0 right" "$(get "file://$t/first/w" PODOS_KEPT_ONLY=1)"
bash "$here/kept.sh" get "$t/sources.list" >/dev/null 2>&1
say "get: the copy is right" 0 $?
# A server that stands still in the middle of a file, one that cuts it, and a slow one.
cat >"$t/server.py" <<'P'
import http.server, sys, time
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        if self.path.startswith("/slow"):
            self.send_response(200); self.send_header("Content-Length", "6"); self.end_headers()
            for c in b"right\n": self.wfile.write(bytes([c])); self.wfile.flush(); time.sleep(0.3)
            return
        self.send_response(200); self.send_header("Content-Length", "1000"); self.end_headers()
        self.wfile.write(b"x" * 10); self.wfile.flush()
        if self.path.startswith("/still"): time.sleep(300)
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
s.daemon_threads = True
print(s.server_port, flush=True)
s.serve_forever()
P
python3 -I "$t/server.py" >"$t/port" &
server=$!
for _ in $(seq 50); do [ -s "$t/port" ] || sleep 0.1; done
web="http://127.0.0.1:$(cat "$t/port")"
SECONDS=0
say "a server that stands still: the copy" "0 right" "$(get "$web/still/a" PODOS_FETCH_STALL=2)"
say "after the limit, not after minutes" yes "$([ $SECONDS -lt 60 ] && echo yes || echo "$SECONDS s")"
say "a cut file and no copy is no wrong checksum" "1 " "$(get "$web/cut/a" KEPT_LIST=/dev/null)"
# Two builds with one cache: the second starts while the first has a part of the file.
rm -rf "$t/dl"
for n in 1 2; do
	PODOS_DL="$t/dl" bash -c 'set -euo pipefail; . "$1/lib.sh"; f=$(fetch "$2" "$3"); cat "$f"' _ "$here" "$web/slow/a" "$sum" >"$t/two$n" 2>"$t/err$n" &
	pids[n]=$!
	sleep 0.7
done
wait "${pids[1]}" "${pids[2]}"
say "two builds with one cache" "right right a 0" "$(cat "$t/two1") $(cat "$t/two2") $(ls "$t/dl") $(cat "$t/err1" "$t/err2" | wc -l)"
kill "$server"
echo damaged >"$t/store/tag/${sum:0:12}-a"
say "a damaged copy is a fault" "2 " "$(get "file://$t/none/a")"
say "at once, with one line" "1 1" "$(grep -vc '^curl: ' "$t/err") $(grep -c 'the copy of podos is not' "$t/err")"
bash "$here/kept.sh" get "$t/sources.list" >/dev/null 2>&1
say "get: a damaged copy" 2 $?

# A commit: from its repository, and from the copy when that is gone.
git init -q "$t/repo" && echo one >"$t/repo/f" && git -C "$t/repo" add f && git -C "$t/repo" commit -q -m one
echo two >"$t/repo/f" && git -C "$t/repo" commit -q -a -m two
git -C "$t/repo" config uploadpack.allowAnySHA1InWant true
c=$(git -C "$t/repo" rev-parse HEAD)
echo "$c git MIT repo file://$t/repo refs/tags/v1" >"$t/git.list"
commit() { # commit URL: the exit code of fetch_commit, and the file that a shallow, partial clone of it has
	local rc
	rm -rf "$t/bare" "$t/clone" "$t/dl"
	PODOS_DL="$t/dl" bash -c 'set -euo pipefail; . "$1/lib.sh"; fetch_commit "$2" "$3" "$4" refs/tags/v1' _ "$here" "$t/bare" "$1" "$c" 2>"$t/err"
	rc=$?
	[ "$rc" != 0 ] || git -c advice.detachedHead=false clone -q --depth 1 --branch v1 --filter=blob:none --sparse "file://$t/bare" "$t/clone" 2>/dev/null
	echo "$rc $(cat "$t/clone/f" 2>/dev/null)"
}
say "a commit from its repository" "0 two" "$(commit "file://$t/repo")"
say "no repository and no copy" "1 " "$(commit "file://$t/gone")"
bash "$here/kept.sh" put "$t/git.list" "$t/store/tag" tag >/dev/null 2>&1
say "no repository: the copy" "0 two" "$(commit "file://$t/gone")"
bash "$here/kept.sh" get "$t/git.list" >/dev/null 2>&1
say "get: the copy of a commit" 0 $?
echo more >>"$t/store/tag/git-repo-${c:0:12}.tar"
say "a damaged copy of a commit" "2 " "$(commit "file://$t/gone")"
sed -i "s|^\($c [^ ]*\) .*|\1|" "$KEPT_LIST"
bash "$here/kept.sh" check "$t/git.list" 2>/dev/null
say "check: a commit whose copy has no SHA-256" 1 $?
exit "$bad"
