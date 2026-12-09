// Phase 2 validation and rendering: ring groups, conferences, IVR, music on
// hold and parking.
'use strict';

import { validate } from 'yunapbx.validate';
import { render } from 'yunapbx.render';
import { ok, is, done, cfg, has } from 'lib';

const PHONE = { number: '201', name: 'Alice', secret: 'Xk9pQ2mZ7vLw', vm_pin: '4711' };

function phone(name, number) {
	return [ name, 'phone', { ...PHONE, number: number } ];
}

function rg(name, number, members, opts) {
	let o = { number: number, name: 'Group', member: members };
	for (let k, v in (opts ?? {}))
		o[k] = v;
	return [ name, 'ringgroup', o ];
}

let r;

// --- one number space -----------------------------------------------------------
r = validate(cfg(phone('alice', '201'), rg('sales', '201', [ 'alice' ])));
ok(has(r.errors, 'sales', 'number'), 'ring group number clashes with a phone');

r = validate(cfg(phone('alice', '201'), [ 'board', 'conference', { number: '201', name: 'Board' } ]));
ok(has(r.errors, 'board', 'number'), 'conference number clashes with a phone');

r = validate(cfg(phone('alice', '201'), [ 'main', 'ivr', { name: 'Main' } ]));
is(r.errors, [], 'IVR without a number');

r = validate(cfg(phone('alice', '71'), [ 'parking', 'parking', { enabled: '1' } ],
	[ 'settings', 'settings', { ext_min_len: '2' } ]));
ok(has(r.errors, 'alice', 'number'), 'phone number in the parking slots');

r = validate(cfg(phone('alice', '75'), [ 'settings', 'settings', { ext_min_len: '2' } ]));
is(r.errors, [], 'slot numbers are free while parking is off');

r = validate(cfg([ 'parking', 'parking', { enabled: '1', first: '71', last: '7' } ]));
ok(has(r.errors, 'parking', 'last'), 'parking range of unequal length');

r = validate(cfg([ 'parking', 'parking', { enabled: '1', number: '72' } ]));
ok(has(r.errors, 'parking', 'number'), 'parking number inside its own slots');

// --- ring groups and conferences ----------------------------------------------------
r = validate(cfg(phone('alice', '201'), rg('sales', '600', [ 'alice', 'ghost' ])));
ok(has(r.errors, 'sales', 'member'), 'unknown ring group member');

r = validate(cfg(phone('alice', '201'), rg('sales', '600', [ 'alice' ], { moh: 'jazz' })));
ok(has(r.errors, 'sales', 'moh'), 'unknown music on hold class');

r = validate(cfg(phone('alice', '201'), [ 'jazz', 'moh', {} ], rg('sales', '600', [ 'alice' ], { moh: 'jazz', dest_empty: 'ringgroup:sales' })));
is(r.errors, [], 'ring group with music on hold; may overflow to itself (it waits)');

r = validate(cfg(phone('alice', '201'), rg('sales', '600', [ 'alice' ], { dest_timeout: 'ivr:nope' })));
ok(has(r.errors, 'sales', 'dest_timeout'), 'ring group destination checked');

r = validate(cfg([ 'board', 'conference', { number: '800', name: 'Board', pin: '1234', admin_pin: '1234' } ]));
ok(has(r.errors, 'board', 'admin_pin'), 'admin PIN must differ from the PIN');

// --- IVR ------------------------------------------------------------------------------
r = validate(cfg([ 'main', 'ivr', { name: 'Main' } ], [ '@a', 'ivr_action', { ivr: 'main', type: 'play' } ]));
ok(has(r.errors, 'cfg01', 'sound'), 'play needs a sound');

r = validate(cfg([ 'main', 'ivr', { name: 'Main' } ], [ '@a', 'ivr_action', { ivr: 'other', type: 'hangup' } ]));
ok(has(r.errors, 'cfg01', 'ivr'), 'action of an unknown IVR');

r = validate(cfg([ 'main', 'ivr', { name: 'Main' } ], [ '@a', 'ivr_action', { ivr: 'main', type: 'say_digits', value: 'abc' } ]));
ok(has(r.errors, 'cfg01', 'value'), 'say_digits needs digits');

r = validate(cfg([ 'main', 'ivr', { name: 'Main' } ], [ '@a', 'ivr_action', { ivr: 'main', type: 'set_var', name: 'x', value: '${SHELL(id)}' } ]));
ok(has(r.errors, 'cfg01', 'value'), 'dialplan functions in IVR values rejected');

r = validate(cfg([ 'main', 'ivr', { name: 'Main' } ], [ '@a', 'ivr_action', { ivr: 'main', type: 'if', var: 'x', op: '<', value: 'abc', dest: 'hangup:busy' } ]));
ok(has(r.errors, 'cfg01', 'value'), 'numeric comparison needs a number');

r = validate(cfg([ 'main', 'ivr', { name: 'Main' } ],
	[ '@o', 'ivr_option', { ivr: 'main', key: '1', dest: 'hangup:busy' } ],
	[ '@p', 'ivr_option', { ivr: 'main', key: '1', dest: 'hangup:busy' } ]));
ok(has(r.errors, 'cfg02', 'key'), 'key used twice in one IVR');

r = validate(cfg([ 'main', 'ivr', { name: 'Main' } ], [ '@o', 'ivr_option', { ivr: 'main', key: '12', dest: 'hangup:busy' } ]));
ok(has(r.errors, 'cfg01', 'key'), 'option key is one character');

// Jumps that never wait for the caller must not loop.
r = validate(cfg([ 'a', 'ivr', { name: 'A' } ], [ 'b', 'ivr', { name: 'B' } ],
	[ '@1', 'ivr_action', { ivr: 'a', type: 'goto', dest: 'ivr:b' } ],
	[ '@2', 'ivr_action', { ivr: 'b', type: 'goto', dest: 'ivr:a' } ]));
ok(has(r.errors, 'a', null), 'IVR goto loop detected');

r = validate(cfg([ 'a', 'ivr', { name: 'A' } ], [ 'b', 'ivr', { name: 'B' } ],
	[ '@1', 'ivr_action', { ivr: 'a', type: 'goto', dest: 'ivr:b' } ],
	[ '@2', 'ivr_action', { ivr: 'b', type: 'wait', seconds: '2' } ],
	[ '@3', 'ivr_action', { ivr: 'b', type: 'goto', dest: 'ivr:a' } ]));
is(r.errors, [], 'IVR loop through a wait is fine (the caller is in control)');

r = validate(cfg([ 'a', 'ivr', { name: 'A' } ], [ 'ts', 'timeswitch', { timeframe: 'tf', dest_in: 'ivr:a', dest_out: 'ivr:a' } ],
	[ 'tf', 'timeframe', { interval: [ 'mon-fri 09:00-17:00' ] } ],
	[ '@1', 'ivr_action', { ivr: 'a', type: 'goto', dest: 'timeswitch:ts' } ]));
ok(has(r.errors, 'a', null) || has(r.errors, 'ts', null), 'IVR / time switch loop detected');

// --- rendering ------------------------------------------------------------------------
r = validate(cfg(phone('alice', '201'), [ 'off', 'phone', { ...PHONE, number: '202', enabled: '0' } ],
	rg('sales', '600', [ 'alice', 'off' ]),
	[ 'main', 'ivr', { name: 'Main', number: '700' } ],
	[ '@1', 'ivr_action', { ivr: 'main', type: 'set_var', name: 'lang', value: '${code}' } ],
	[ 'settings', 'settings', { storage: '/mnt/usb' } ]));
is(r.errors, [], 'rendering config is valid');
let f = render(r.model);
ok(index(f['queues.conf'], 'member => Local/201@yuna-rg-member/n,0,Alice,PJSIP/201') >= 0, 'enabled member rendered');
ok(index(f['queues.conf'], 'Local/202') < 0, 'disabled member left out');
ok(index(f['extensions.conf'], 'Set(YUNA_V_lang=${YUNA_V_code})') >= 0, 'IVR variables are namespaced');
ok(index(f['extensions.conf'], 'exten => 700,1,Goto(ivr-main,s,1)') >= 0, 'IVR number dialable');
ok(index(f['musiconhold.conf'], 'directory = /mnt/usb/moh/default') >= 0, 'music on hold on storage');
ok(index(f['extensions.conf'], 'Record(/mnt/usb/sounds/${YUNA_REC_N}.wav') >= 0, 'recordings on storage');
ok(index(f['res_parking.conf'], 'parkext') < 0, 'no parking lot while parking is off');
ok(index(f['extensions.conf'], 'include => yuna-park') < 0, 'no parking include while off');

done();
