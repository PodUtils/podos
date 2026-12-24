#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Find a kfunc with no BTF in the messages of a kernel build (build.sh).
# resolve_btfids only warns about it. The kernel then refuses the whole
# kfunc set at boot: tcg-s390x had no sched_ext, and tcg-loongarch64 no
# conntrack kfuncs. The line "unresolved symbol" alone is no fault: UML has
# no __x64_sys_exit, which a deny list of the BPF verifier names.
#
#   kernels/linux/check-kfunc-btf.sh FILE         the messages of a build
#   kernels/linux/check-kfunc-btf.sh --self-test  saved messages of 3 builds
#
# It prints each faulty line. Exit codes: 0 no fault, 1 the self-test failed
# or FILE is missing, 3 a kfunc has no BTF, 64 usage.
set -eu

[ $# -eq 1 ] || { echo "usage: $0 FILE | --self-test" >&2; exit 64; }

check() {
	[ -f "$1" ] || { echo "check-kfunc-btf: no file $1" >&2; return 1; }
	! grep 'resolve_btfids: no BTF func for kfunc' "$1" || return 3
}

if [ "$1" != --self-test ]; then
	rc=0
	check "$1" || rc=$?
	exit "$rc"
fi

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
bad=0
# t NAME WANT: the messages on stdin must give the exit code WANT.
t() {
	cat >"$tmp"
	rc=0
	check "$tmp" >/dev/null || rc=$?
	[ "$rc" = "$2" ] || { echo "check-kfunc-btf: self-test $1: exit $rc, not $2" >&2; bad=1; }
}
# Run 51505421653 (Linux 7.4, pahole 1.32 without patch 0002).
t tcg-s390x 3 <<'EOF'
WARN: resolve_btfids: no BTF func for kfunc scx_bpf_tid_to_task in scx_kfunc_ids_any
WARN: resolve_btfids: unresolved symbol scx_bpf_tid_to_task
EOF
t tcg-loongarch64 3 <<'EOF'
WARN: resolve_btfids: no BTF func for kfunc bpf_skb_ct_alloc in nf_ct_kfunc_set
WARN: resolve_btfids: no BTF func for kfunc bpf_skb_ct_lookup in nf_ct_kfunc_set
WARN: resolve_btfids: unresolved symbol bpf_skb_ct_lookup
WARN: resolve_btfids: unresolved symbol bpf_skb_ct_alloc
EOF
# Run 51521583212 (Linux 7.3.7).
t uml-smp 0 <<'EOF'
/usr/bin/ld: warning: .tmp_vmlinux2 has a LOAD segment with RWX permissions
  LINK linux
WARN: resolve_btfids: unresolved symbol __x64_sys_exit_group
WARN: resolve_btfids: unresolved symbol __x64_sys_exit
EOF
t empty 0 </dev/null
exit "$bad"
