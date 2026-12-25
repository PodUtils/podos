#!/bin/sh
# SPDX-License-Identifier: 0BSD
# The smoke test of the browser layer (image agent-box-browser), as the user
# agent, with no network (images/build.sh, step smoke): Chromium runs the
# script of a page with its sandbox on, prints the page and makes a picture
# of it, and chromedriver starts.
# Exit codes: 0 done, 1 a step failed.
set -eu
fail() { echo "browsersmoke: $*" >&2; exit 1; }

chromium --version
chromedriver --version
d=$(mktemp -d)
cat >"$d/page.html" <<'P'
<!doctype html><title>t</title><p id=p>no script</p>
<script>document.getElementById("p").textContent = "sum " + [1, 2, 3].reduce((a, b) => a + b)</script>
P
# page ARGUMENT...: Chromium without a window, with a new profile.
page() { timeout 120 chromium --headless --user-data-dir="$d/profile" "$@" "file://$d/page.html" 2>"$d/err"; }
page --dump-dom >"$d/dom" || { cat "$d/err" >&2; fail "chromium ended with an error"; }
grep -q '>sum 6<' "$d/dom" || { cat "$d/dom" "$d/err" >&2; fail "the script of the page did not run"; }
echo "chromium: a page and its script, with the sandbox"
page --window-size=400,300 --screenshot="$d/page.png" >/dev/null || { cat "$d/err" >&2; fail "no picture"; }
file "$d/page.png" | grep -q 'PNG image data, 400 x 300' || fail "the picture is not a PNG of 400 x 300"
echo "chromium: a picture of the page"
for f in sans-serif serif monospace emoji; do
	m=$(fc-match "$f")
	case "$m" in *Liberation* | *DejaVu* | *Noto*) echo "font $f: $m" ;; *) fail "font $f: $m" ;; esac
done
fc-match Arial | grep -q Liberation || fail "Arial is not Liberation Sans: the text of a page gets other widths"
grep -rlF -e --no-sandbox /etc/chromium.d && fail "a file of /etc/chromium.d switches the sandbox off"
rm -rf "$d"
echo "browsersmoke: pass"
