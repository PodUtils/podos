# SPDX-License-Identifier: 0BSD
# shellcheck shell=bash
# kernel_faults FILE...: the lines of these consoles in which a kernel tells of
# a fault of its own (at most 8), and exit code 0 when there is one. For the
# boot checks (check.sh, check-inproc.sh) and those of vm/.
# A WARN() of Linux 7.3 and later is "WARNING: FILE:LINE at FUNCTION, CPU#N",
# before that "WARNING: CPU: N PID: N at FILE:LINE". A program can write
# "WARNING:" too: so the pattern wants more than the word.
kernel_faults() {
	local found
	found="$(grep -aHE 'BUG: |\bOops\b|WARNING: (CPU: [0-9]|[^ ]+:[0-9]+ at |possible |suspicious |bad unlock)|rcu: INFO|INFO: task .* blocked for more|Bad (rss-counter|page state|page cache)|vmstat_refresh: .* -[0-9]' "$@" | tr -d '\r' | cut -c1-240 | sed -n 1,8p)" || true
	[ -n "$found" ] && printf '%s\n' "$found"
}
