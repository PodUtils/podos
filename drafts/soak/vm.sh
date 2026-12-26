#!/bin/bash
# vm.sh KERNEL: the machine of the soak in run/soak, from disk.ready or base.img, with the command line of vm/README.md; stays until the kernel ends
cd "$(dirname "$0")" || exit 1; B=$PWD w=$B/run/soak; k=$(realpath "$1"); rm -rf "$w"; mkdir -p "$w"/{seed/rw,uml,beat} "$B/mem"
[ -f key ] || ssh-keygen -q -t ed25519 -N '' -f key; cp key.pub "$w/seed/authorized_keys"; echo soak >"$w/seed/hostname"; date -u -d "+60 hours" +%FT%TZ >"$w/seed/expires"
if [ -f disk.ready ]; then cp --sparse=always disk.ready "$w/disk"; else cp --sparse=always base.img "$w/disk"; truncate -s 30G "$w/disk"; fi; cp "$k" "$w/linux"; chmod 755 "$w/linux"; cd "$w" || exit 1
bash "$B/passt.sh" &
for i in $(seq 100); do [ -S net.sock ] && break; sleep 0.05; done
env -i PATH=/usr/bin:/bin HOME="$w" TMPDIR="$B/mem" "$w/linux" mem=${MEM:-18G} ncpus=${NCPUS:-4} seccomp=on "ubd0=$w/disk" root=/dev/ubda rw con0=null,fd:1 con=null "uml_dir=$w/uml" umid=vm "hostfs.seed=$w/seed" "hostfs.beat=$w/beat" podos.hostseed=/seed \
	"vec0:transport=bess,dst=$w/net.sock,mac=5a:94:ef:e4:0c:ee,mtu=65520" sysctl.net.ipv4.ip_forward=1 $EXTRA >console 2>&1 </dev/null & vm=$!
echo $vm >pid; echo "$(date -u +%FT%TZ) start pid $vm" >>life; wait $vm; rc=$?; echo "$(date -u +%FT%TZ) end exit $rc" >>life; kill "$(cat passt.pid)"
