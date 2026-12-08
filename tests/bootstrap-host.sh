#!/bin/sh
# Build ucode (with uci + fs modules), libubox and libuci for host-side tests.
# Usage: tests/bootstrap-host.sh [prefix]   (default: .host)
# Requires: git, cmake, gcc, libjson-c-dev
set -eu
PREFIX=$(realpath -m "${1:-.host}")
SRC="$PREFIX/src"
mkdir -p "$SRC"

# Pinned to the revisions shipped in OpenWrt 25.12, the supported release,
# so host tests run the same ucode as the routers.
# (package/utils/ucode, package/system/uci, package/libs/libubox Makefiles)
LIBUBOX_REV=${LIBUBOX_REV:-7dd127841e82eb1cfb61185da37dde7b9bd9ba6d}
UCI_REV=${UCI_REV:-66127cd76c5d0bd46d5a90302cc6110f53a4e2f8}
UCODE_REV=${UCODE_REV:-85922056ef7abeace3cca3ab28bc1ac2d88e31b1}

# ucode builds with -Werror; newer glibc (C23) returns const pointers from
# strchr() and friends, which this ucode revision assigns to char *.
INC="-I$PREFIX/include -Wno-discarded-qualifiers"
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
