# SPDX-License-Identifier: 0BSD
# Shared helpers of the podos kernel builds, sourced (bash). The caller
# sets $work (work directory) and may set PODOS_DL (download cache).
# shellcheck shell=bash

kernels_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$kernels_dir/toolchain.env"

log() { printf '=== [%s] %s\n' "$(date -u +%H:%M:%S)" "$*"; }
die() { echo "${0##*/}: $*" >&2; exit "${2:-1}"; }

# kept KEY: the copy that podos keeps of a file (KEY is its SHA-256) or of a
# commit, as "URL SHA256", from kept/SET.list (kernels/kept.sh). Fails when there is
# none. A line with no SHA-256 for its asset is no copy (kept.sh check names it).
# KEPT_BASE is another place of the releases (kernels/kept-test.sh).
kept() {
	cat "${KEPT_DIR:-$kernels_dir/kept}"/*.list 2>/dev/null | awk -v k="$1" -v b="${KEPT_BASE:-https://github.com/PodUtils/podos/releases/download}" \
		'$1 == k { s = $3 == "" ? $1 : $3; if (length(s) == 64) { print b "/" $2, s; found = 1 } k = "" } END { exit !found }'
}

# fetch URL SHA256: download into the cache once, check the sum each time,
# and print the path. When URL does not give the right bytes, the copy of podos
# does, and a line says so. A copy with another sum is a fault at once.
# PODOS_KEPT_ONLY=1 asks for the copy alone. Exit 2 on a wrong sum.
fetch() {
	local url="$1" sum="$2" f wait copy from
	local dl="${PODOS_DL:-$work/dl}" part got
	# A file that another tool put into the cache under its own name.
	f="$dl/${url##*/}"
	if [ -f "$f" ] && echo "$sum  $f" | sha256sum -c --quiet - >/dev/null 2>&1; then
		printf '%s\n' "$f"
		return
	fi
	# Two files can have one name, so a download has a directory of its own.
	dl="$dl/${sum:0:12}"
	copy=$(kept "$sum") && copy=${copy% *} || copy=''
	[ "${PODOS_KEPT_ONLY:-0}" != 1 ] || [ -n "$copy" ] || die "podos keeps no copy of $url"
	f="$dl/${url##*/}"
	mkdir -p "$dl"
	# A cached file that is damaged is downloaded again.
	if [ -f "$f" ] && ! echo "$sum  $f" | sha256sum -c --quiet - >/dev/null 2>&1; then
		[[ ${PODOS_OFFLINE:-0} != 1 ]] || die "offline: cached SHA-256 differs: $f" 2
		rm -f "$f"
	fi
	if [ ! -f "$f" ]; then
		[[ ${PODOS_OFFLINE:-0} != 1 ]] || die "offline: missing cached $f"
		# A server can refuse a connection or send an empty file for some
		# minutes (T-093): try for about five, and take only the right bytes.
		# One that stands still is given up after a minute. Two builds can
		# share the cache, so each has a part of its own.
		part=$(mktemp "$f.XXXXXX") got=''
		for wait in 5 10 20 40 60 80 80 0; do
			for from in "$url" "$copy"; do
				[ -n "$from" ] || continue
				[ "$from" = "$copy" ] || [ "${PODOS_KEPT_ONLY:-0}" != 1 ] || continue
				curl -qfsSL --connect-timeout 30 --speed-limit 1 --speed-time "${PODOS_FETCH_STALL:-60}" \
					--retry "$([ -n "$copy" ] && echo 0 || echo 2)" --retry-delay 5 -o "$part" "$from" || continue
				[ ! -s "$part" ] || got=1
				if ! echo "$sum  $part" | sha256sum -c --quiet - >/dev/null 2>&1; then
					[ "$from" != "$copy" ] || { rm -f "$part"; die "the copy of podos is not $sum: $copy" 2; }
					continue
				fi
				[ "$from" != "$copy" ] || log "no right bytes from $url: the copy of podos, $copy" >&2
				chmod 644 "$part"
				mv "$part" "$f"
				break 2
			done
			[ "$wait" = 0 ] || { log "no right bytes from $url, the next try in $wait s" >&2; sleep "${PODOS_FETCH_WAIT:-$wait}"; }
		done
		rm -f "$part"
		# Whole files with other bytes, or no whole file at all.
		[ -f "$f" ] || [ -z "$got" ] || die "sha256 of $url is not $sum" 2
		[ -f "$f" ] || die "download failed: $url"
	fi
	echo "$sum  $f" | sha256sum -c --quiet - >/dev/null 2>&1 ||
		die "sha256 of $f is not $sum" 2
	printf '%s\n' "$f"
}

# fetch_commit DIR URL COMMIT [REF]: a bare repository DIR with COMMIT, without its
# history, as REF (default refs/heads/pin). A tag stays what it is in URL, because a
# build can ask `git describe`. When URL does not give it, the copy of podos does. git
# names each object by its hash, so the bytes are right from either.
fetch_commit() {
	local d="$1" url="$2" c="$3" ref="${4:-refs/heads/pin}" n copy f
	[ "$(git -C "$d" rev-parse -q --verify "$ref^{commit}" 2>/dev/null)" != "$c" ] || return 0
	mkdir -p "$(dirname "$d")"
	copy=$(kept "$c") || copy=''
	for n in 1 2 3; do
		[ "${PODOS_KEPT_ONLY:-0}" != 1 ] || break
		rm -rf "$d.tmp"
		git init -q --bare "$d.tmp"
		if remote_commit "$d.tmp" "$url" "$c" "$ref"; then break; fi
		rm -rf "$d.tmp"
		[ -z "$copy" ] || break
		[ "$n" = 3 ] || { log "no commit $c from $url, the next try in $((n * 20)) s" >&2; sleep "${PODOS_FETCH_WAIT:-$((n * 20))}"; }
	done
	if [ ! -d "$d.tmp" ]; then
		[ -n "$copy" ] || die "no commit $c from $url, and podos keeps no copy"
		log "no commit $c from $url: the copy of podos, ${copy% *}" >&2
		f=$(PODOS_KEPT_ONLY=0 fetch "${copy% *}" "${copy#* }")
		mkdir "$d.tmp"
		tar -xf "$f" --no-same-owner -C "$d.tmp"
		git -C "$d.tmp" fsck --no-dangling --no-progress >/dev/null || die "the copy of $c is damaged" 2
	fi
	[ "$(git -C "$d.tmp" rev-parse "$ref^{commit}")" = "$c" ] || die "$d is not $c" 2
	# A partial or a shallow fetch from this repository asks for single objects.
	git -C "$d.tmp" config uploadpack.allowFilter true
	git -C "$d.tmp" config uploadpack.allowAnySHA1InWant true
	rm -rf "$d"
	mv "$d.tmp" "$d"
}

# remote_commit DIR URL COMMIT REF [ARG...]: COMMIT of URL as REF in the repository
# DIR, with these arguments of git fetch. A server that stands still is given up.
remote_commit() {
	local d="$1" url="$2" c="$3" ref="$4" from="+$3:$4"
	shift 4
	case "$ref" in refs/tags/*) from="+$ref:$ref" ;; esac
	set -- git -C "$d" -c http.lowSpeedLimit=1 -c "http.lowSpeedTime=${PODOS_FETCH_STALL:-60}" fetch -q --no-tags "$@"
	# A server of dumb HTTP has no shallow fetch: take the history of the tag.
	timeout 900 "$@" --depth 1 "$url" "$from" || { [ "$ref" != "${ref#refs/tags/}" ] && timeout 900 "$@" "$url" "$from"; } || return 1
	[ "$(git -C "$d" rev-parse "$ref^{commit}")" = "$c" ] || { log "$ref of $url is not $c" >&2; return 1; }
}

# checkout_commit DIR URL COMMIT [REF]: a working tree DIR at COMMIT, from URL or from
# the copy of podos.
checkout_commit() {
	local d="$1" b="$work/git/${3:0:12}" ref="${4:-refs/heads/pin}"
	fetch_commit "$b" "$2" "$3" "$ref"
	rm -rf "$d.tmp" && mkdir -p "$d.tmp"
	git -C "$d.tmp" init -q
	git -C "$d.tmp" remote add origin "$2"
	remote_commit "$d.tmp" "file://$b" "$3" "$ref" || die "cannot check out $3" 2
	git -C "$d.tmp" -c advice.detachedHead=false -c core.autocrlf=false checkout -q --detach "$3"
	rm -rf "$d" "$b"
	mv "$d.tmp" "$d"
}

# partial_commit DIR URL COMMIT REF: COMMIT in the repository DIR without its files,
# which git then takes one by one: for a few files of a large tree.
partial_commit() {
	local b="$work/git/${3:0:12}"
	git -C "$1" remote add origin "$2" 2>/dev/null || git -C "$1" remote set-url origin "$2"
	if [ "${PODOS_KEPT_ONLY:-0}" = 1 ] || ! remote_commit "$1" origin "$3" "$4" --filter=blob:none; then
		fetch_commit "$b" "$2" "$3" "$4"
		git -C "$1" remote set-url origin "file://$b"
		remote_commit "$1" origin "$3" "$4" --filter=blob:none || die "cannot fetch $3" 2
	fi
}

# ensure_zig DIR: the pinned Zig in DIR/zig.
ensure_zig() {
	local t="$1" f version
	if [ ! -x "$t/zig/zig" ]; then
		log "Zig $ZIG_VERSION"
		f="$(fetch "$ZIG_URL" "$ZIG_SHA256")"
		rm -rf "$t/zig" && mkdir -p "$t/zig"
		tar -xJf "$f" -C "$t/zig" --strip-components=1
	fi
	version=$("$t/zig/zig" version) && [[ $version == "$ZIG_VERSION" ]] || die "expected Zig $ZIG_VERSION in $t/zig" 2
}

# ensure_node DIR: the pinned Node in DIR/node.
ensure_node() {
	local t="$1" f version work="${work:-$1}"
	if [ ! -x "$t/node/bin/node" ]; then
		log "Node $NODE_VERSION"
		f="$(fetch "$NODE_URL" "$NODE_SHA256")"
		rm -rf "$t/node" && mkdir -p "$t/node"
		tar -xJf "$f" -C "$t/node" --strip-components=1
	fi
	version=$("$t/node/bin/node" --version) && [[ $version == "v$NODE_VERSION" ]] || die "expected Node $NODE_VERSION in $t/node" 2
}

# ensure_tools DIR: clang (LLVM), Zig and Node from the pins, in DIR.
ensure_tools() {
	local t="$1" f
	if [ ! -x "$t/llvm/bin/clang" ]; then
		log "LLVM $LLVM_VERSION"
		f="$(fetch "$LLVM_URL" "$LLVM_SHA256")"
		rm -rf "$t/llvm" && mkdir -p "$t/llvm"
		# Only the tools and clang's resource directory: the full tree is
		# about 9 GB, and no build here needs its libraries or headers.
		tar -xJf "$f" -C "$t/llvm" --strip-components=1 --wildcards '*/bin/*' '*/lib/clang/*'
	fi
	ensure_zig "$t"
	ensure_node "$t"
	# Check the selected executables on both cold and warm runs.
	local clang_version
	clang_version=$("$t/llvm/bin/clang" --version) || die "cannot run clang" 2
	case "${clang_version%%$'\n'*} " in
	"clang version $LLVM_VERSION "*) ;;
	*) die "expected clang $LLVM_VERSION in $t/llvm" 2 ;;
	esac
}

# ensure_musl_sysroot DIR ARCH: the headers and libraries of musl for ARCH
# (amd64 or arm64) in DIR/sysroot-musl-ARCH, from musl-dev and the uapi
# headers of linux-libc-dev of the pinned Debian snapshot
# (kernels/toolchain.env), in the layout of the clang musl driver
# (usr/include, usr/lib). Prints the path. The stamp holds the sums.
ensure_musl_sysroot() {
	local t="$1" arch="$2" sr deb sum gnu sums
	case "$arch" in
	amd64) deb="$MUSL_DEV_AMD64_URL" sum="$MUSL_DEV_AMD64_SHA256" gnu=x86_64-linux-gnu ;;
	arm64) deb="$MUSL_DEV_ARM64_URL" sum="$MUSL_DEV_ARM64_SHA256" gnu=aarch64-linux-gnu ;;
	*) die "no musl sysroot for $arch" 64 ;;
	esac
	sr="$t/sysroot-musl-$arch"
	sums="$sum $SYSROOT_LINUX_LIBC_DEV_SHA256"
	if [ "$(cat "$sr/.podos-sums" 2>/dev/null)" != "$sums" ]; then
		log "musl sysroot $arch: ${deb##*/}, ${SYSROOT_LINUX_LIBC_DEV_URL##*/}" >&2
		rm -rf "$sr" "$sr.tmp" && mkdir -p "$sr.tmp/x" "$sr.tmp/usr/include" "$sr.tmp/usr/lib"
		dpkg-deb -x "$(fetch "$deb" "$sum")" "$sr.tmp/x" || die "cannot unpack ${deb##*/}"
		dpkg-deb -x "$(fetch "$SYSROOT_LINUX_LIBC_DEV_URL" "$SYSROOT_LINUX_LIBC_DEV_SHA256")" "$sr.tmp/x" ||
			die "cannot unpack ${SYSROOT_LINUX_LIBC_DEV_URL##*/}"
		cp -a "$sr.tmp/x/usr/include/${gnu%-gnu}-musl/." "$sr.tmp/usr/include/"
		cp -a "$sr.tmp/x/usr/lib/${gnu%-gnu}-musl/." "$sr.tmp/usr/lib/"
		# The uapi headers of Debian are relative symbolic links: copy their
		# targets.
		cp -RL "$sr.tmp/x/usr/include/linux" "$sr.tmp/x/usr/include/asm-generic" "$sr.tmp/usr/include/"
		cp -RL "$sr.tmp/x/usr/include/$gnu/asm" "$sr.tmp/usr/include/asm"
		rm -rf "$sr.tmp/x"
		printf '%s' "$sums" >"$sr.tmp/.podos-sums"
		mv "$sr.tmp" "$sr"
	fi
	printf '%s\n' "$sr"
}

# ensure_libclang DIR: libclang of the pinned LLVM release in DIR/llvm/lib,
# for bindgen (ensure_tools unpacks only bin/ and lib/clang/).
ensure_libclang() {
	local t="$1" f
	ls "$t"/llvm/lib/libclang.so* >/dev/null 2>&1 && return 0
	log "libclang of LLVM $LLVM_VERSION" >&2
	f="$(fetch "$LLVM_URL" "$LLVM_SHA256")"
	tar -xJf "$f" -C "$t/llvm" --strip-components=1 --wildcards '*/lib/libclang.so*'
}

# ensure_compiler_rt DIR ARCH: a clang resource directory for the musl
# target of ARCH (amd64 or arm64) in DIR/clang-rt-ARCH, for -resource-dir
# with -rtlib=compiler-rt. It holds the headers of the pinned clang and, in
# lib/TRIPLE, libclang_rt.builtins.a, clang_rt.crtbegin.o and crtend.o.
# amd64 copies them from the LLVM release. The release has no compiler-rt
# for aarch64, so arm64 builds them from llvm-project at LLVM_COMMIT with
# the pinned clang and the musl sysroot (cmake and ninja on the host).
# Prints the path. The stamp holds the inputs.
ensure_compiler_rt() {
	local t="$1" arch="$2" rd triple major="${LLVM_VERSION%%.*}" sr stamp f s b
	case "$arch" in
	amd64) triple=x86_64-unknown-linux-musl ;;
	arm64) triple=aarch64-unknown-linux-musl ;;
	*) die "no compiler-rt for $arch" 64 ;;
	esac
	rd="$t/clang-rt-$arch"
	sr="$(ensure_musl_sysroot "$t" "$arch")"
	stamp="llvm $LLVM_SHA256 $LLVM_COMMIT musl $(cat "$sr/.podos-sums") recipe 1"
	if [ "$(cat "$rd/.podos-inputs" 2>/dev/null)" != "$stamp" ]; then
		rm -rf "$rd" "$rd.tmp" && mkdir -p "$rd.tmp/lib/$triple"
		ln -s "../llvm/lib/clang/$major/include" "$rd.tmp/include"
		if [ "$arch" = amd64 ]; then
			for f in libclang_rt.builtins.a clang_rt.crtbegin.o clang_rt.crtend.o; do
				cp "$t/llvm/lib/clang/$major/lib/x86_64-unknown-linux-gnu/$f" "$rd.tmp/lib/$triple/" ||
					die "no $f in the LLVM release"
			done
		else
			for f in cmake ninja; do
				command -v "$f" >/dev/null || die "compiler-rt for $arch needs cmake and ninja (apt-get install cmake ninja-build)"
			done
			s="$t/llvm-project-src"
			if [ "$(git -C "$s" rev-parse HEAD 2>/dev/null)" != "$LLVM_COMMIT" ]; then
				log "fetch compiler-rt of llvmorg-$LLVM_VERSION" >&2
				rm -rf "$s" && mkdir -p "$s"
				git -C "$s" init -q
				# Only the blobs of the sparse paths: the full tree is about 2 GB.
				partial_commit "$s" "$LLVM_REPO" "$LLVM_COMMIT" "refs/tags/llvmorg-$LLVM_VERSION"
				git -C "$s" sparse-checkout set --no-cone /cmake/ /llvm/cmake/ /third-party/siphash/ \
					/compiler-rt/cmake/ /compiler-rt/include/ /compiler-rt/lib/builtins/
				git -C "$s" -c advice.detachedHead=false checkout -q "$LLVM_COMMIT" || die "cannot check out llvmorg-$LLVM_VERSION"
			fi
			[ "$(git -C "$s" rev-parse HEAD)" = "$LLVM_COMMIT" ] || die "llvmorg-$LLVM_VERSION is not $LLVM_COMMIT" 2
			log "compiler-rt builtins and crt objects for $triple" >&2
			b="$rd.tmp/build"
			# No paths of this host in the objects: map the source and the
			# build directory to fixed names.
			f="-ffile-prefix-map=$s=/llvm-project -ffile-prefix-map=$b=/build"
			if ! cmake -G Ninja -S "$s/compiler-rt/lib/builtins" -B "$b" -DCMAKE_BUILD_TYPE=Release \
				-DCMAKE_SYSTEM_NAME=Linux -DCMAKE_SYSTEM_PROCESSOR=aarch64 \
				-DCMAKE_C_COMPILER="$t/llvm/bin/clang" -DCMAKE_CXX_COMPILER="$t/llvm/bin/clang++" \
				-DCMAKE_ASM_COMPILER="$t/llvm/bin/clang" -DCMAKE_C_COMPILER_TARGET="$triple" \
				-DCMAKE_CXX_COMPILER_TARGET="$triple" -DCMAKE_ASM_COMPILER_TARGET="$triple" \
				-DCMAKE_SYSROOT="$sr" -DCMAKE_AR="$t/llvm/bin/llvm-ar" -DCMAKE_RANLIB="$t/llvm/bin/llvm-ranlib" \
				-DCMAKE_NM="$t/llvm/bin/llvm-nm" -DCMAKE_C_FLAGS="$f" -DCMAKE_CXX_FLAGS="$f" -DCMAKE_ASM_FLAGS="$f" \
				-DLLVM_CMAKE_DIR="$s/llvm/cmake" -DCOMPILER_RT_DEFAULT_TARGET_ONLY=ON \
				-DLLVM_ENABLE_PER_TARGET_RUNTIME_DIR=ON -DCOMPILER_RT_BAREMETAL_BUILD=OFF \
				-DCOMPILER_RT_BUILD_CRT=ON -DCMAKE_INSTALL_PREFIX="$b/inst" >"$b.log" 2>&1 ||
				! ninja -C "$b" -j"${JOBS:-4}" install >>"$b.log" 2>&1; then
				die "the compiler-rt build failed (log: $b.log)"
			fi
			for f in libclang_rt.builtins.a clang_rt.crtbegin.o clang_rt.crtend.o; do
				cp "$b/inst/lib/$triple/$f" "$rd.tmp/lib/$triple/" || die "the compiler-rt build made no $f"
			done
			rm -rf "$b" "$b.log"
		fi
		printf '%s' "$stamp" >"$rd.tmp/.podos-inputs"
		mv "$rd.tmp" "$rd"
	fi
	printf '%s\n' "$rd"
}

# ensure_pahole DIR: pahole from PAHOLE_URL with the patches of
# kernels/patches/pahole/ in DIR/pahole/bin, built with the C compiler,
# cmake, libdw and libelf of the host. Prints the path of the binary. The
# stamp holds the sums of the tarball and of the patches.
ensure_pahole() {
	local t="$1" p="$1/pahole" b f sums
	sums="$PAHOLE_SHA256 $(cat "$kernels_dir"/patches/pahole/*.patch | sha256sum)"
	if [ "$(cat "$p/.podos-sums" 2>/dev/null)" != "$sums" ]; then
		for f in cmake make cc; do
			command -v "$f" >/dev/null || die "pahole needs $f (apt-get install cmake libdw-dev)"
		done
		log "pahole $PAHOLE_VERSION" >&2
		f="$(fetch "$PAHOLE_URL" "$PAHOLE_SHA256")"
		rm -rf "$p" "$p.tmp" && mkdir -p "$p.tmp/src" "$p.tmp/bin"
		tar -xJf "$f" -C "$p.tmp/src" --strip-components=1
		for f in "$kernels_dir"/patches/pahole/*.patch; do
			patch -d "$p.tmp/src" -p1 -F0 --forward --quiet <"$f" || die "patch does not apply: ${f##*/}"
		done
		b="$p.tmp/build"
		if ! cmake -S "$p.tmp/src" -B "$b" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
			-D__LIB=lib >"$p.tmp/build.log" 2>&1 ||
			! make -C "$b" -j"${JOBS:-4}" pahole >>"$p.tmp/build.log" 2>&1; then
			die "the pahole build failed (log: $p.tmp/build.log; it needs libdw-dev)"
		fi
		cp "$b/pahole" "$p.tmp/bin/pahole"
		rm -rf "$p.tmp/src" "$b"
		printf '%s' "$sums" >"$p.tmp/.podos-sums"
		mv "$p.tmp" "$p"
	fi
	printf '%s\n' "$p/bin/pahole"
}

# host_cc DIR ARCH: the static C compiler of ensure_host_sysroot for ARCH
# (amd64 or arm64), as one string.
host_cc() {
	local t="$1" triple
	case "$2" in
	amd64) triple=x86_64-unknown-linux-musl ;;
	arm64) triple=aarch64-unknown-linux-musl ;;
	*) die "no host compiler for $2" 64 ;;
	esac
	printf '%s\n' "$t/llvm/bin/clang --target=$triple --sysroot=$t/sysroot-host-$2 -resource-dir $t/clang-rt-$2 -rtlib=compiler-rt -unwindlib=none -fuse-ld=lld -static -Qunused-arguments"
}

# ensure_host_sysroot DIR ARCH: the musl sysroot plus static zlib and
# libelf (kernels/toolchain.env) in DIR/sysroot-host-ARCH, with pkg-config
# files in usr/lib/pkgconfig. It needs make. Prints the path. The stamp
# holds the inputs.
ensure_host_sysroot() {
	local t="$1" arch="$2" sr hs stamp cc cflags b f host
	sr="$(ensure_musl_sysroot "$t" "$arch")"
	ensure_compiler_rt "$t" "$arch" >/dev/null
	hs="$t/sysroot-host-$arch"
	stamp="musl $(cat "$sr/.podos-sums") zlib $ZLIB_SHA256 elfutils $ELFUTILS_SHA256 recipe 2"
	if [ "$(cat "$hs/.podos-inputs" 2>/dev/null)" != "$stamp" ]; then
		log "host sysroot $arch: zlib $ZLIB_VERSION, libelf $ELFUTILS_VERSION" >&2
		rm -rf "$hs" "$hs.tmp" && cp -a "$sr" "$hs.tmp" && rm -f "$hs.tmp/.podos-sums"
		b="$hs.tmp.build" && rm -rf "$b" && mkdir -p "$b/zlib" "$b/eu" "$b/eu-build"
		cc="$(host_cc "$t" "$arch")" && cc="${cc//sysroot-host-$arch/sysroot-host-$arch.tmp}"
		host="${cc#*--target=}" && host="${host%% *}"
		# The assert() calls of libelf hold __FILE__: map the build and
		# the tools directory to fixed names, so that objtool and
		# resolve_btfids do not hold a path of the build host.
		cflags="-O2 -ffile-prefix-map=$b=/build -ffile-prefix-map=$t=/podos/tools"
		f="$(fetch "$ZLIB_URL" "$ZLIB_SHA256")" && tar -xJf "$f" -C "$b/zlib" --strip-components=1
		(cd "$b/zlib" && CC="$cc" CFLAGS="$cflags" AR="$t/llvm/bin/llvm-ar" RANLIB="$t/llvm/bin/llvm-ranlib" \
			./configure --static --prefix=/usr && make -j"${JOBS:-4}" libz.a &&
			make install DESTDIR="$hs.tmp") >"$b/zlib.log" 2>&1 || die "the zlib build failed (log: $b/zlib.log)"
		f="$(fetch "$ELFUTILS_URL" "$ELFUTILS_SHA256")" && tar -xjf "$f" -C "$b/eu" --strip-components=1
		# Only libelf: it needs neither argp, fts nor obstack, which the
		# configure script checks for the programs of elfutils.
		(cd "$b/eu-build" && ac_cv_search_argp_parse="none required" ac_cv_search_fts_close="none required" \
			ac_cv_search__obstack_free="none required" "$b/eu/configure" --host="$host" CC="$cc" \
			CFLAGS="$cflags" AR="$t/llvm/bin/llvm-ar" RANLIB="$t/llvm/bin/llvm-ranlib" --disable-debuginfod \
			--disable-libdebuginfod --without-zstd --without-bzlib --without-lzma --disable-demangler \
			--disable-nls --disable-shared --prefix=/usr && make -C libelf -j"${JOBS:-4}" libelf.a &&
			make -C lib eu-search.o) >"$b/eu.log" 2>&1 || die "the libelf build failed (log: $b/eu.log)"
		"$t/llvm/bin/llvm-ar" rcs "$b/eu-build/libelf/libelf.a" "$b/eu-build/lib/eu-search.o"
		cp "$b/eu-build/libelf/libelf.a" "$hs.tmp/usr/lib/"
		cp "$b/eu/libelf/libelf.h" "$b/eu/libelf/gelf.h" "$b/eu/libelf/nlist.h" "$hs.tmp/usr/include/"
		mkdir -p "$hs.tmp/usr/include/elfutils" "$hs.tmp/usr/lib/pkgconfig"
		cp "$b/eu-build/version.h" "$hs.tmp/usr/include/elfutils/" 2>/dev/null || true
		printf 'prefix=/usr\nincludedir=${prefix}/include\nlibdir=${prefix}/lib\n\nName: libelf\nDescription: libelf of elfutils\nVersion: %s\nCflags: -I${includedir}\nLibs: -L${libdir} -lelf -lz\n' \
			"$ELFUTILS_VERSION" >"$hs.tmp/usr/lib/pkgconfig/libelf.pc"
		rm -rf "$b"
		printf '%s' "$stamp" >"$hs.tmp/.podos-inputs"
		mv "$hs.tmp" "$hs"
	fi
	printf '%s\n' "$hs"
}
