#!/bin/sh
# Runs inside the integration container (see Dockerfile).
set -u
PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); echo "PASS $1"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && echo "$2" | sed 's/^/    /'; }
rx() { asterisk -rx "$1" 2>&1; }

# 1. Package install step: first-boot setup (no Asterisk running yet).
sh /etc/uci-defaults/90-yunapbx
if grep -q '^#tryinclude "/var/etc/yunapbx/pjsip.conf"' /etc/asterisk/pjsip.conf; then
	pass "uci-defaults installs include stubs"
else
	fail "uci-defaults installs include stubs" "$(cat /etc/asterisk/pjsip.conf)"
fi
[ -f /var/etc/yunapbx/pjsip.conf ] && pass "config generated at install" || fail "config generated at install" "$(yunapbx-gen report)"

# 2. Start Asterisk with the generated configuration. (On a router the
#    asterisk init script creates these directories; there is no procd here.)
mkdir -p /var/run/asterisk /var/log/asterisk /var/lib/asterisk /var/spool/asterisk
asterisk
i=0
until rx 'core waitfullybooted' | grep -q 'fully booted'; do
	i=$((i + 1))
	[ "$i" -gt 30 ] && break
	sleep 1
done
rx 'core show version' | grep -q '^Asterisk' && pass "asterisk running" || { fail "asterisk running"; tail -50 /var/log/asterisk/messages* 2>/dev/null; exit 1; }

out=$(rx 'pjsip show transports')
echo "$out" | grep -q '0.0.0.0:5060' && pass "pjsip transport on 5060" || fail "pjsip transport on 5060" "$out"

out=$(rx 'dialplan show yuna-reject')
echo "$out" | grep -q 'Hangup(21)' && pass "dialplan loaded" || fail "dialplan loaded" "$out"

out=$(rx 'manager show settings')
echo "$out" | grep -Eiq 'Manager \(AMI\): +No' && pass "AMI disabled" || fail "AMI disabled" "$out"

out=$(rx 'rtp show settings')
echo "$out" | grep -q '10000' && pass "rtp range applied" || fail "rtp range applied" "$out"

# 3. Change settings through UCI and apply: Asterisk picks them up.
uci set yunapbx.sip.rtp_start=12000
uci set yunapbx.sip.rtp_end=12100
uci commit yunapbx
yunapbx-gen apply > /tmp/apply.json
st=$?
out=$(rx 'rtp show settings')
if [ "$st" = 0 ] && echo "$out" | grep -q '12000'; then
	pass "apply reloads changed settings"
else
	fail "apply reloads changed settings" "$(cat /tmp/apply.json; echo "$out")"
fi

# 4. Invalid change is rejected and Asterisk keeps the previous config.
cp /var/etc/yunapbx/pjsip.conf /tmp/pjsip.before
uci set yunapbx.sip.external_address='bad;host'
uci commit yunapbx
if ! yunapbx-gen apply > /tmp/apply.json && cmp -s /tmp/pjsip.before /var/etc/yunapbx/pjsip.conf; then
	pass "invalid config rejected, live config untouched"
else
	fail "invalid config rejected, live config untouched" "$(cat /tmp/apply.json)"
fi
uci revert yunapbx 2>/dev/null
uci set yunapbx.sip.external_address=''
uci commit yunapbx

# 5. Revert restores the previous generated set.
yunapbx-gen revert > /tmp/revert.json
out=$(rx 'rtp show settings')
echo "$out" | grep -q '10000' && pass "revert restores previous config" || fail "revert restores previous config" "$(cat /tmp/revert.json; echo "$out")"

rx 'core stop now' >/dev/null
echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
