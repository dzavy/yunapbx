// yunapbx-live: AMI framing (ami.uc) and the dashboard snapshot
// (dashboard.uc), against AMI output captured from Asterisk 23 with the
// integration configuration while four calls were up: carol parked, a
// provider call waiting in ring group 600 (members ringing), alice in
// conference 800, bob talking to the provider.
'use strict';

import * as fs from 'fs';
import * as ami from 'yunapbx.ami';
import * as dashboard from 'yunapbx.dashboard';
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

let lists = {}, complete = 0;
for (let q in dashboard.QUERIES) {
	let c = ami.collector();
	for (let msg in all)
		if (msg.ActionID == `cap-${q[1]}` && c.add(msg))
			break;
	complete += c.done;
	lists[q[0]] = c.items;
}
is(complete, length(dashboard.QUERIES), 'every list complete');
is(length(lists.channels), 11, 'channels listed');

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
let tmp = `/tmp/yunapbx-dash-${time()}`;
fs.mkdir(tmp);
fs.writefile(`${tmp}/yunapbx`, fs.readfile(`${ROOT}/tests/integration/e2e.uci`));
let m = model({ confdir: tmp, modules: 'recording,dongle' });
system(`rm -rf '${tmp}'`);
ok(m != null, 'integration configuration is valid');

let s = dashboard.build(m, lists, 1000);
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

let idle = dashboard.build(m, {}, 1000);
is([ length(idle.calls), idle.phones.alice.state, length(idle.parked) ], [ 0, 'offline', 0 ], 'no data: nothing up, phones offline');

done();
