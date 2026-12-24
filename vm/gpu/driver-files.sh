#!/bin/sh
# SPDX-License-Identifier: 0BSD
# Copy the user-space part of the NVIDIA driver of this host into a directory.
# The programs of a guest need these files in exactly the version of the kernel
# module of the host, so no image can hold them.
#
#   vm/gpu/driver-files.sh DIR
#
# DIR gets lib/ (each lib*.so.VERSION and the links to it), bin/ (nvidia-smi and
# others that are there), icd/ (the Vulkan, EGL and OpenCL lists) and the file
# version. Exit codes: 0 done, 1 no driver or a file is missing, 64 usage.
set -eu
[ $# -eq 1 ] || { echo "usage: $0 DIR" >&2; exit 64; }
out="$1"
fail() { echo "driver-files: $*" >&2; exit 1; }

ver="$(sed -n 's/^NVRM version:.*[^0-9.]\([0-9][0-9]*\.[0-9][0-9.]*\)[^0-9.].*/\1/p' /proc/driver/nvidia/version 2>/dev/null | head -n 1)"
dirs="$(for l in $(ldconfig -p 2>/dev/null | sed -n 's/.*libnvidia-ml\.so.* => //p'); do dirname "$(readlink -f "$l")"; done
	printf '%s\n' /usr/lib64-nvidia /usr/lib/x86_64-linux-gnu /usr/lib64 /usr/local/nvidia/lib64 /usr/lib/x86_64-linux-gnu/nvidia/current)"
lib=""
for d in $dirs; do
	for f in "$d"/libnvidia-ml.so.[0-9]*.[0-9]*; do
		[ -f "$f" ] || continue
		v="${f##*libnvidia-ml.so.}"
		# gVisor can have no /proc/driver/nvidia: the library tells the version.
		[ -n "$ver" ] || ver="$v"
		[ "$v" != "$ver" ] || { lib="$d"; break 2; }
	done
done
[ -n "$ver" ] || fail "no NVIDIA driver on this host"
[ -n "$lib" ] || fail "no libnvidia-ml.so.$ver (the version of the kernel module)"

# Only a directory that this script made is replaced.
if [ -e "$out" ]; then
	[ -f "$out/.podos-driver-files" ] || fail "$out is there and is not of this script: name another directory"
	rm -rf "$out"
fi
mkdir -p "$out/lib" "$out/bin" "$out/icd" && : >"$out/.podos-driver-files"
for f in "$lib"/lib*.so."$ver"; do
	[ -f "$f" ] && cp -L "$f" "$out/lib/"
done
# The links by which programs find them: libcuda.so.1, libcuda.so, ...
for f in "$lib"/lib*.so*; do
	[ -L "$f" ] || continue
	t="$(basename "$(readlink -f "$f")")"
	[ ! -f "$out/lib/$t" ] || ln -sf "$t" "$out/lib/${f##*/}"
done
for l in libcuda.so.1:libcuda.so libnvidia-ml.so.1:libnvidia-ml.so libnvidia-ptxjitcompiler.so.1:libnvidia-ptxjitcompiler.so; do
	n="${l%%:*}" b="${l##*:}"
	[ ! -f "$out/lib/$b.$ver" ] || [ -e "$out/lib/$n" ] || ln -sf "$b.$ver" "$out/lib/$n"
done
for b in nvidia-smi nvidia-debugdump nvidia-persistenced nvidia-cuda-mps-control nvidia-cuda-mps-server; do
	p="$(command -v "$b" 2>/dev/null || true)"
	[ -z "$p" ] || cp -L "$p" "$out/bin/"
done
for f in /usr/share/vulkan/icd.d/nvidia_icd*.json /etc/vulkan/icd.d/nvidia_icd*.json /usr/share/glvnd/egl_vendor.d/10_nvidia.json /etc/OpenCL/vendors/nvidia.icd; do
	[ ! -f "$f" ] || cp -L "$f" "$out/icd/"
done
[ -e "$out/lib/libcuda.so.1" ] || fail "no libcuda.so.$ver in $lib"
echo "$ver" >"$out/version"
echo "driver-files: $ver from $lib: $(find "$out/lib" -type f | wc -l) libraries, $(find "$out/bin" -type f | wc -l) programs"
