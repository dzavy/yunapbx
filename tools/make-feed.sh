#!/bin/sh
# Build an apk package feed (OpenWrt 25.12+) from built packages.
#
# Usage: tools/make-feed.sh APK_DIR OUT_DIR [PRIVATE_KEY]
#
# Copies the .apk files from APK_DIR into OUT_DIR, writes the repository index
# OUT_DIR/packages.adb plus OUT_DIR/index.json (the package versions, in the
# format OpenWrt's feeds publish for owut and the ASU server) and, with
# PRIVATE_KEY (an ECDSA P-256 key in PEM
# format), signs the index and writes the matching public key to
# OUT_DIR/yunapbx.pem. Routers install that key into /etc/apk/keys/.
#
# Needs apk-tools 3 with mkndx (OpenWrt's own apk lacks it); without a local
# one, it runs in an alpine:edge container.
set -eu

[ $# -ge 2 ] || {
	echo "usage: $0 APK_DIR OUT_DIR [PRIVATE_KEY]" >&2; exit 2
}
apks=$(realpath "$1")
out=$(realpath -m "$2")
key=${3:+$(realpath "$3")}

set -- "$apks"/*.apk
[ -f "$1" ] || {
	echo "no .apk files in $apks" >&2; exit 1
}

mkdir -p "$out"
rm -f "$out"/*.apk "$out/packages.adb" "$out/index.json" "$out/yunapbx.pem"
cp "$@" "$out/"

if [ -n "$key" ]; then
	openssl ec -in "$key" -pubout -out "$out/yunapbx.pem" 2> /dev/null
	sign="--sign-key /key.pem"
	mount_key="-v $key:/key.pem:ro"
else
	echo "warning: no private key, the index is not signed" >&2
	sign=""
	mount_key=""
fi

# The packages themselves are not signed (the index holds their hashes), so
# reading them needs --allow-untrusted.
if apk mkndx --help > /dev/null 2>&1; then
	cd "$out"
	apk mkndx --allow-untrusted ${key:+--sign-key "$key"} --output packages.adb ./*.apk
	apk adbdump --format json packages.adb > index.adb.json
else
	# shellcheck disable=SC2086
	docker run --rm -v "$out:/feed" $mount_key -w /feed alpine:edge \
		sh -c "apk mkndx --allow-untrusted $sign --output packages.adb ./*.apk &&
			apk adbdump --format json packages.adb > index.adb.json"
fi

# index.json as scripts/make-index-json.py writes it for OpenWrt's own feeds:
# owut reads it in place of packages.adb to learn the feed's versions.
python3 - "$out/index.adb.json" "$out/index.json" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
	pkgs = json.load(f)["packages"]
index = {
	"version": 2,
	"architecture": "all",
	"packages": {p["name"]: p["version"] for p in pkgs},
}
with open(sys.argv[2], "w") as f:
	json.dump(index, f, indent=2)
	f.write("\n")
PY
rm -f "$out/index.adb.json"
ls -l "$out"
