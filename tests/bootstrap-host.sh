#!/bin/sh
# Build ucode (with uci + fs modules), libubox and libuci for host-side tests.
# Usage: tests/bootstrap-host.sh [prefix]   (default: .host)
# Requires: git, cmake, gcc, libjson-c-dev
set -eu
PREFIX=$(realpath -m "${1:-.host}")
SRC="$PREFIX/src"
mkdir -p "$SRC"

# Pinned to the revisions shipped in OpenWrt 24.10, the oldest supported
# release, so host tests catch syntax the routers' ucode does not accept.
# (package/utils/ucode, package/system/uci, package/libs/libubox Makefiles)
LIBUBOX_REV=${LIBUBOX_REV:-49056d178f42da98048a5d4c23f83a6f6bc6dd80}
UCI_REV=${UCI_REV:-16ff0badbde7e17ec3bd1f827ffe45922956cf86}
UCODE_REV=${UCODE_REV:-3f64c8089bf3ea4847c96b91df09fbfcaec19e1d}

INC="-I$PREFIX/include"
LNK="-L$PREFIX/lib -Wl,-rpath,$PREFIX/lib"

fetch() { # name url rev
	[ -d "$SRC/$1/.git" ] || git clone -q "$2" "$SRC/$1"
	git -C "$SRC/$1" cat-file -e "$3^{commit}" 2>/dev/null || git -C "$SRC/$1" fetch -q origin "$3"
	git -C "$SRC/$1" checkout -q "$3"
}

build() { # name [cmake args...]
	n=$1; shift
	cmake -S "$SRC/$n" -B "$SRC/$n/build" \
		-DCMAKE_INSTALL_PREFIX="$PREFIX" -DCMAKE_PREFIX_PATH="$PREFIX" \
		-DCMAKE_BUILD_TYPE=Release -DCMAKE_C_FLAGS="$INC" \
		-DCMAKE_EXE_LINKER_FLAGS="$LNK" -DCMAKE_SHARED_LINKER_FLAGS="$LNK" \
		-DCMAKE_MODULE_LINKER_FLAGS="$LNK" -DCMAKE_INSTALL_RPATH="$PREFIX/lib" "$@"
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
