# SPDX-License-Identifier: 0BSD
# The sources of the static /init of the boot checks (init.c), sourced with $here
# set: check.sh, check-inproc.sh and gvisor-check.sh build the same program.
# shellcheck shell=bash disable=SC2034,SC2154
init_src=()
for f in init kcheck feat fentry nat segbase folios net bench umlmem tlbsmp unmap2 filemap refill refill_upper inproc \
	textpatch textpatch2 oddflags bigrange swapwin forkframe hostvdso sigbus nxjump sigload vecnet vecpeer forksig cover fusemap benchthreads \
	umlthreads umlstress umltrace umlreview umlhost stands turns moveback badbuf fpregs stale5 stale5limit smaps; do
	init_src+=("$here/$f.c")
done
