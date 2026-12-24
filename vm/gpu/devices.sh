#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Print the value of hostdev= for the NVIDIA devices that this user can open:
# /dev/nvidiactl,/dev/nvidia-uvm,... It makes the nodes of nvidia-uvm first when
# the host has nvidia-modprobe. Exit codes: 0 done, 1 no usable GPU.
set -eu
command -v nvidia-modprobe >/dev/null 2>&1 && nvidia-modprobe -u -c 0 >/dev/null 2>&1 || true
out="" gpu=0
for d in /dev/nvidiactl /dev/nvidia-uvm /dev/nvidia-uvm-tools /dev/nvidia-modeset /dev/nvidia[0-9]*; do
	[ -c "$d" ] || continue
	(exec 3<>"$d") 2>/dev/null || { echo "devices: $d: no permission" >&2; continue; }
	out="$out,$d"
	case "$d" in /dev/nvidia[0-9]*) gpu=1 ;; esac
done
case "$out" in *nvidiactl*nvidia-uvm*) ;; *) gpu=0 ;; esac
[ "$gpu" = 1 ] || { echo "devices: no usable GPU: /dev/nvidiactl, /dev/nvidia-uvm and one /dev/nvidiaN are needed" >&2; exit 1; }
echo "${out#,}"
