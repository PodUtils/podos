# SPDX-License-Identifier: 0BSD
# The sources of the static /init of the boot checks (init.c), sourced with $here
# set: check.sh, check-inproc.sh and gvisor-check.sh build the same program.
# shellcheck shell=bash disable=SC2034,SC2154
init_src=()
for f in init kcheck folios feat nat segbase net bench benchthreads umlmem tlbsmp unmap2 refill refill_upper inproc hostvdso sigbus nxjump sigload \
	vecnet forksig cover fusemap umlthreads umlstress umltrace umlreview umlhost; do
	init_src+=("$here/$f.c")
done
