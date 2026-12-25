#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The table test of the copies that podos keeps: fetch() and fetch_commit() of
# lib.sh and kept.sh, with files of this machine as the two sources (no network).
# One line for each case. Exit codes: 0 pass, 1 a case failed.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
t=$(mktemp -d)
trap 'rm -rf "${t:?}"' EXIT
export KEPT_BASE="file://$t/store" KEPT_DIR="$t/kept" KEPT_PINS="$t/pins.py" PODOS_FETCH_WAIT=0 PODOS_WORK="$t/work"
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
mkdir -p "$t/first" "$t/store" "$KEPT_DIR"
# A stand-in for scripts/pins.py: the files SET.pins; the id of a set is its size.
cat >"$t/pins.py" <<'P'
import os, sys
t = os.path.dirname(os.path.abspath(sys.argv[0]))
if sys.argv[1] == "--sets": print("one two")
elif sys.argv[1] == "--id": print(os.path.getsize(f"{t}/{sys.argv[2]}.pins"))
else: print(open(f"{t}/{sys.argv[1]}.pins").read(), end="")
P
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

say "the first source is right" "0 right" "$(get "file://$t/first/a")"
say "no first source and no copy" "1 " "$(get "file://$t/none/a")"
say "wrong bytes and no copy" "2 " "$(echo wrong >"$t/first/w"; get "file://$t/first/w")"
key2=$(printf '%064d' 2) key3=$(printf '%064d' 3)
printf '%s\n' "one $sum file MIT x file://$t/first/a" "one $key2 own - y file://$t/none/own" "one $key3 file NO-COPY z file://$t/none/z" >"$t/one.pins"
echo two >"$t/first/b" && sum2=$(sha256sum <"$t/first/b" | cut -c1-64)
echo "two $sum2 file MIT b file://$t/first/b" >"$t/two.pins"
kept() { bash "$here/kept.sh" "$@" >"$t/log" 2>&1; echo $?; }
publish() { mkdir -p "$t/store/$(cat "$1/tag")" && cp "$1"/* "$t/store/$(cat "$1/tag")/"; }
say "check: a set with no release" 1 "$(kept check one)"
say "put: a set" 0 "$(kept put one "$t/out")"
tag=$(cat "$t/out/tag")
say "put: the copy, and none of a file of podos or one whose licence forbids it" "$sum $tag/${sum:0:12}-a" "$(cat "$KEPT_DIR/one.list")"
publish "$t/out"
say "check: the set has its release" 0 "$(kept check one)"
say "check: no argument asks for all sets" 1 "$(kept check)"
say "put: the other set" 0 "$(kept put two "$t/out2")"
publish "$t/out2"
say "put: another set leaves the first one" 0 "$(kept check)"
say "put: a second time makes no release" "0 " "$(kept put one "$t/again") $(ls "$t/again" 2>/dev/null)"
mv "$t/store/$tag" "$t/lost"
say "put: a release that is not there is made again" "0 $tag" "$(kept put one "$t/again") $(cat "$t/again/tag" 2>/dev/null)"
mv "$t/lost" "$t/store/$tag"
cp "$t/two.pins" "$t/two.old" && echo "two $key2 file MIT c file://$t/none/c" >>"$t/two.pins"
say "check: one pin more" 1 "$(kept check two)"
say "put: a new file with no source" 1 "$(kept put two "$t/out3")"
say "put: a failure keeps the list" "$sum2" "$(cut -d' ' -f1 "$KEPT_DIR/two.list")"
mv "$t/two.old" "$t/two.pins"
echo "$key2 $tag/more" >>"$KEPT_DIR/one.list"
say "check: a copy that no pin asks for" 1 "$(kept check one)"
sed -i '$d' "$KEPT_DIR/one.list"
say "no first source: the copy" "0 right" "$(get "file://$t/none/a")"
say "one line names the copy" 1 "$(grep -c 'the copy of podos' "$t/err")"
say "wrong bytes in the first source: the copy" "0 right" "$(get "file://$t/first/w")"
say "the copy alone" "0 right" "$(get "file://$t/first/w" PODOS_KEPT_ONLY=1)"
say "get: the copy is right" 0 "$(kept get one)"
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
say "a cut file and no copy is no wrong checksum" "1 " "$(get "$web/cut/a" KEPT_DIR=/dev/null)"
# Two builds with one cache: the second starts while the first has a part of the file.
rm -rf "$t/dl"
for n in 1 2; do
	PODOS_DL="$t/dl" bash -c 'set -euo pipefail; . "$1/lib.sh"; f=$(fetch "$2" "$3"); cat "$f"' _ "$here" "$web/slow/a" "$sum" >"$t/two$n" 2>"$t/err$n" &
	pids[n]=$!
	sleep 0.7
done
wait "${pids[1]}" "${pids[2]}"
say "two builds with one cache" "right right a 0" "$(cat "$t/two1") $(cat "$t/two2") $(find "$t/dl" -type f -printf %f) $(cat "$t/err1" "$t/err2" | wc -l)"
kill "$server"
echo damaged >"$t/store/$tag/${sum:0:12}-a"
say "a damaged copy is a fault" "2 " "$(get "file://$t/none/a")"
say "at once, with one line" "1 1" "$(grep -vc '^curl: ' "$t/err") $(grep -c 'the copy of podos is not' "$t/err")"
say "get: a damaged copy" 2 "$(kept get one)"
rm -rf "$t/dl" && mkdir -p "$t/dl" && echo right >"$t/dl/a"
say "a file that another tool put into the cache" "$t/dl/a" "$(PODOS_DL="$t/dl" bash -c '. "$1/lib.sh"; fetch "$2" "$3"' _ "$here" "$t/none/a" "$sum")"

# A commit: from its repository, and from the copy when that is gone.
git init -q "$t/repo" && echo one >"$t/repo/f" && git -C "$t/repo" add f && git -C "$t/repo" commit -q -m one
echo two >"$t/repo/f" && git -C "$t/repo" commit -q -a -m two
git -C "$t/repo" config uploadpack.allowAnySHA1InWant true
c=$(git -C "$t/repo" rev-parse HEAD)
git -C "$t/repo" tag -a -m v1 v1
echo "two $c git MIT repo file://$t/repo refs/tags/v1" >"$t/two.pins"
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
say "put: a commit" 0 "$(kept put two "$t/out4")"
publish "$t/out4"
say "no repository: the copy" "0 two" "$(commit "file://$t/gone")"
say "with the tag of the first source" "$c" "$(git -C "$t/bare" rev-parse 'refs/tags/v1^{commit}')"
# A working tree, from the repository and from the copy, and one with single files of it.
tree() { # tree FUNCTION URL [VARIABLE=VALUE]
	rm -rf "$t/tree" "$t/dl" "$t/w"
	env ${3:+"$3"} PODOS_DL="$t/dl" bash -c 'set -euo pipefail; work="$5"; . "$1/lib.sh"
		[ "$2" = checkout_commit ] || git init -q "$3"
		"$2" "$3" "$4" "$6" refs/tags/v1; git -C "$3" checkout -q "$6"; cat "$3/f"; git -C "$3" describe' _ "$here" "$1" "$t/tree" "$2" "$t/w" "$c" 2>"$t/err" | tr '\n' ' '
}
for f in checkout_commit partial_commit; do
	say "$f: the repository" "two v1 " "$(tree $f "file://$t/repo")"
	say "$f: the copy" "two v1 " "$(tree $f "file://$t/gone")"
	say "$f: the copy alone" "two v1 " "$(tree $f "file://$t/repo" PODOS_KEPT_ONLY=1)"
done
git -C "$t/repo" tag -f -a -m moved v1 HEAD~1 >/dev/null
say "a tag that has moved: the copy" "0 two" "$(commit "file://$t/repo")"
say "get: the copy of a commit" 0 "$(kept get two)"
echo more >>"$t/store/$(cat "$t/out4/tag")/git-repo-${c:0:12}.tar"
say "a damaged copy of a commit" "2 " "$(commit "file://$t/gone")"
sed -i "s|^\($c [^ ]*\) .*|\1|" "$KEPT_DIR/two.list"
say "check: a commit whose copy has no SHA-256" 1 "$(kept check two)"
exit "$bad"
