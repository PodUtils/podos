#!/bin/bash
# quick.sh TARGET KERNEL OUTNAME PART...: the new checks of one kernel, all parts at one time; runs in the container; one line a part
# parts: write-error write-edges write-names filter back rows:NAME guard:NAME
t=$1 k=$2 o=$3; shift 3; H=$(pwd)/kernels/linux/boot; Z=$PODOS_WORK/tools/zig/zig; O=$PODOS_WORK/quick/$o; rm -rf "$PODOS_WORK/quick/$o"; mkdir -p $O; cp $k $O/linux; chmod a+rx $O $O/linux
export XDG_CACHE_HOME=$O/cache ZIG_GLOBAL_CACHE_DIR=$PODOS_WORK/quick/zc
one() { # KIND ARG
  case $1 in
  write) [ $t = uml-inproc ] && w= || w="${WORDS:-seccomp=on}"; ln -f $O/linux $O/linux-$2; HOSTWRITE_ONLY=$2 $H/hostwrite.sh $o-$2 $O/linux-$2 $O/w-$2 $Z $w ;;
  rows) $H/hostrows.sh $t $O/linux $O/rows-$2 $Z $2 ;;
  guard) $H/check-guard.sh $O/linux $O/g-$2 $Z $2 ;;
  back) d=$O/back; mkdir -p $d/root $d/run $d/tmp; here=$H; . $H/initsrc.sh; $Z cc -target x86_64-linux-musl -static -Os -o $d/root/init "${init_src[@]}" || return 1; echo moveback > $d/root/checks
    (cd $d/root && find . -mindepth 1 | sed 's|^\./||' | cpio -o -H newc --quiet) | gzip -1 >$d/i.gz
    env -i PATH=/usr/bin:/bin HOME=$d/run TMPDIR=$d/tmp timeout -k 5 150 $O/linux mem=2G ncpus=2 initrd=$d/i.gz con0=fd:0,fd:1 con=null uml_dir=$d/run umid=t panic=-1 </dev/null >$d/log 2>&1; r=$?; tr -d '\0' <$d/log | grep -a "moveback\|PODOS-BOOT\|BUG\|WARN\|mremap"; return $r ;;
  esac; }
for p in "$@"; do ( one ${p%%:*} ${p#*:} > $O/${p/:/-}.log 2>&1; r=$?; echo "== $p rc $r: $(tail -n 3 $O/${p/:/-}.log | cut -c1-330)" ) & done; wait; echo QUICK-DONE
