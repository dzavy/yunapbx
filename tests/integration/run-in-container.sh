#!/bin/sh
# Runs inside the integration container (see Dockerfile).
set -u
PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); echo "PASS $1"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL $1"; [ -n "${2:-}" ] && echo "$2" | sed 's/^/    /'; }
rx() { asterisk -rx "$1" 2>&1; }

# The container has no network: let Asterisk's own-address lookups (host
# name, A.ROOT-SERVERS.NET) fail fast instead of waiting for DNS timeouts.
echo "127.0.0.1 $(cat /proc/sys/kernel/hostname) A.ROOT-SERVERS.NET" >> /etc/hosts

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
#    Like the init script, run it as the asterisk user.
#    Asterisk logs to the system log: start ubusd and logd as procd would.
for d in /var/run/asterisk /var/log/asterisk /var/lib/asterisk /var/spool/asterisk; do
	mkdir -p $d && chown asterisk:asterisk $d
done
mkdir -p /var/run
ubusd &
sleep 1
logd -S 256 2>/dev/null &
sleep 1
asterisk -U asterisk
i=0
until rx 'core waitfullybooted' | grep -q 'fully booted'; do
	i=$((i + 1))
	[ "$i" -gt 30 ] && break
	sleep 1
done
rx 'core show version' | grep -q '^Asterisk' && pass "asterisk running" || { fail "asterisk running"; logread | tail -50; exit 1; }
# What procd runs as an instance of /etc/init.d/yunapbx.
/usr/libexec/yunapbx/yunapbx-live 2> /tmp/yunapbx-live.log &

out=$(rx 'pjsip show transports')
echo "$out" | grep -q '0.0.0.0:5060' && pass "pjsip transport on 5060" || fail "pjsip transport on 5060" "$out"

out=$(rx 'dialplan show yuna-reject')
echo "$out" | grep -q 'Hangup(21)' && pass "dialplan loaded" || fail "dialplan loaded" "$out"

out=$(rx 'manager show settings')
users=$(rx 'manager show users' | grep -E '^ *[a-z0-9_][a-z0-9_-]* *$' | grep -vx ' *username *' | tr -d ' ')
echo "$out" | grep -Eq 'TCP Bindaddress: +127\.0\.0\.1:5038' && [ "$users" = yunapbx-live ] \
	&& pass "AMI only on localhost, only the yunapbx-live user" || fail "AMI only on localhost, only the yunapbx-live user" "$out; users: $users"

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

# 6. Full Phase 1 configuration (tests/golden/pbx): Asterisk accepts it.
cp /usr/local/share/yunapbx-test/pbx.uci /etc/config/yunapbx
yunapbx-gen apply > /tmp/apply.json
st=$?
if [ "$st" = 0 ] && grep -q '"status": "ok"' /tmp/apply.json && ! grep -q '"ok": false' /tmp/apply.json; then
	pass "phase 1 config applied and reloaded"
else
	fail "phase 1 config applied and reloaded" "$(cat /tmp/apply.json)"
fi

out=$(rx 'pjsip show endpoints')
missing=""
for e in 201 202 2000 trunk-prov trunk-backup; do
	echo "$out" | grep -q "Endpoint:  $e[ /]" || missing="$missing $e"
done
echo "$out" | grep -q "Endpoint:  299[ /]" && missing="$missing (disabled phone 299 present)"
[ -z "$missing" ] && pass "pjsip endpoints" || fail "pjsip endpoints:$missing" "$out"

out=$(rx 'pjsip show registrations')
echo "$out" | grep -q 'trunk-prov/sip:sip.example.com' && pass "trunk registration" || fail "trunk registration" "$out"

out=$(rx 'voicemail show users')
echo "$out" | grep -q '201 ' && echo "$out" | grep -q '2000 ' && pass "voicemail boxes" || fail "voicemail boxes" "$out"

out=$(rx 'dialplan show 201@ph-alice')
echo "$out" | grep -q 'yuna-ring' && pass "phone context reaches internal numbers" || fail "phone context reaches internal numbers" "$out"

out=$(rx 'dialplan show 00441234567@ph-bob')
echo "$out" | grep -q 'route-intl-dial' && fail "route permissions (bob must not dial international)" "$out" || pass "route permissions"

# Every dialplan application and function used must be installed.
# ("core show application X" prints "Command ... failed." when X is missing.)
conf=/var/etc/yunapbx/extensions.conf
apps=$(grep -oE '(,|\?)[A-Z][A-Za-z]+\(' "$conf" | tr -d ',?(' | sort -u)
funcs=$( (grep -ohE '\$\{[A-Z_]+\(' "$conf" /var/etc/yunapbx/cdr_custom.conf; grep -oE 'Set\([A-Z_]+\(' "$conf" | sed 's/^Set//') \
	| tr -d '${(' | sort -u)
[ -n "$apps" ] && [ -n "$funcs" ] || fail "no applications/functions found in $conf"
missing=""
for a in $apps; do
	rx "core show application $a" | grep -qi 'Info about application' || missing="$missing $a"
done
for f in $funcs; do
	rx "core show function $f" | grep -qi 'Info about function' || missing="$missing $f()"
done
[ -z "$missing" ] && pass "dialplan applications and functions available" || fail "missing applications/functions:$missing"

# The bundled prompts are GSM files: the format and a translator must be loaded,
# or greetings and feature-code prompts play nothing.
out=$(rx 'core show file formats')
echo "$out" | grep -qw gsm && rx 'core show translation paths gsm' | grep -q 'gsm:8000.*->.*ulaw' \
	&& pass "GSM prompts playable" || fail "GSM prompts playable" "$out"

out=$(rx 'dialplan show')
echo "$out" | grep -qi 'warning\|error' && fail "dialplan warnings" "$out" || pass "dialplan loads cleanly"

# Asterisk's notices reach the system log and Diagnostics; no log file in RAM.
# (Calling a missing extension logs a NOTICE naming it.)
rx "channel originate Local/yunapbx-syslog-test@yuna-reject application Wait 1" >/dev/null
has_notice() { logread | grep -q 'yunapbx-syslog-test'; }
i=0; until has_notice || [ $i -ge 10 ]; do sleep 1; i=$((i + 1)); done
out=$(ucode -e "import { log_tail } from 'yunapbx.diag'; print(log_tail(null, 'messages', 50).text);" 2>&1)
if echo "$out" | grep -q 'yunapbx-syslog-test' && [ ! -e /var/log/asterisk/messages.log ]; then
	pass "Asterisk logs to syslog, shown in Diagnostics"
else
	fail "Asterisk logs to syslog, shown in Diagnostics" "$(logread | tail -5; echo "--"; echo "$out"; ls /var/log/asterisk)"
fi

ls -l /var/etc/yunapbx/ > /tmp/perms
grep -q -- '-rw-r----- .* root .*asterisk .* pjsip.conf' /tmp/perms && grep -q -- '-rw------- .* asterisk .*asterisk .* msmtprc' /tmp/perms \
	&& pass "secret files not world-readable" || fail "secret files not world-readable" "$(cat /tmp/perms)"

# 7. End-to-end calls against a second Asterisk (phones + provider).
sh /usr/local/bin/e2e
E2E=$?

rx 'core stop now' >/dev/null
echo
echo "$PASS passed, $FAIL failed"
[ "$FAIL" = 0 ] && [ "$E2E" = 0 ]
