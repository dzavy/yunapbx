#!/bin/sh
# Build ucode (with uci + fs modules), libubox and libuci for host-side tests.
# Usage: tests/bootstrap-host.sh [prefix]   (default: .host)
# Requires: git, cmake, gcc, libjson-c-dev
set -eu
PREFIX=$(realpath -m "${1:-.host}")
SRC="$PREFIX/src"
mkdir -p "$SRC"

# Pinned revisions for reproducible builds.
LIBUBOX_REV=${LIBUBOX_REV:-859f7dc923ed3bc9c4f33f8acbd4487fcf1d0bf7}
UCI_REV=${UCI_REV:-74f6277aabffc943d026f406df57c22595134c42}
UCODE_REV=${UCODE_REV:-9c39f4cbcfe6b137b4c71e5e31df35f5e79219d5}

INC="-I$PREFIX/include"
LNK="-L$PREFIX/lib -Wl,-rpath,$PREFIX/lib"

fetch() { # name url rev
	[ -d "$SRC/$1/.git" ] || git clone -q "$2" "$SRC/$1"
	git -C "$SRC/$1" checkout -q "$3"
}

build() { # name [cmake args...]
	n=$1; shift
	cmake -S "$SRC/$n" -B "$SRC/$n/build" \
		-DCMAKE_INSTALL_PREFIX="$PREFIX" -DCMAKE_PREFIX_PATH="$PREFIX" \
		-DCMAKE_BUILD_TYPE=Release -DCMAKE_C_FLAGS="$INC" \
		-DCMAKE_EXE_LINKER_FLAGS="$LNK" -DCMAKE_SHARED_LINKER_FLAGS="$LNK" "$@"
	cmake --build "$SRC/$n/build" -j"$(nproc)"
	cmake --install "$SRC/$n/build"
}

fetch libubox https://github.com/openwrt/libubox "$LIBUBOX_REV"
build libubox -DBUILD_LUA=OFF -DBUILD_EXAMPLES=OFF

fetch uci https://github.com/openwrt/uci "$UCI_REV"
build uci -DBUILD_LUA=OFF

fetch ucode https://github.com/jow-/ucode "$UCODE_REV"
build ucode -DUCI_SUPPORT=ON -DFS_SUPPORT=ON -DMATH_SUPPORT=ON \
	-DUBUS_SUPPORT=OFF -DULOOP_SUPPORT=OFF -DRTNL_SUPPORT=OFF \
	-DNL80211_SUPPORT=OFF -DRESOLV_SUPPORT=OFF -DSTRUCT_SUPPORT=OFF \
	-DDEBUG_SUPPORT=OFF -DLOG_SUPPORT=OFF -DSOCKET_SUPPORT=OFF \
	-DZLIB_SUPPORT=OFF -DDIGEST_SUPPORT=OFF

echo "ucode installed: $PREFIX/bin/ucode"
