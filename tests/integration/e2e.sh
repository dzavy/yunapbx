#!/bin/sh
# End-to-end call tests (spec 11, "Phase 1 is done when"). Runs inside the
# integration container after run-in-container.sh has started the PBX.
# A second Asterisk ("peer", config in /etc/peer) plays the phones alice
# (201) and bob (202) and the SIP provider.
set -u
PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); echo "PASS e2e: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL e2e: $1"; [ -n "${2:-}" ] && echo "$2" | sed 's/^/    /'; }
pbx()  { asterisk -rx "$1" 2>&1 | grep -v 'seeding global EID'; }
peer() { asterisk -C /etc/peer/asterisk.conf -rx "$1" 2>&1 | grep -v 'seeding global EID'; }
pget() { peer "database get test $1" | sed -n 's/^Value: //p'; }
pset() { peer "database put test $1 $2" >/dev/null; }
reset() { peer 'database deltree test' >/dev/null; }

# wait_for TIMEOUT CMD...: retry CMD once a second. CMD is run again on every
# try, so anything that must be re-read belongs in a function, not in "$(...)".
wait_for() {
	t=$1; shift
	while [ "$t" -gt 0 ]; do
		"$@" >/dev/null 2>&1 && return 0
		t=$((t - 1)); sleep 1
	done
	return 1
}

has_status() { [ -n "$(pget status)" ]; }

# call FROM NUMBER [SECONDS]: originate a test call and wait for its result.
call() {
	peer "database del test status" >/dev/null
	peer "channel originate Local/$2@t-$1 application Wait ${3:-4}" >/dev/null
	wait_for 40 has_status
	pget status
}

# call_talk FROM NUMBER SECONDS: like call, but the caller sends a tone.
call_talk() {
	peer "database del test status" >/dev/null
	pset talk "$3"
	peer "channel originate Local/$2@t-$1 extension s@talk" >/dev/null
	wait_for 40 has_status
	pget status
}

# live EXPR: evaluate a ucode expression on the yunapbx-live snapshot s.
live() { ubus call yunapbx.live snapshot 2>/dev/null | ucode -l fs -e "let s = json(fs.stdin.read('all')); print($1);" 2>/dev/null; }
live_is() { [ "$(live "$1")" = "$2" ]; }
# live_expect NAME EXPR WANT: wait up to 5 s (at most 1 s of rate limit,
# plus the time the events take) for the dashboard to show it.
live_expect() {
	if wait_for 5 live_is "$2" "$3"; then pass "$1"; else fail "$1 (got '$(live "$2")', expected '$3')" "$(ubus call yunapbx.live snapshot 2>&1 | head -60; tail -5 /tmp/yunapbx-live.log)"; fi
}

expect() { # name got want [details]
	if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (got '$2', expected '$3')" "${4:-}"; fi
}

# --- PBX with the e2e configuration -------------------------------------------
cp /usr/local/share/yunapbx-test/e2e.uci /etc/config/yunapbx
mkdir -p /mnt/pbx
yunapbx-gen apply > /tmp/e2e-apply.json || { fail "apply e2e config" "$(cat /tmp/e2e-apply.json)"; exit 1; }

mkdir -p /var/run/peer /var/log/peer /var/lib/peer /var/spool/peer /var/cache/peer
asterisk -C /etc/peer/asterisk.conf
wait_for 30 sh -c "asterisk -C /etc/peer/asterisk.conf -rx 'core waitfullybooted' 2>/dev/null | grep -q booted"

registered() { pbx 'pjsip show contacts' | grep -q "Contact:  $1/sip:.*Avail"; }
if wait_for 30 registered 201 && wait_for 10 registered 202; then
	pass "phones registered"
else
	fail "phones registered" "$(pbx 'pjsip show contacts'; peer 'pjsip show registrations')"
fi
trunk_up() { pbx 'pjsip show registrations' | grep -q 'trunk-prov/.*Registered'; }
wait_for 30 trunk_up && pass "trunk registered" || fail "trunk registered" "$(pbx 'pjsip show registrations')"

# --- live status as LuCI sees it ----------------------------------------------
live=$(ucode -e "
import * as gen from 'yunapbx.apply';
import * as live from 'yunapbx.live';
let s = live.status('/usr/sbin/asterisk', gen.model());
print(s.phones.alice.registered, ' ', s.phones.bob.registered, ' ', s.trunks.prov.registration, '\n');
" 2>&1)
expect "live status parses real output" "$live" "true true Registered"

# --- dashboard (yunapbx-live over AMI) ----------------------------------------------
live_expect "dashboard: connected, phones idle" "s.connected + ' ' + s.phones.alice.state + ' ' + s.phones.bob.state" "true idle idle"
live_expect "dashboard: trunk registration" "s.trunks.prov.registration" Registered
live_expect "dashboard: phone address and software" "s.phones.alice.contacts[0].address + ' ' + (index(s.phones.alice.contacts[0].user_agent, 'Asterisk PBX') == 0)" "127.0.0.3:5070 true"
live_expect "dashboard: Asterisk version, start time, today's counters" "(s.pbx.version != null) + ' ' + (s.pbx.started > 0) + ' ' + (s.today?.date != null)" "true true true"
live_expect "dashboard: GSM modem shown (none plugged in)" "s.trunks.gsm.gsm.state + ' ' + s.trunks.gsm.capacity" "Not connected 1"
pset bob_mode ignore
peer "channel originate Local/202@t-alice application Wait 20" >/dev/null
live_expect "dashboard: alice rings bob" "join(',', map(s.calls, (c) => c.from.id + '>' + c.to.id + ':' + c.state)) + ' ' + s.phones.bob.state" "alice>bob:ringing ringing"
peer "channel request hangup all" >/dev/null
live_expect "dashboard: call gone after hangup" "length(s.calls)" 0
reset

# --- statistics (yunapbx-statistics) ------------------------------------------------
# What the package's uci-defaults sets up, run by collectd like
# luci_statistics does; a value every 2 seconds instead of every 30.
sh /etc/uci-defaults/93-yunapbx-statistics
uci set luci_statistics.collectd.Interval=2
uci set luci_statistics.collectd.Hostname=pbx
uci commit luci_statistics
mkdir -p /var/run/collectd
/usr/libexec/stat-genconfig > /tmp/collectd.conf
grep -q 'Exec "nobody:nogroup" "/usr/libexec/yunapbx/collectd-yunapbx"' /tmp/collectd.conf \
	&& pass "statistics: collectd runs the collector as nobody" || fail "statistics: collectd runs the collector as nobody" "$(cat /tmp/collectd.conf)"
collectd -C /tmp/collectd.conf -f > /tmp/collectd.log 2>&1 &
# rrd NAME: the last value collectd stored for yunapbx-NAME.
# rrdtool 1.0 has no lastupdate: a counter's last raw value is in info, a
# gauge's in the newest stored average.
rrd() {
	f=/tmp/rrd/pbx/yunapbx-$1.rrd
	case "$1" in
	*/derive-*) rrdtool info "$f" 2>/dev/null | sed -n 's/^ds\[value\]\.last_ds = "\([0-9]*\)"$/\1/p' ;;
	*) rrdtool fetch "$f" AVERAGE -s -10 2>/dev/null | awk '/^[0-9]+: +[0-9]/ { v = $2 } END { if (v != "") printf "%d\n", v + 0.5 }' ;;
	esac
}
rrd_is() { [ "$(rrd "$1")" = "$2" ]; }
rrd_expect() {
	if wait_for 15 rrd_is "$2" "$3"; then pass "$1"; else fail "$1 (got '$(rrd "$2")', expected '$3')" "$(tail -5 /tmp/collectd.log; find /tmp/rrd)"; fi
}
rrd_expect "statistics: registered phones (alice, bob, carol)" phones/gauge-online 3
rrd_expect "statistics: trunk registered" trunk-prov/gauge-registered 1
rrd_expect "statistics: no calls yet" calls/gauge-active 0

# --- internal call ------------------------------------------------------------------
reset
st=$(call alice 202)
expect "alice calls bob: answered" "$st" ANSWER
expect "alice calls bob: caller ID" "$(pget bob_cid)" 201

# --- SIP over TLS with SRTP (carol) -------------------------------------------------
tls_key=$(ls /var/etc/yunapbx/tls-*.key 2>/dev/null)
expect "TLS key copied, readable by Asterisk only" "$(ls -l $tls_key 2>/dev/null | awk '{print $1, $3, $4}')" "-rw-r----- root asterisk"
if wait_for 30 registered 203; then
	pass "carol registered over TLS"
else
	fail "carol registered over TLS" "$(pbx 'pjsip show transports'; pbx 'pjsip show contacts'; peer 'pjsip show registrations'; logread | tail -20)"
fi
reset
st=$(call alice 203)
expect "call to a TLS phone answered (SRTP)" "$st" ANSWER
expect "call to a TLS phone uses TLS" "$(pget carol_secure)" 1
# The PBX requires SDES on 203 (not optimistic): answered means SRTP.
reset
st=$(call carol 202)
expect "TLS phone calls bob" "$st" ANSWER

# Renewal by OpenWrt's acme package: new files at the same paths, then its
# hotplug event; our hook applies and the transport uses the new files.
cp /etc/yunapbx-test/tls/renewed.crt /etc/yunapbx-test/tls/pbx.crt
cp /etc/yunapbx-test/tls/renewed.key /etc/yunapbx-test/tls/pbx.key
up_before=$(pbx 'core show uptime seconds' | sed -n 's/^System uptime: //p')
ACTION=renewed hotplug-call acme
cp /var/run/yunapbx/last_apply.json /tmp/e2e-apply.json 2>/dev/null
logread | grep -q 'yunapbx: ACME certificate renewed: apply ok' && pass "ACME hotplug hook applies" \
	|| fail "ACME hotplug hook applies" "$(logread | grep yunapbx | tail -3)"
# Apply restarts Asterisk (no calls active): wait until it is back.
sleep 3
booted() { pbx 'core waitfullybooted' | grep -q 'fully booted'; }
restarted() { up=$(pbx 'core show uptime seconds' | sed -n 's/^System uptime: //p'); [ -n "$up" ] && [ "$up" -lt "$up_before" ]; }
if wait_for 60 booted && restarted; then
	pass "Asterisk restarted for the renewed certificate"
else
	fail "Asterisk restarted for the renewed certificate" "$(cat /tmp/e2e-apply.json; logread | tail -20)"
fi
# Restarted by exec, already without root: still user asterisk, group dialout.
ast_pid=$(cat /var/run/asterisk/asterisk.pid 2>/dev/null)
dialout=$(awk -F: '$1 == "dialout" {print $3}' /etc/group)
expect "Asterisk runs as asterisk after the restart" \
	"$(awk -v g="$dialout" '/^Uid:/ {u = $2} /^Groups:/ {for (i = 2; i <= NF; i++) if ($i == g) d = 1} END {print u, d + 0}' /proc/$ast_pid/status 2>/dev/null)" \
	"$(id -u asterisk) 1"
# yunapbx-live reconnects by itself after the restart.
if wait_for 15 live_is "s.connected" true; then pass "dashboard reconnects after an Asterisk restart"; else fail "dashboard reconnects after an Asterisk restart" "$(ubus call yunapbx.live snapshot; tail -5 /tmp/yunapbx-live.log)"; fi
new_key=$(ls /var/etc/yunapbx/tls-*.key 2>/dev/null)
if [ -n "$new_key" ] && [ "$new_key" != "$tls_key" ] && pbx 'pjsip show transport transport-tls' | grep -q "priv_key_file .*: $new_key"; then
	pass "renewed certificate used after apply"
else
	fail "renewed certificate used after apply" "$tls_key -> $new_key; $(cat /tmp/e2e-apply.json; pbx 'pjsip show transport transport-tls')"
fi
# The restart closed the TLS connections: phones register again.
wait_for 30 registered 203 || fail "TLS phone registers again after the renewal" "$(pbx 'pjsip show contacts'; peer 'pjsip show registrations')"
reset
st=$(call alice 203)
expect "TLS phone reachable after the renewal" "$st" ANSWER

# --- outbound through the trunk -----------------------------------------------------
reset
st=$(call alice 0601234567)
expect "outbound call answered" "$st" ANSWER
expect "outbound number rewritten by the route" "$(pget prov_exten)" 420601234567
expect "outbound caller ID from the CID map" "$(pget prov_cid)" 420222333301

reset
st=$(call bob 112)
expect "emergency number reaches the trunk" "$(pget prov_exten)" 112

# Capacity: the provider carries one call; a second one goes on to the
# route's next trunks (the GSM modems, missing here), not to the provider.
uci set yunapbx.prov.max_calls=1 && uci commit yunapbx && yunapbx-gen apply >/dev/null
reset
pset prov_hold 20
peer "channel originate Local/0601234567@t-alice application Wait 20" >/dev/null
live_expect "dashboard: trunk capacity in use" "s.trunks.prov.calls + '/' + s.trunks.prov.capacity + ' ' + s.trunks.prov.usage + '%'" "1/1 100%"
peer "database del test prov_exten" >/dev/null
st=$(call bob 0601234568)
if [ "$st" != ANSWER ] && [ -z "$(pget prov_exten)" ]; then pass "full trunk skipped"; else fail "full trunk skipped (status $st, provider got '$(pget prov_exten)')" "$(pbx 'group show channels')"; fi
peer "channel request hangup all" >/dev/null
uci delete yunapbx.prov.max_calls && uci commit yunapbx && yunapbx-gen apply >/dev/null
live_expect "dashboard: no capacity, no usage" "s.trunks.prov.capacity + ' ' + s.trunks.prov.usage" "null null"
reset

# --- inbound from the trunk ---------------------------------------------------------
reset
pset cid +420601234567
st=$(call prov 420222333202)
expect "inbound DID range reaches bob" "$st" ANSWER
expect "inbound caller ID normalised" "$(pget bob_cid)" 0601234567

reset
pset cid 0900123456
st=$(call prov 420222333202)
expect "caller rule blocks premium number" "$st" BUSY

reset
pset cid 0601234567
st=$(call prov 420222333999)
expect "unknown DID goes to the trunk destination (bob)" "$(pget bob_cid)" 0601234567

# --- call forwarding and DND --------------------------------------------------------
reset
call alice '*72202' >/dev/null
expect "forward stored in AstDB" "$(pbx 'database get YUNA/cfu 201' | sed -n 's/^Value: //p')" 202
live_expect "dashboard: forwarding shown" "s.phones.alice.forward?.always" 202
pset cid 0601234567
st=$(call prov 420222333201)
expect "call to alice forwarded to bob" "$(pget bob_cid)" 0601234567
call alice '*73' >/dev/null
pbx 'database show YUNA' | grep -q cfu && fail "forward cleared" || pass "forward cleared"

reset
call bob '*78' >/dev/null
live_expect "dashboard: do not disturb shown" "s.phones.bob.dnd" true
st=$(call alice 202)
expect "DND: caller gets busy" "$st" BUSY
call bob '*79' >/dev/null
reset
st=$(call alice 202)
expect "DND off: answered again" "$st" ANSWER

# --- voicemail ------------------------------------------------------------------
reset
pset alice_mode ignore
st=$(call_talk bob 201 15)
expect "unanswered call goes to voicemail" "$st" ANSWER
vm=/var/spool/asterisk/voicemail/default/201/INBOX
wait_for 20 test -f $vm/msg0000.txt && pass "voicemail message stored" || fail "voicemail message stored" "$(ls -lR /var/spool/asterisk/voicemail 2>&1; logread | grep -i voicemail | tail -20)"

# --- Phase 2: ring group, IVR, conference, parking, recording ---------------------
# The ring group skips members still in use: wait until the calls of the
# previous tests are torn down.
wait_for 10 live_is "s.phones.alice.state + ' ' + s.phones.bob.state" "idle idle"
reset
pset alice_mode ignore
pset cid 0601234567
st=$(call prov 420222333600)
expect "ring group: answered by a member" "$st" ANSWER
expect "ring group: rang alice" "$(pget alice_cid)" 0601234567
expect "ring group: bob answered" "$(pget bob_cid)" 0601234567

reset
pset dtmf 1
st=$(call alice-dtmf 700 6)
expect "IVR answered" "$st" ANSWER
expect "IVR key 1 goes to bob" "$(pget bob_cid)" 201

participants() { [ "$(pbx 'confbridge list room' | grep -c 'PJSIP/')" = "$1" ]; }
reset
peer "channel originate Local/800@t-alice application Wait 20" >/dev/null
peer "channel originate Local/800@t-bob application Wait 20" >/dev/null
if wait_for 20 participants 2; then pass "conference: two participants"; else fail "conference: two participants" "$(pbx 'confbridge list'; pbx 'confbridge list room')"; fi
live_expect "dashboard: conference with two participants" "s.conferences.room.members + ' ' + length(filter(s.calls, (c) => c.state == 'conference' && c.to.id == 'room'))" "2 2"
rrd_expect "statistics: conference participants" conferences/gauge-participants 2
rrd_expect "statistics: calls in progress" calls/gauge-active 2

peer "channel request hangup all" >/dev/null
wait_for 10 participants 0

parked() { pbx 'parking show default' | grep -q "Space *: *$1$"; }
reset
peer "channel originate Local/290@t-alice application Wait 30" >/dev/null
if wait_for 15 parked 291; then pass "parking: call parked in the first slot"; else fail "parking: call parked in the first slot" "$(pbx 'parking show default')"; fi
live_expect "dashboard: parked call" "join(',', map(s.parked, (p) => p.space + ':' + p.number))" "291:201"

st=$(call bob 291)
expect "parking: picked up from the slot" "$st" ANSWER
parked 291 && fail "parking: slot free again" "$(pbx 'parking show default')" || pass "parking: slot free again"
peer "channel request hangup all" >/dev/null

reset
rm -f /mnt/pbx/sounds/1.wav
st=$(call_talk alice '*551' 6)
expect "record sound by phone: answered" "$st" ANSWER
if wait_for 10 test -s /mnt/pbx/sounds/1.wav; then pass "record sound by phone: stored"; else fail "record sound by phone: stored" "$(ls -l /mnt/pbx/sounds 2>&1)"; fi

# --- call recording (yunapbx-recording) ------------------------------------------
# alice records her outgoing calls, bob the calls to him: alice calling bob
# is recorded once, not twice.
recs() { find /mnt/pbx/recordings -name '*-201-202-*.wav' 2>/dev/null | sort; }
before=$(recs)
reset
st=$(call_talk alice 202 4)
new_recs() { recs | grep -vxF "$before"; }
has_audio() { [ -n "$(new_recs)" ] && [ "$(wc -c < "$(new_recs | head -1)")" -gt 8000 ]; }
if [ "$st" = ANSWER ] && wait_for 10 has_audio; then pass "call recorded"; else fail "call recorded" "$(ls -l $(new_recs) 2>&1)"; fi
expect "call recorded once" "$(new_recs | wc -l)" 1
rec=$(ucode -e "
import { history } from 'yunapbx.cdr';
import * as media from 'yunapbx.media';
let r = filter(history({ limit: 20 }).rows, (x) => x.yuna_rec != '')[0];
let f = media.fetch(null, 'recording', r?.yuna_rec);
print(r?.dst, ' ', length(keys(media.existing_recordings(null, [ r?.yuna_rec ]))), ' ', f.path ?? f.error, '\n');
" 2>&1)
expect "recording linked from call history and playable" "$rec" "202 1 /tmp/yunapbx-download/recording.wav"

# --- GSM dongle (yunapbx-dongle) ------------------------------------------------------
# chan_dongle runs without a modem; the device shows as not connected.
expect "chan_dongle loaded" "$(pbx 'module show like chan_dongle' | grep -c 'chan_dongle.so')" 1
dlive=$(ucode -e "
import * as gen from 'yunapbx.apply';
import * as live from 'yunapbx.live';
let t = live.status('/usr/sbin/asterisk', gen.model()).trunks.gsm;
print(t.mode, ' ', t.device?.state, '\n');
" 2>&1)
expect "dongle state in live status" "$dlive" "dongle Not connec"

reset
st=$(call alice 777000111)
expect "route falls through from the missing modem to the next trunk" "$st/$(pget prov_exten)" "ANSWER/777000111"

# Incoming GSM calls: chan_dongle starts the call in tr-<trunk>-in at "s"
# (or the SIM's number); do the same through a test context.
gsm_in() { # trunk caller
	pbx "dialplan add extension $1,1,Set(CALLERID(num)=$2) into yuna-test replace" >/dev/null
	pbx "dialplan add extension $1,2,Goto(tr-$1-in,s,1) into yuna-test replace" >/dev/null
	pbx "channel originate Local/$1@yuna-test application Wait 3" >/dev/null
}
reset
gsm_in gsm +420601234567
wait_for 15 sh -c "asterisk -C /etc/peer/asterisk.conf -rx 'database get test bob_cid' 2>/dev/null | grep -q Value"
expect "GSM call reaches bob, caller ID normalised" "$(pget bob_cid)" 0601234567

reset
gsm_in gsmfwd +420777000444
wait_for 15 sh -c "asterisk -C /etc/peer/asterisk.conf -rx 'database get test prov_exten' 2>/dev/null | grep -q Value"
expect "GSM call forwarded out through the SIP trunk" "$(pget prov_exten)" 420601234567
# One line in the history, with the trunk it came in on and the one it left by.
# The row is written at hangup.
fwd_row() {
	ucode -e "
import { history } from 'yunapbx.cdr';
let r = filter(history({ limit: 50 }).rows, (x) => x.src == '0777000444')[0];
print(r ? join(' ', [ r.src, r.dst, r.yuna_dir, r.yuna_in_trunk, r.yuna_trunk ]) : '', '\n');
" 2>&1
}
i=0; while [ -z "$(fwd_row | tr -d ' \n')" ] && [ $i -lt 15 ]; do sleep 1; i=$((i + 1)); done
expect "forwarded GSM call in the history" "$(fwd_row)" "0777000444 0601234567 out gsmfwd prov"

# chan_dongle hands a received SMS to sms@tr-gsm-in with SMS_BASE64 set; do
# the same through a test context, as the asterisk user Asterisk runs as.
smstext='Ahoj, "světe" $(reboot); ok'
b64=$(ucode -e 'print(b64enc(ARGV[0]))' -- "$smstext")
pbx "dialplan add extension sms,1,Set(CALLERID(num)=+420777000333) into yuna-test" >/dev/null
pbx "dialplan add extension sms,2,Set(SMS_BASE64=$b64) into yuna-test" >/dev/null
pbx "dialplan add extension sms,3,Goto(tr-gsm-in,sms,1) into yuna-test" >/dev/null
pbx "channel originate Local/sms@yuna-test application Wait 1" >/dev/null
smslog=/mnt/pbx/sms/sms.log
wait_for 10 test -s $smslog
got=$(ucode -e "
import { log_read } from 'yunapbx.dongle';
let r = log_read('$smslog', 1)[0];
print(r?.trunk, '|', r?.dir, '|', r?.number, '|', r?.text);
" 2>&1)
expect "received SMS logged" "$got" "gsm|in|+420777000333|$smstext" "$(logread | tail -5)"
expect "SMS log private, owned by asterisk" "$(ls -l $smslog | awk '{print $1, $3}')" "-rw-r----- asterisk"

sent=$(ucode -e "
import * as gen from 'yunapbx.apply';
import { send } from 'yunapbx.dongle';
let r = send(gen.model(), null, 'sms', 'gsm', '+420777000222', 'Hi \"you\" there');
print(r.error ?? 'queued', '\n');
" 2>&1)
expect "sending SMS reaches chan_dongle" "$sent" "[gsm] Device disconnected"

# --- statistics: counted calls ------------------------------------------------------
live_expect "statistics: no calls left" "length(s.calls)" 0
counted() { [ "$(rrd "$1")" -gt 0 ] 2>/dev/null; }
for v in calls/derive-inbound calls/derive-outbound calls/derive-internal calls/derive-answered calls/derive-unanswered \
	trunk-prov/derive-inbound trunk-prov/derive-outbound ringgroup-sales/derive-completed; do
	if wait_for 5 counted "$v"; then pass "statistics: $v counted"; else fail "statistics: $v counted (got '$(rrd "$v")')" "$(live 's.totals'; tail -5 /tmp/collectd.log)"; fi
done
total=$(live 's.totals.inbound + s.totals.outbound + s.totals.internal')
answered=$(live 's.totals.answered + s.totals.unanswered')
expect "statistics: every counted call answered or not" "$answered" "$total"

# --- call history -------------------------------------------------------------------
hist=$(ucode -e "
import { history } from 'yunapbx.cdr';
let h = history({ direction: 'out' });
print(h.total > 0 ? h.rows[h.total - 1].yuna_trunk : 'none', ' ', filter(history({ direction: 'in' }).rows, (r) => r.yuna_trunk == 'prov')[0]?.yuna_did, '\n');
" 2>&1)
# The newest inbound call from the provider is the ring group test, to DID ...600.
expect "call history records trunk and DID" "$hist" "prov 420222333600"

asterisk -C /etc/peer/asterisk.conf -rx 'core stop now' >/dev/null 2>&1
echo
echo "e2e: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
