#!/usr/bin/env bash
# SPDX-License-Identifier: 0BSD
# The test of a GPU of the host in the guest, with no person in it: one command
# on a machine with an NVIDIA GPU, and PASS or FAIL as the last line.
#
#   kernels/linux/boot/gpu-test.sh KERNEL PASST IMAGE.ext4.zst WORKDIR [MINUTES]
#
# KERNEL is uml-smp-linux. It needs no root and no Docker of the host, only the
# right to open the devices, ssh, zstd and python3. MINUTES (default 10) is the
# time of the long part. Steps: the devices and the driver files of the host,
# the same CUDA test on the host as a measure, the boot, nvidia-smi and CUDA in
# the guest with 1 and with 8 threads, a program that is killed while it uses the
# GPU, CUDA while files fill the memory of the guest, a container with the GPU
# (when the guest has a network), and rounds of all that for MINUTES. Each step
# goes to WORKDIR/result.tsv: NAME, pass, fail or skip, a text.
# Variables: VM_MEM (default: 3/4 of the free memory, at most 16G), VM_CPUS,
# TOOLKIT_URL (the package archive of the NVIDIA container toolkit).
# Exit codes: 0 PASS, 1 FAIL, 2 the machine has no usable GPU, 64 usage.
# shellcheck disable=SC1091,SC2034,SC2154 # machine.sh gives and takes variables.
set -uo pipefail
[ $# -ge 4 ] || { echo "usage: $0 KERNEL PASST IMAGE.ext4.zst WORKDIR [MINUTES]" >&2; exit 64; }
kernel=$(realpath "$1") passt=$(realpath "$2") image=$(realpath "$3") minutes="${5:-10}"
here="$(cd "$(dirname "$0")" && pwd)"
vm_dir="$here/../../../vm" gpu="$here/../../../vm/gpu"
mkdir -p "$4" && out="$(realpath "$4")" && w="$out/vm-gpu"
what="gpu check"
: >"$out/result.tsv"
free="$(awk '$1 == "MemAvailable:" { print int($2 / 1024 * 3 / 4) }' /proc/meminfo)"
VM_MEM="${VM_MEM:-$((free > 16384 ? 16384 : free))M}"
. "$vm_dir/boot/machine.sh"

fails=0
# step NAME SECONDS COMMAND...: run it, keep its output, record the result.
step() {
	local n="$1" s="$2" rc=0 t=$SECONDS
	shift 2
	timeout -k 10 "$s" "$@" >"$out/$n.log" 2>&1 || rc=$?
	if [ "$rc" = 0 ]; then
		printf '%s\tpass\t%s s: %s\n' "$n" $((SECONDS - t)) "$(tail -n 1 "$out/$n.log" | tr '\t' ' ' | cut -c1-160)" | tee -a "$out/result.tsv"
	else
		fails=$((fails + 1))
		printf '%s\tfail\texit %s after %s s: %s\n' "$n" "$rc" $((SECONDS - t)) "$(tail -n 1 "$out/$n.log" | tr '\t' ' ' | cut -c1-200)" | tee -a "$out/result.tsv"
	fi
	return "$rc"
}
note() { printf '%s\t%s\t%s\n' "$1" "$2" "$3" | tee -a "$out/result.tsv"; }
finish() {
	{ dmesg 2>/dev/null | grep -i 'xid\|nvrm' | tail -n 20; } >"$out/host-dmesg.txt"
	grep -a 'hostdev:\|WARN\|BUG\|panic\|has not made\|Unexpectedly' "$w/console" >"$out/guest-kernel.txt" 2>/dev/null
	if grep -aq 'WARN\|BUG:\|panic\|has not made\|Unexpectedly' "$out/guest-kernel.txt" 2>/dev/null; then
		fails=$((fails + 1))
		note guest-kernel fail "$(grep -a -m 1 'WARN\|BUG:\|panic\|has not made\|Unexpectedly' "$out/guest-kernel.txt" | cut -c1-200)"
	fi
	cleanup
	echo "logs: $out"
	if [ "$fails" = 0 ]; then echo PASS; exit 0; else echo "FAIL: $fails"; exit 1; fi
}
# In the guest, as the user of the machine: g of machine.sh, with a file as input.
guest() { VM_USER=agent g "$@"; }
export -f g guest

devs="$(sh "$gpu/devices.sh")" || { note devices skip "no usable GPU"; echo "FAIL: no GPU"; exit 2; }
note devices pass "$devs"
step driver-files 120 sh "$gpu/driver-files.sh" "$out/driver" || finish
step host-cuda 300 python3 -I "$gpu/cuda.py" 10 1 || note host "note" "the host itself has no working CUDA: the guest result says more"

machine vm-gpu
unzstd() { zstd -dcq --long=27 "$image" | dd of="$w/disk" bs=1M conv=sparse iflag=fullblock status=none; }
unzstd || { note disk fail "cannot unpack $image"; fails=1; finish; }
truncate -s 40G "$w/disk" && e2fsck -fp "$w/disk" >/dev/null 2>&1; resize2fs "$w/disk" >/dev/null 2>&1
own "$w/disk"
VM_WORDS="uml_threads=8 hostdev=$devs page_reporting.page_reporting_order=4"
# start() ends this script when no login comes: say FAIL also then.
die() { note boot fail "$*"; fails=$((fails + 1)); finish; }
start
note boot pass "login works, mem=$VM_MEM, $cpus CPUs"
export w port

install_driver() {
	tar -C "$out/driver" -cf - . | g 'set -e; d=/usr/local/nvidia; rm -rf $d; mkdir -p $d; tar -C $d -xf -; echo $d/lib >/etc/ld.so.conf.d/nvidia.conf; ldconfig; for b in $d/bin/*; do ln -sf $b /usr/local/bin/; done; cat $d/version'
}
export -f install_driver; export out
step guest-driver 180 bash -c install_driver || finish
g 'cat >/usr/local/bin/cuda.py; chmod 755 /usr/local/bin/cuda.py' <"$gpu/cuda.py"
[ ! -e "$out/driver/bin/nvidia-smi" ] || step guest-smi 120 bash -c 'guest nvidia-smi -L'
step guest-cuda 300 bash -c 'guest cuda.py 20 1'
step guest-cuda-threads 600 bash -c 'guest cuda.py 30 8'
step guest-cuda-again 300 bash -c 'guest cuda.py 5 2'

# A program that dies while the GPU works for it: the next one must find a clean GPU.
killed() {
	guest 'for i in 1 2 3; do cuda.py 60 4 & p=$!; sleep 8; kill -9 $p; wait $p; done 2>/dev/null; cuda.py 5 1'
}
# Files fill the memory: a page that a call needs is then taken away in between.
pressure() {
	guest 'set -e; cd ~; m=$(awk "/MemTotal/ { print int(\$2 / 1024) }" /proc/meminfo); [ -s big ] || head -c ${m}M /dev/zero >big
		(for i in 1 2 3 4; do cat big >/dev/null; done) & cuda.py 40 4 64; wait'
}
export -f killed pressure
step guest-killed 300 bash -c killed
step guest-pressure 900 bash -c pressure

# A container with the GPU: the toolkit comes from the archive of NVIDIA.
container() {
	g "TOOLKIT_URL='${TOOLKIT_URL:-https://nvidia.github.io/libnvidia-container}' bash -s" <<'G'
set -e
export DEBIAN_FRONTEND=noninteractive
if ! command -v nvidia-ctk >/dev/null; then
	curl -fsSL --retry 5 "$TOOLKIT_URL/gpgkey" | gpg --dearmor --yes -o /usr/share/keyrings/nvidia-toolkit.gpg
	echo "deb [signed-by=/usr/share/keyrings/nvidia-toolkit.gpg] $TOOLKIT_URL/stable/deb/amd64 /" >/etc/apt/sources.list.d/nvidia-toolkit.list
	apt-get update -q && apt-get install -y -q --no-install-recommends nvidia-container-toolkit
fi
nvidia-ctk cdi generate --library-search-path /usr/local/nvidia/lib --output /etc/cdi/nvidia.yaml
nvidia-ctk runtime configure --runtime=docker && systemctl restart docker
docker run --rm --device nvidia.com/gpu=all -v /usr/local/bin/cuda.py:/cuda.py:ro python:3-slim python3 /cuda.py 10 2
G
}
export -f container
if g 'curl -fsS -m 20 -o /dev/null https://nvidia.github.io/'; then
	step guest-container 1200 bash -c container
else
	note guest-container skip "the guest has no way to the internet"
fi

end=$((SECONDS + minutes * 60)) r=0
while [ "$SECONDS" -lt "$end" ] && [ "$fails" = 0 ]; do
	r=$((r + 1))
	step "round-$r-threads" 600 bash -c 'guest cuda.py 60 6 32' && step "round-$r-killed" 300 bash -c killed && step "round-$r-pressure" 900 bash -c pressure
done
g 'dmesg | tail -n 200' >"$out/guest-dmesg.txt" 2>&1
g 'grep -c . /proc/driver/nvidia/version' >/dev/null 2>&1 || note proc note "no /proc/driver/nvidia in the guest"
finish
