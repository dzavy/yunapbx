#!/bin/sh
# Host-side test suite for the yunapbx generator.
#
# Usage: tests/run.sh [--update]
#   --update   rewrite golden files from the current generator output
#
# Needs ucode with the uci and fs modules: run tests/bootstrap-host.sh first
# (installs into .host/), or set UCODE and UCODE_LIB yourself.
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
HOST=${YUNAPBX_HOST:-$ROOT/.host}
UCODE=${UCODE:-$HOST/bin/ucode}
UCODE_LIB=${UCODE_LIB:-$HOST/lib/ucode}
GEN_UC="$ROOT/feed/yunapbx/src/yunapbx-gen.uc"
FAKE_AST="$ROOT/tests/fake-asterisk.sh"
export YUNAPBX_ROOT="$ROOT"
UPDATE=0
[ "${1:-}" = "--update" ] && UPDATE=1

if [ ! -x "$UCODE" ]; then
	echo "ucode not found at $UCODE - run tests/bootstrap-host.sh" >&2
	exit 2
fi

uc() {
	"$UCODE" -S -L "$ROOT/feed/yunapbx/src/ucode/*.uc" -L "$ROOT/tests/unit/*.uc" -L "$UCODE_LIB/*.so" "$@"
}

# Run yunapbx-gen the way /usr/sbin/yunapbx-gen does.
gen() {
	uc "$GEN_UC" -- "$@"
}

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); echo "PASS $1"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL $1"; }

# Print "section.option" for each error in a check/apply JSON result.
error_keys() {
	python3 -c '
import json, sys
r = json.load(sys.stdin)
keys = {"%s.%s" % (e.get("section") or "-", e.get("option") or "-") for e in r.get("errors", [])}
print("\n".join(sorted(keys)))'
}

json_field() { # file field
	python3 -c 'import json,sys; v=json.load(open(sys.argv[1])); print(json.dumps(v.get(sys.argv[2])) if not isinstance(v.get(sys.argv[2]), str) else v[sys.argv[2]])' "$1" "$2"
}

# --- 1. unit tests ---------------------------------------------------------
for t in "$ROOT"/tests/unit/*_test.uc; do
	if uc "$t" > "$TMP/unit.out" 2>&1; then
		pass "unit/$(basename "$t")"
	else
		fail "unit/$(basename "$t")"
		sed 's/^/    /' "$TMP/unit.out"
	fi
done

# The Asterisk files the generator writes must be the ones the package
# replaces with include stubs on install and restores on removal.
sorted_words() { tr ' ' '\n' | grep . | sort | tr '\n' ' '; }
rendered=$(grep -o "^	\[ '[a-z_]*\.conf'" "$ROOT/feed/yunapbx/src/ucode/yunapbx/render.uc" |
	sed "s/.*'\(.*\)'/\1/" | tr '\n' ' ' | sorted_words)
stubbed=$(sed -n 's/^MANAGED="\(.*\)"/\1/p' "$ROOT/feed/yunapbx/files/yunapbx.uci-defaults" | sorted_words)
restored=$(sed -n 's/^.*for f in \(.*\.conf\); do.*/\1/p' "$ROOT/feed/yunapbx/Makefile" | sorted_words)
if [ -n "$rendered" ] && [ "$rendered" = "$stubbed" ] && [ "$rendered" = "$restored" ]; then
	pass "managed-files-in-sync"
else
	fail "managed-files-in-sync"
	printf '    render.uc:     %s\n    uci-defaults:  %s\n    Makefile prerm: %s\n' "$rendered" "$stubbed" "$restored"
fi

# --- 2. golden files ---------------------------------------------------------
for case in "$ROOT"/tests/golden/*/; do
	name=$(basename "$case")
	out="$TMP/golden-$name"
	mods=$(cat "$case/modules" 2>/dev/null)
	root=""
	[ -d "$case/root" ] && root="$case/root"   # files the config refers to
	if ! gen render "$out" --config-dir "$case/config" --ifdump "$case/ifdump.json" --modules "$mods" --root "$root" > "$TMP/render.out" 2>&1; then
		fail "golden/$name (render failed)"
		sed 's/^/    /' "$TMP/render.out"
		continue
	fi
	if [ "$UPDATE" = 1 ]; then
		rm -rf "$case/expected" && cp -r "$out" "$case/expected"
		pass "golden/$name (updated)"
	elif diff -ru "$case/expected" "$out" > "$TMP/diff.out"; then
		pass "golden/$name"
	else
		fail "golden/$name"
		sed 's/^/    /' "$TMP/diff.out"
	fi
done

# --- 3. validation errors ----------------------------------------------------
for case in "$ROOT"/tests/errors/*/; do
	name=$(basename "$case")
	gen check --config-dir "$case/config" > "$TMP/check.json" 2> "$TMP/check.err"
	rc=$?
	error_keys < "$TMP/check.json" > "$TMP/keys.txt" 2>> "$TMP/check.err"
	if [ "$rc" = 1 ] && diff -u "$case/expected.txt" "$TMP/keys.txt" > "$TMP/diff.out"; then
		pass "errors/$name"
	else
		fail "errors/$name (exit $rc)"
		sed 's/^/    /' "$TMP/diff.out" "$TMP/check.err" 2>/dev/null
	fi
done

# --- 4. apply / reload / rollback / revert -----------------------------------
A="$TMP/apply"
mkdir -p "$A/config"
LIVE="$A/live"
STATE="$A/state"
export FAKE_AST_LOG="$A/asterisk.log"
apply() { # cmd [extra args]
	cmd=$1; shift
	gen "$cmd" --config-dir "$A/config" --live "$LIVE" --state-dir "$STATE" --asterisk "$FAKE_AST" \
		--ifdump "$A/ifdump.json" --root "$A/rootfs" "$@" > "$A/result.json" 2> "$A/stderr"
}
check_status() { # test-name expected-status
	got=$(json_field "$A/result.json" status 2>/dev/null)
	if [ "$got" = "$2" ]; then pass "apply/$1"; else fail "apply/$1 (status '$got', expected '$2')"; sed 's/^/    /' "$A/result.json" "$A/stderr"; fi
}

# use_case NAME: take config + interface dump from a golden case.
use_case() {
	cp "$ROOT/tests/golden/$1/config/"* "$A/config/"
	cp "$ROOT/tests/golden/$1/ifdump.json" "$A/ifdump.json"
}
use_case minimal

# 4a. first apply with Asterisk down: files activated, warning, no reload.
export FAKE_AST_DOWN=1
apply apply
unset FAKE_AST_DOWN
check_status first-apply-asterisk-down ok
# Same as "yunapbx-gen render" except for the generated AMI secret.
secret=$(sed -n 's/^secret = //p' "$LIVE/manager.conf")
if [ "${#secret}" = 32 ] && diff -r -I '^secret = ' "$ROOT/tests/golden/minimal/expected" "$LIVE" > /dev/null; then pass "apply/live-files-written"; else fail "apply/live-files-written"; diff -r "$ROOT/tests/golden/minimal/expected" "$LIVE" | sed 's/^/    /'; fi
if [ "$(stat -c %a "$LIVE/manager.conf")" = 640 ]; then pass "apply/ami-secret-not-world-readable"; else fail "apply/ami-secret-not-world-readable"; fi
if [ -f "$STATE/last_apply.json" ]; then pass "apply/report-written"; else fail "apply/report-written"; fi

# 4b. same config again: unchanged, nothing reloaded.
: > "$FAKE_AST_LOG"
apply apply
check_status unchanged unchanged
if ! grep -q reload "$FAKE_AST_LOG"; then pass "apply/unchanged-no-reload"; else fail "apply/unchanged-no-reload"; fi
[ "$(sed -n 's/^secret = //p' "$LIVE/manager.conf")" = "$secret" ] && pass "apply/ami-secret-kept" || fail "apply/ami-secret-kept"

# 4c. change network settings: only affected modules reloaded.
use_case nat
: > "$FAKE_AST_LOG"
apply apply
check_status changed ok
if grep -qx 'module reload res_pjsip.so' "$FAKE_AST_LOG" && grep -qx 'module reload res_rtp_asterisk.so' "$FAKE_AST_LOG" \
	&& ! grep -q 'dialplan reload' "$FAKE_AST_LOG"; then
	pass "apply/selective-reload"
else
	fail "apply/selective-reload"; sed 's/^/    /' "$FAKE_AST_LOG"
fi
if [ "$(cat "$LIVE.prev/pjsip.conf")" = "$(cat "$ROOT/tests/golden/minimal/expected/pjsip.conf")" ]; then pass "apply/previous-kept"; else fail "apply/previous-kept"; fi

# 4d. invalid config: rejected, live config untouched.
cp -r "$LIVE" "$A/live-before"
cp "$ROOT/tests/errors/invalid-values/config/yunapbx" "$A/config/yunapbx"
apply apply
check_status invalid-rejected error
if diff -r "$A/live-before" "$LIVE" > /dev/null; then pass "apply/invalid-leaves-live-untouched"; else fail "apply/invalid-leaves-live-untouched"; fi

# 4d2. config uci cannot parse: an error, never an empty PBX.
printf "config phone 'a'\n\toption number '201'\nconfig trunk 'a'\n\toption name 'x'\n" > "$A/config/yunapbx"
apply apply
check_status syntax-error-rejected error
if diff -r "$A/live-before" "$LIVE" > /dev/null && grep -q 'syntax error' "$A/result.json"; then pass "apply/syntax-error-leaves-live-untouched"; else fail "apply/syntax-error-leaves-live-untouched"; sed 's/^/    /' "$A/result.json"; fi

# 4e. reload failure: rolled back to the previous files.
use_case minimal
export FAKE_AST_FAIL=res_pjsip
apply apply
unset FAKE_AST_FAIL
check_status reload-failure error
if diff -r "$A/live-before" "$LIVE" > /dev/null; then pass "apply/rollback-on-reload-failure"; else fail "apply/rollback-on-reload-failure"; fi

# 4f. successful apply, then revert to the previous set.
apply apply
check_status apply-before-revert ok
apply revert
check_status revert ok
if diff -r "$A/live-before" "$LIVE" > /dev/null; then pass "apply/revert-restores-previous"; else fail "apply/revert-restores-previous"; fi

# 4g. --no-reload never touches Asterisk.
use_case minimal
: > "$FAKE_AST_LOG"
apply apply --no-reload
check_status no-reload ok
if [ ! -s "$FAKE_AST_LOG" ]; then pass "apply/no-reload-flag"; else fail "apply/no-reload-flag"; fi

# 4g2. without storage the call history directory is created anyway.
if [ -d "$A/rootfs/var/log/asterisk/cdr-custom" ]; then pass "apply/cdr-dir-without-storage"; else fail "apply/cdr-dir-without-storage"; fi

# 4h. storage: runtime directories become links into settings.storage, and
# files recorded before the storage was available are moved there.
R="$A/root"
mkdir -p "$R/mnt/usb" "$R/var/spool/asterisk/voicemail/default/201" "$R/var/lib/asterisk"
echo msg > "$R/var/spool/asterisk/voicemail/default/201/msg0000.txt"
echo db > "$R/var/lib/asterisk/astdb.sqlite3"
use_case minimal
sed -i "s|option storage ''|option storage '/mnt/usb/pbx'|" "$A/config/yunapbx"
mkdir -p "$R/mnt/usb/pbx"
apply apply --root "$R" --no-reload
# Music on hold and recorded sounds move to the storage too.
check_status storage ok
if [ "$(readlink "$R/var/spool/asterisk/voicemail")" = /mnt/usb/pbx/voicemail ] \
	&& [ "$(readlink "$R/var/lib/asterisk/astdb.sqlite3")" = /mnt/usb/pbx/db/astdb.sqlite3 ] \
	&& [ -d "$R/mnt/usb/pbx/cdr-custom" ] \
	&& [ -d "$R/mnt/usb/pbx/sounds" ] && [ -d "$R/mnt/usb/pbx/moh/default" ]; then
	pass "apply/storage-links"
else
	fail "apply/storage-links"; ls -lR "$R" | sed 's/^/    /'
fi
if [ -d "$R/mnt/usb/pbx/voicemail/default" ] && [ "$(cat "$R/mnt/usb/pbx/db/astdb.sqlite3")" = db ]; then pass "apply/storage-keeps-messages"; else fail "apply/storage-keeps-messages"; fi

# 4h2. database of an earlier version directly in the storage: moved into db/.
R="$A/root-legacy"
mkdir -p "$R/mnt/usb/pbx" "$R/var/lib/asterisk"
echo legacy > "$R/mnt/usb/pbx/astdb.sqlite3"
ln -s /mnt/usb/pbx/astdb.sqlite3 "$R/var/lib/asterisk/astdb.sqlite3"
apply apply --root "$R" --no-reload
if [ "$(cat "$R/mnt/usb/pbx/db/astdb.sqlite3" 2>/dev/null)" = legacy ] && [ "$(readlink "$R/var/lib/asterisk/astdb.sqlite3")" = /mnt/usb/pbx/db/astdb.sqlite3 ] && [ ! -e "$R/mnt/usb/pbx/astdb.sqlite3" ]; then
	pass "apply/storage-db-migrated"
else
	fail "apply/storage-db-migrated"; ls -lR "$R" | sed 's/^/    /'
fi
R="$A/root"

# 4i. storage directory missing (disk not mounted): warning, no links.
rm -rf "$R" && mkdir -p "$R"
apply apply --root "$R" --no-reload
if [ ! -e "$R/var/spool/asterisk/voicemail" ] && [ ! -e "$R/mnt/usb/pbx" ] && grep -q 'does not exist' "$A/result.json"; then
	pass "apply/storage-not-mounted"
else
	fail "apply/storage-not-mounted"; sed 's/^/    /' "$A/result.json"
fi

# 4j. sounds the dialplan plays but nobody uploaded: warning only.
R="$A/root-sounds"
rm -rf "$A/config" && mkdir -p "$A/config" "$R"
use_case pbx
apply apply --root "$R" --no-reload
mkdir -p "$R/etc/yunapbx/sounds" && : > "$R/etc/yunapbx/sounds/welcome.wav"
if grep -q 'Sound \\"welcome\\" has not been' "$A/result.json" && grep -q 'Sound \\"not_valid\\"' "$A/result.json"; then
	apply apply --root "$R" --no-reload
	if ! grep -q 'Sound \\"welcome\\"' "$A/result.json" && grep -q 'Sound \\"not_valid\\"' "$A/result.json" && ! grep -q 'vm-intro' "$A/result.json"; then
		pass "apply/missing-sounds-warned"
	else
		fail "apply/missing-sounds-warned (after upload)"; sed 's/^/    /' "$A/result.json"
	fi
else
	fail "apply/missing-sounds-warned"; sed 's/^/    /' "$A/result.json"
fi

# 4k. TLS: enabling only reloads; a renewed certificate (new content, same
# paths) also restarts Asterisk once no calls are active.
R="$A/root-tls"
rm -rf "$A/config" && mkdir -p "$A/config" "$R"
cp -r "$ROOT/tests/golden/tls/root/." "$R/"
use_case tls
: > "$FAKE_AST_LOG"
apply apply --root "$R"
check_status tls-enabled ok
if ls "$LIVE"/tls-*.key > /dev/null 2>&1 && ! grep -q 'core restart' "$FAKE_AST_LOG"; then pass "apply/tls-enable-reloads"; else fail "apply/tls-enable-reloads"; sed 's/^/    /' "$FAKE_AST_LOG"; fi
cp "$ROOT/tests/integration/tls/renewed.crt" "$R/etc/ssl/pbx.crt"
cp "$ROOT/tests/integration/tls/renewed.key" "$R/etc/ssl/pbx.key"
: > "$FAKE_AST_LOG"
apply apply --root "$R"
check_status tls-renewed ok
if grep -qx 'module reload res_pjsip.so' "$FAKE_AST_LOG" && grep -qx 'core restart when convenient' "$FAKE_AST_LOG" \
	&& [ "$(ls "$LIVE"/tls-*.crt | wc -l)" = 1 ] && grep -q 'restarts as soon as no calls' "$A/result.json"; then
	pass "apply/tls-renewal-restarts"
else
	fail "apply/tls-renewal-restarts"; sed 's/^/    /' "$FAKE_AST_LOG" "$A/result.json"
fi
rm -f "$R/etc/ssl/pbx.key"
apply apply --root "$R"
if grep -q 'Unable to read the TLS key' "$A/result.json" && ! ls "$LIVE"/tls-* > /dev/null 2>&1 && ! grep -q transport-tls "$LIVE/pjsip.conf"; then
	pass "apply/tls-key-missing-warns"
else
	fail "apply/tls-key-missing-warns"; sed 's/^/    /' "$A/result.json"
fi

echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
