# shellcheck shell=sh disable=SC2154 # log: guest-packages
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
apk_run() { run words apk_progress apk --no-progress "$@"; }
why() {
	if grep -qi 'no space left' "$log"; then echo full
	elif grep -qi 'no such package' "$log"; then echo name
	elif grep -qi 'temporary error\|network error\|dns\|could not connect\|connection\|timed out\|unable to fetch\|remote server' "$log"; then echo network
	else echo exit; fi
}

# apk writes its database at the end and with a rename: after a cut, the same
# command again makes it whole.
apk_estimate() {
	apk --no-progress add --simulate "$@" >"$run/plan" || return 1
	# The last word in an upgrade is the new version. Query that exact version.
	awk '/^\([[:space:]]*[0-9]+\/[0-9]+\)/ {
		sub(/^\([^)]*\) /,"")
		if ($1 ~ /^(Installing|Upgrading|Downgrading|Reinstalling|Replacing)$/) {
			version=$NF; gsub(/[()]/,"",version); print $2 "=" version
		} else if ($1 == "Purging") print $2 "="
		else exit 1
	}' "$run/plan" >"$run/changed" || return 1
	if [ ! -s "$run/changed" ]; then
		printf 'Download size: 0 B\nSpace needed: 0 B\n' >&2
		return
	fi
	# apk query returns YAML records with numeric byte counts.
	sed '/=$/d' "$run/changed" | xargs -r apk query --from repositories --format yaml \
		--fields name,installed-size,file-size >"$run/sizes" || return 1
	apk query --from installed --format yaml --fields name,installed-size '*' >"$run/old" || return 1
	awk 'FILENAME==ARGV[1] { split($0,p,"="); changed[p[1]]=1; if (p[2]!="") need[p[1]]=1; next }
		$1=="-" && $2=="name:" { n=$3; next }
		FILENAME==ARGV[2] && n in need {
			if ($1=="installed-size:") space+=$2
			if ($1=="file-size:") { bytes+=$2; size[n]=1 }
		}
		FILENAME==ARGV[3] && n in changed && $1=="installed-size:" { space-=$2 }
		END {
			# A package that only names others has no installed-size.
			for (n in need) if (!(n in size)) exit 1
			printf "Download size: %.0f B\nSpace needed: %.0f B\n", bytes, (space>0 ? space : 0)
		}' "$run/changed" "$run/sizes" "$run/old" >&2
}
tool_install() {
	# A simulation cannot refresh an empty apk cache.
	apk --no-progress update >&2 && apk_estimate "$@" || echo "apk: package sizes unavailable" >&2
	apk_run add "$@" || fault install "$(why)" 1
}
tool_broken() { return 1; }
tool_room() { usage; }
tool_repair() { :; }
tool_versions() { for p; do apk list --installed "$p" 2>/dev/null | awk -v p="$p" '{ v = substr($1, length(p) + 2); print p "=" v }'; done; }
tool_remove() { apk_run del "$@" || fault remove "$(why)" 1; }
# For the build of the image. /etc/apk/world has what the image wants, so apk
# keeps it and what it needs.
tool_list() { apk info; }
tool_keep() { apk info | xargs apk --no-network --repositories-file /dev/null add >&2; }
tool_check() {
	# Without the indexes of the repositories, which take 4 s to read.
	run status cat apk --repositories-file /dev/null --no-network add --simulate || fault depends exit $?
}
tool_manual() { sed -E 's/[@<>=~].*$//' /etc/apk/world; }
