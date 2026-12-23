# shellcheck shell=sh
# SPDX-License-Identifier: 0BSD
# guest-packages with apk (Alpine).

# "(2/5) Installing a (1.0-r0)" or "( 2/5) ...".
apk_progress() {
	while read -r l; do
		case $l in '('*/*') Installing '* | '('*/*') Upgrading '* | '('*/*') Purging '*) ;; *) continue ;; esac
		n=${l#(} l=${l#*) * }
		of=${n#*/} of=${of%%)*} n=${n%%/*}
		line $((${n# } * 100 / of)) "${l%% *}"
	done
}
apk_run() { run apk_progress sh -c '{ apk --no-progress "$@"; echo $? >/run/podos/packages.pac; } 2>&1 | tee /dev/fd/3; exit "$(cat /run/podos/packages.pac)"' - "$@"; }
why() {
	if grep -qi 'no space left' $log; then echo full
	elif grep -qi 'no such package' $log; then echo name
	elif grep -qi 'temporary error\|network error\|dns\|could not connect\|connection\|timed out\|unable to fetch\|remote server' $log; then echo network
	else echo exit; fi
}

# apk writes its database at the end and with a rename: after a cut, the same
# command again makes it whole.
tool_install() { apk_run add --update-cache "$@" || fault install "$(why)" 1; }
tool_versions() { for p; do apk list --installed "$p" 2>/dev/null | awk -v p="$p" '{ v = substr($1, length(p) + 2); print p "=" v }'; done; }
tool_remove() { apk_run del "$@" || fault remove "$(why)" 1; }
tool_check() {
	# Without the indexes of the repositories, which take 4 s to read.
	run cat apk --repositories-file /dev/null --no-network add --simulate || fault depends exit $?
}
