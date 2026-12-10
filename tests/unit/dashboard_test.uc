// yunapbx-live: AMI framing (ami.uc) and the dashboard snapshot
// (dashboard.uc), against AMI output captured from Asterisk 23 with the
// integration configuration while four calls were up: carol parked, a
// provider call waiting in ring group 600 (members ringing), alice in
// conference 800, bob talking to the provider.
// Also the call counters and collectd values of yunapbx-statistics.
'use strict';

import * as fs from 'fs';
import * as ami from 'yunapbx.ami';
import * as dashboard from 'yunapbx.dashboard';
import * as statistics from 'yunapbx.statistics';
import { model } from 'yunapbx.apply';
import { ok, is, done } from 'lib';

const ROOT = getenv('YUNAPBX_ROOT');
let raw = fs.readfile(`${ROOT}/tests/unit/fixtures/ami-busy.txt`);
raw = replace(raw, /\n/g, '\r\n');   // captured without the CRs

// --- framing ---
let all = ami.reader()(raw);
let read = ami.reader(), chunked = [];
for (let i = 0; i < length(raw); i += 7)
	push(chunked, ...read(substr(raw, i, 7)));
is(length(chunked), length(all), 'same messages when read in small pieces');
is(all[0].ActionID, 'login', 'banner dropped, login answer first');
ok(length(all) > 40, `${length(all)} messages`);

// The configuration the captures were made with.
let tmp = `/tmp/yunapbx-dash-${time()}`;
fs.mkdir(tmp);
fs.writefile(`${tmp}/yunapbx`, fs.readfile(`${ROOT}/tests/integration/e2e.uci`));
let m = model({ confdir: tmp, modules: 'recording,dongle' });
system(`rm -rf '${tmp}'`);
ok(m != null, 'integration configuration is valid');

// What yunapbx-live asks, answered from the captures: ami-busy.txt
// (calls up) and ami-extra.txt (contacts, AstDB, Asterisk status, the
// provider trunk's endpoint, the two GSM modems, not connected).
let extra = ami.reader()(replace(fs.readfile(`${ROOT}/tests/unit/fixtures/ami-extra.txt`), /\n/g, '\r\n'));
let lists = {}, complete = 0, qs = dashboard.queries(m);
is(map(qs, (q) => q[0]), [ 'channels', 'queues', 'rooms', 'parked', 'hints', 'registrations', 'contacts', 'db', 'core', 'settings',
	'endpoint:prov', 'dongles' ], 'queries: lists, Asterisk, each SIP trunk, the modems');
is(qs[7][2], { Family: 'YUNA' }, 'AstDB family of DND and forwarding');
for (let q in qs) {
	let c = ami.collector();
	for (let msg in [ ...all, ...extra ])
		if (msg.ActionID == `cap-${q[1]}` && c.add(msg))
			break;
	complete += c.done;
	lists[q[0]] = q[3] ? [ c.response ] : c.items;
}
is(complete, length(qs), 'every answer complete');
is(length(lists.channels), 11, 'channels listed');
is(lists.core[0].CoreStartupDate != null, true, 'single response kept');

let empty = ami.collector();
ok(empty.add({ Response: 'Error', ActionID: 'x', Message: 'No active conferences.' }) && !length(empty.items), 'error answer = empty list');

is(ami.action('Login', 'l', { Username: 'a\r\nAction: Originate' }),
	'Action: Login\r\nActionID: l\r\nUsername: a Action: Originate\r\n\r\n', 'no header injection');
is(ami.read_secret('[general]\nenabled = yes\n\n[yunapbx-live]\nsecret = abc123\nread = call\n'), 'abc123', 'secret from manager.conf');
is(ami.read_secret('[other]\nsecret = x\n'), null, 'only our user');

ok(dashboard.interesting({ Event: 'Newchannel' }), 'channel events refresh');
ok(!dashboard.interesting({ Event: 'CoreShowChannel', ActionID: 'q1' }), 'answers to our queries do not');
ok(!dashboard.interesting({ Event: 'VarSet' }), 'noise does not');

// --- snapshot ---

let s = dashboard.build(m, lists, 1796895600);
let calls = {};
for (let c in s.calls)
	calls[c.state] = c;
is(length(s.calls), 4, 'four calls (Local channels are not calls)');
is([ calls.parked.from.id, calls.parked.to.kind, calls.parked.to.number ], [ 'carol', 'parking', '294' ], 'carol parked in 294');
is([ calls.queue.from.kind, calls.queue.from.id, calls.queue.from.number, calls.queue.to.id, calls.queue.to.label ],
	[ 'trunk', 'prov', '0601234567', 'sales', 'Sales' ], 'provider call waiting in ring group Sales');
is([ calls.conference.from.id, calls.conference.to.id, calls.conference.to.number ], [ 'alice', 'room', '800' ], 'alice in conference 800');
is([ calls.talking.from.id, calls.talking.to.kind, calls.talking.to.id, calls.talking.to.number ],
	[ 'bob', 'trunk', 'prov', '420601234567' ], 'bob talking to the provider, number from Dial');
ok(calls.queue.duration >= 3, 'duration from HH:MM:SS');

is([ s.phones.alice.state, s.phones.bob.state, s.phones.carol.state ], [ 'inuse', 'inuse', 'inuse' ], 'phone states from hints');
is([ s.trunks.prov.registration, s.trunks.prov.calls, s.trunks.gsm.registration ], [ 'Registered', 2, null ], 'trunks');
let q = s.queues.sales;
is([ q.number, q.waiting, length(q.members), q.callers[0].number, q.callers[0].name ], [ '600', 1, 2, '0601234567', null ], 'ring group');
is(s.conferences.room.members, 1, 'conference members');
is([ length(s.parked), s.parked[0].space, s.parked[0].name ], [ 1, '294', 'Carol' ], 'parked calls');

// Phone details: registration, DND and forwarding (AstDB).
is(s.phones.alice.contacts, [ { address: '127.0.0.3:5070', user_agent: 'Asterisk PBX 23.1.0', status: 'reachable', rtt: 0.8, expires: 63 } ],
	'alice: address, phone software, round trip, registration time left');
is([ s.phones.bob.contacts[0].status, s.phones.bob.contacts[0].rtt, s.phones.bob.dnd, s.phones.bob.forward ], [ null, null, true, null ],
	'bob: not qualified, do not disturb');
is([ s.phones.alice.dnd, s.phones.alice.forward ], [ false, { always: '0601234567' } ], 'alice forwards all calls');
is(s.phones.carol.contacts[0].address, '127.0.0.3:5071', 'carol over TLS');

// Trunks: health of SIP trunks, the GSM modems, capacity.
is([ s.trunks.prov.status, s.trunks.prov.rtt, s.trunks.prov.capacity, s.trunks.prov.usage ], [ 'reachable', 1.3, null, null ],
	'provider reachable, no capacity set');
is([ s.trunks.gsm.capacity, s.trunks.gsm.usage, s.trunks.gsm.gsm.state, s.trunks.gsm.gsm.signal, s.trunks.gsm.gsm.rssi, s.trunks.gsm.gsm.operator ],
	[ 1, 0, 'Not connected', 0, null, null ], 'GSM modem not connected: no signal, no operator');
let prov = filter(m.trunk, (t) => t['.name'] == 'prov')[0];
prov.max_calls = 3;
let full = dashboard.build(m, lists, 0).trunks.prov;
is([ full.capacity, full.usage ], [ 3, 67 ], 'two calls of three: 67 %');
prov.max_calls = null;
let modem = { ...lists, dongles: [ {
	Event: 'DongleDeviceEntry', Device: 'gsm', State: 'Free', RSSI: '17, -79 dBm', ProviderName: 'T-Mobile CZ',
	Mode: 'WCDMA', Submode: 'HSDPA', GSMRegistrationStatus: 'Registered, home network', Voice: 'Yes', SMS: 'Yes',
	Manufacturer: 'huawei', Model: 'E1550', SubscriberNumber: 'Unknown',
} ] };
is(dashboard.build(m, modem, 0).trunks.gsm.gsm, {
	state: 'Free', registration: 'Registered, home network', operator: 'T-Mobile CZ', mode: 'WCDMA', submode: 'HSDPA',
	rssi: 17, dbm: -79, signal: 3, voice: true, sms: true, manufacturer: 'huawei', model: 'E1550', number: null,
}, 'GSM modem: operator, network, signal 17 = -79 dBm = 3 bars');
for (let r in [ [ '1, -111 dBm', 0 ], [ '9, -95 dBm', 1 ], [ '14, -85 dBm', 2 ], [ '31, >= -51 dBm', 4 ], [ '99, unknown', 0 ] ]) {
	modem.dongles[0].RSSI = r[0];
	is(dashboard.build(m, modem, 0).trunks.gsm.gsm.signal, r[1], `RSSI ${r[0]}: ${r[1]} bars`);
}

// Asterisk itself.
is([ s.pbx.version, s.pbx.processed, s.pbx.reloaded - s.pbx.started ], [ '23.1.0', 14, 24 ], 'version, calls handled, last reload');
is(localtime(s.pbx.started).hour, 9, 'start time is local time');

let idle = dashboard.build(m, {}, 1000);
is([ length(idle.calls), idle.phones.alice.state, length(idle.parked) ], [ 0, 'offline', 0 ], 'no data: nothing up, phones offline');

// Dialling out before the trunk channel exists: the trunk from Dial().
let dialling = dashboard.build(m, { channels: [ {
	Channel: 'PJSIP/201-00000001', Uniqueid: 'u1', Linkedid: 'u1', Application: 'Dial',
	ApplicationData: 'PJSIP/420601234567@trunk-prov,60', ChannelStateDesc: 'Up',
	CallerIDNum: '201', Duration: '00:00:01',
} ] }, 1000);
is([ dialling.calls[0].state, dialling.calls[0].to.kind, dialling.calls[0].to.id, dialling.calls[0].to.number ],
	[ 'ringing', 'trunk', 'prov', '420601234567' ], 'outbound call to a trunk while dialling');

// --- call counters (yunapbx-statistics) ---
let totals = {}, active = {};
dashboard.tally(totals, active, s.calls);
is([ length(keys(active)), totals ], [ 4, {} ], 'calls in progress are not counted yet');
dashboard.tally(totals, active, filter(s.calls, (c) => c.state != 'queue'));
is(totals, { inbound: 1, unanswered: 1, trunk: { prov: { inbound: 1, outbound: 0 } } },
	'provider call hung up in the ring group: inbound, not answered');
dashboard.tally(totals, active, dialling.calls);
is([ totals.outbound, totals.internal, totals.answered, totals.unanswered, totals.trunk.prov.outbound ],
	[ 1, 2, 1, 3, 1 ], 'bob (answered, outbound), carol and alice (internal) ended');
let talking = filter(s.calls, (c) => c.state == 'talking')[0];
dashboard.tally(totals, active, [ { ...dialling.calls[0], state: 'talking', to: talking.to } ]);
dashboard.tally(totals, active, []);
is([ totals.outbound, totals.answered, totals.trunk.prov.outbound, length(keys(active)) ],
	[ 2, 2, 2, 0 ], 'outbound call answered later, counted once');

// --- collectd values ---
s.totals = totals;
s.connected = true;   // set by yunapbx-live
let lines = statistics.putval('pbx', 30, s);
let val = {};
for (let l in lines) {
	let m = match(l, /^PUTVAL "pbx\/yunapbx-([^\/]+)\/([a-z]+-[^"]+)" interval=30 N:([0-9]+)$/);
	ok(m != null, `collectd line: ${l}`);
	if (m)
		val[`${m[1]}/${m[2]}`] = int(m[3]);
}
is([ val['calls/gauge-active'], val['calls/gauge-parked'], val['calls/derive-inbound'], val['calls/derive-outbound'],
     val['calls/derive-internal'], val['calls/derive-answered'], val['calls/derive-unanswered'] ],
	[ 4, 1, 1, 2, 2, 2, 3 ], 'calls');
is([ val['phones/gauge-online'], val['phones/gauge-busy'] ], [ 3, 3 ], 'phones');
is([ val['trunk-prov/gauge-calls'], val['trunk-prov/derive-inbound'], val['trunk-prov/derive-outbound'], val['trunk-prov/gauge-registered'] ],
	[ 2, 1, 2, 1 ], 'register-mode trunk');
ok(val['trunk-gsm/gauge-calls'] == 0 && !('trunk-gsm/gauge-registered' in val), 'dongle trunk: no registration');
is([ val['trunk-gsm/percent-usage'], 'trunk-gsm/gauge-rssi' in val, 'trunk-prov/percent-usage' in val ], [ 0, false, false ],
	'capacity in use of a GSM modem, no signal while not connected; no capacity, no usage');
modem.dongles[0].RSSI = '17, -79 dBm';
ok('PUTVAL "pbx/yunapbx-trunk-gsm/gauge-rssi" interval=30 N:-79' in statistics.putval('pbx', 30, { ...dashboard.build(m, modem, 0), connected: true }),
	'signal of a connected modem in dBm');
is([ val['ringgroup-sales/gauge-waiting'], 'ringgroup-sales/derive-completed' in val ], [ 1, true ], 'ring group');
is(val['conferences/gauge-participants'], 1, 'conferences');
is(statistics.putval('pbx', 30, { connected: false }), [], 'nothing while yunapbx-live is not connected');

done();
