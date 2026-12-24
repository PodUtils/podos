# shellcheck shell=sh disable=SC2154 # log: guest-packages
# SPDX-License-Identifier: 0BSD
# guest-packages with apt (Debian, Ubuntu). The rules are those of the setup.
# A question about an edited configuration file keeps the file of the user.
export DEBIAN_FRONTEND=noninteractive DEBCONF_NONINTERACTIVE_SEEN=true APT_LISTCHANGES_FRONTEND=none

# lock: how long to wait for another package tool, in seconds.
lock=300
apt() { run status apt_progress apt-get -y -o APT::Status-Fd=3 -o Dpkg::Progress-Fancy=0 -o Dpkg::Use-Pty=0 -o DPkg::Lock::Timeout=$lock \
	-o Dpkg::Options::=--force-confold -o Dpkg::Options::=--force-confdef \
	-o "DPkg::Pre-Invoke::=/usr/lib/podos/guest-packages room $log" "$@"; }
# apt looks only at the room for the downloads. A disk that gets full while dpkg
# writes leaves torn packages, so apt asks here before the first call of dpkg:
# what it has said of the size, with a tenth and 4 MiB for the database.
tool_room() {
	for _ in 1 2 3 4 5 6 7 8 9 10; do
		grep -q 'disk space will be used\|disk space will be freed\|Space needed:\|Freed space:' "$1" && break
		sleep 0.05
	done
	# shellcheck disable=SC2046 # two numbers
	set -- "$1" $(stat -f -c '%a %S' /usr)
	awk -v free="$2" -v size="$3" '
		function bytes(n, u) { gsub(/,/, "", n); return n * (u == "kB" ? 1e3 : u == "MB" ? 1e6 : u == "GB" ? 1e9 : 1) }
		/After this operation, .* disk space will be used/ { need = bytes($4, $5) }
		/^ *Space needed:/ { need = bytes($3, $4) }
		END { if (need && need * 1.1 + 4194304 > free * size) { print "No space left on device: the packages need " need " bytes"; exit 1 } }' "$1"
}
# KIND:PACKAGE:PERCENT:TEXT. The download is the first 40 of 100.
apt_progress() {
	while IFS=: read -r what name part _; do
		case $what in
		dlstatus) line $((${part%%.*} * 40 / 100)) '' ;;
		pmstatus) line $((40 + ${part%%.*} * 60 / 100)) "$name" ;;
		esac
	done
}
why() {
	if grep -qi 'no space left\|enough free space' "$log"; then echo full
	elif grep -qi 'unable to locate package\|no installation candidate' "$log"; then echo name
	elif grep -qi 'could not resolve\|temporary failure\|could not connect\|cannot initiate the connection\|connection timed out\|connection failed\|connection reset\|unable to connect\|unable to fetch\|failed to fetch\|error reading from server' "$log"; then echo network
	else echo exit; fi
}

# A cut can leave packages that are unpacked and not set up, and one whose files
# dpkg was replacing just then ("reinstreq"). Only a new unpacking heals that
# one, and until then apt refuses everything. dpkg goes first: with its journal
# in /var/lib/dpkg/updates apt does nothing. `apt -f install` with no name
# unpacks a torn package again and brings what it needs; with a name apt
# refuses while something that it needs is not there. Without a cut this does
# nothing.
tool_broken() {
	[ -n "$(ls /var/lib/dpkg/updates 2>/dev/null)" ] ||
		grep -qE '^Status: [a-z]+ ([a-z-]*reinstreq [a-z-]+|ok (half-installed|half-configured|unpacked))$' /var/lib/dpkg/status
}
# Nobody has asked for this repair: when another tool has just taken the lock, it
# leaves. `guest install` repairs too.
tool_repair() {
	lock=0
	# shellcheck disable=SC2034 # guest-packages reads faults
	repair || ! grep -q 'dpkg frontend lock\|Could not get lock' "$log" || faults=''
}
configure() { run status cat dpkg --force-confold --force-confdef --configure -a; }
torn() { dpkg-query -W -f '${db:Status-Eflag} ${binary:Package}\n' 2>/dev/null | sed -n 's/^reinstreq //p'; }
broken() { [ -n "$(dpkg --audit 2>/dev/null)" ] || [ -n "$(ls /var/lib/dpkg/updates 2>/dev/null)" ]; }
repair() {
	broken || return 0
	configure
	if [ -n "$(torn)" ]; then
		# The lists of the image can be older than the archive.
		apt -f install || { run status cat apt-get update && apt -f install; }
		# shellcheck disable=SC2046 # names of packages
		[ -z "$(torn)" ] || apt --reinstall install $(torn)
	fi
	configure || apt -f install
	broken || return 0
	fault repair "$(why)" 1
	return 1
}
tool_install() {
	repair || return
	apt --no-install-recommends install "$@" || {
		[ "$(why)" != full ] || { fault install full 1; downloads; return; }
		# The lists of the image can be older than the archive.
		run status cat apt-get update || { fault update "$(why)" 1; return; }
		apt --no-install-recommends install "$@" || fault install "$(why)" 1
	}
	downloads
}
# Not `apt-get clean`: it deletes the parsed lists too, and the next command of
# apt then takes 19 s in place of 3 s.
downloads() { find /var/cache/apt/archives -type f ! -name lock -delete; }
tool_versions() { dpkg-query -W -f '${Package}=${Version} ' "$@" 2>/dev/null; }
# Not purge: what the user has edited in /etc stays for the next install.
# apt takes along each package that needs a removed one, also a program that the
# user has installed by hand. Then nothing is removed, and the result has the
# names of those programs ("needed"). pacman and apk keep them by themselves.
tool_remove() {
	repair || return
	apt-get -s --auto-remove remove "$@" 2>/dev/null | awk '$1 == "Remv" { print $2 }' | bare >"$run/plan"
	apt-mark showmanual | bare >"$run/manual"
	printf '%s\n' "$@" | bare >"$run/asked"
	LC_ALL=C comm -12 "$run/plan" "$run/manual" | LC_ALL=C comm -23 - "$run/asked" >"$run/needed"
	[ ! -s "$run/needed" ] || { fault remove needed 1; return; }
	apt --auto-remove remove "$@" || fault remove "$(why)" 1
}
# Names without the architecture, in the order that comm wants.
bare() { sed 's/:.*//' | LC_ALL=C sort -u; }
# For the build of the image: its packages, and none of them goes with another one.
tool_list() { dpkg-query -W -f '${Package}\n'; }
tool_keep() { tool_list | xargs apt-mark manual >/dev/null; }
tool_check() {
	[ -z "$(dpkg --audit 2>&1)" ] || fault audit exit 1
	run status cat apt-get -o DPkg::Lock::Timeout=60 check || fault depends exit $?
}
tool_manual() { apt-mark showmanual; }
