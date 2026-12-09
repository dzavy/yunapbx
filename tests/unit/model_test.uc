// Phase 1 validation: collections, references and cross-section checks.
'use strict';

import { validate } from 'yunapbx.validate';
import { ok, is, done, cfg, has } from 'lib';

const PHONE = { number: '201', name: 'Alice', secret: 'Xk9pQ2mZ7vLw', vm_pin: '4711' };

function phone(name, opts) {
	let o = { ...PHONE };
	for (let k, v in (opts ?? {}))
		o[k] = v;
	return [ name, 'phone', o ];
}

let r;

// --- collections ------------------------------------------------------------
r = validate(cfg(
	phone('alice'),
	phone('bob', { number: '202', name: 'Bob', codec: [ 'alaw' ], voicemail: '0', vm_pin: '' })
));
is(r.errors, [], 'two valid phones');
is(map(r.model.phone, (p) => p['.name']), [ 'alice', 'bob' ], 'phones kept in config order');
is(r.model.phone[0].codec, [ 'g722', 'alaw', 'ulaw' ], 'list default applied');
is(r.model.phone[1].codec, [ 'alaw' ], 'list value kept');
is(r.model.phone[0].ring_timeout, 25, 'int default');
is(r.model.phone[1].voicemail, false, 'bool converted');

r = validate(cfg([ '@x', 'phone', PHONE ]));
ok(has(r.errors, 'cfg00', null), 'anonymous phone rejected');

r = validate(cfg([ 'alice', 'phone', { number: '201' } ]));
ok(has(r.errors, 'alice', 'name') && has(r.errors, 'alice', 'secret'), 'required options');

r = validate(cfg(phone('alice', { secret: 'short' })));
ok(has(r.errors, 'alice', 'secret'), 'short secret rejected');
ok(!has(r.errors, 'alice', 'name'), 'bad value is not also reported as missing');

r = validate(cfg(phone('alice', { name: 'Alice "x"' })));
ok(has(r.errors, 'alice', 'name'), 'quote in display name rejected');

r = validate(cfg(phone('alice', { name: 'Zoë Müller' })));
is(r.errors, [], 'UTF-8 display name accepted');

// --- phone semantics ----------------------------------------------------------
r = validate(cfg(phone('alice'), phone('bob')));
ok(has(r.errors, 'bob', 'number'), 'duplicate number rejected');

r = validate(cfg(phone('alice', { number: '20' })));
ok(has(r.errors, 'alice', 'number'), 'number shorter than ext_min_len rejected');

r = validate(cfg(phone('alice', { secret: 'alice' + 'alicealice' }), [ 'x', 'route', {} ]));
ok(!has(r.errors, 'alice', 'secret'), 'secret containing the name is fine');

r = validate(cfg(phone('alice', { vm_pin: '' })));
ok(has(r.errors, 'alice', 'vm_pin'), 'voicemail needs a PIN');

r = validate(cfg(phone('alice', { route: [ 'nowhere' ] })));
ok(has(r.errors, 'alice', 'route'), 'unknown route rejected');

r = validate(cfg(phone('alice', { number: '112' }), [ '@e', 'emergency', { number: '112' } ]));
ok(has(r.errors, 'alice', 'number'), 'phone number clashing with emergency number');

// --- trunks and routes ----------------------------------------------------------
r = validate(cfg([ 'prov', 'trunk', { name: 'Provider', host: 'sip.example.com' } ]));
ok(has(r.errors, 'prov', 'username') && has(r.errors, 'prov', 'secret'), 'register mode needs credentials');

r = validate(cfg([ 'prov', 'trunk', { name: 'Provider', host: '192.0.2.1', mode: 'ip', inbound: 'dest' } ]));
ok(has(r.errors, 'prov', 'inbound_dest'), 'inbound dest mode needs a destination');

r = validate(cfg([ 'nat', 'route', { name: 'N', prefix: '0', min_len: '9', max_len: '25', trunk: [ 'x' ] } ]));
ok(has(r.errors, 'nat', 'max_len'), 'max_len range check');

r = validate(cfg([ 'nat', 'route', { name: 'N', prefix: '0', min_len: '9', max_len: '10', trunk: [ 'x' ] } ]));
ok(has(r.errors, 'nat', 'trunk'), 'unknown trunk rejected');

r = validate(cfg([ '@c', 'cid_map', { first: '200', last: '1999' } ]));
ok(has(r.errors, 'cfg00', 'last'), 'cid_map range must have equal length');

// --- inbound ----------------------------------------------------------------------
r = validate(cfg(phone('alice'), [ '@d', 'did', { did: '442071234567', dest: 'phone:bob' } ]));
ok(has(r.errors, 'cfg01', 'dest'), 'destination to a missing phone');

r = validate(cfg(phone('alice'), [ '@d', 'did', { did: '442071234567', dest: 'ivr:main' } ]));
ok(has(r.errors, 'cfg01', 'dest'), 'later-phase destination rejected');

r = validate(cfg(phone('alice'), [ '@d', 'did', { did: '442071234567', dest: 'voicemail:alice:busy' } ]));
is(r.errors, [], 'voicemail destination with greeting');

r = validate(cfg([ '@d', 'did', { did: '4420712340', did_end: '442071239' } ]));
ok(has(r.errors, 'cfg00', 'did_end'), 'DID range of unequal length');

r = validate(cfg(
	[ 'tf', 'timeframe', { interval: [ 'mon-fri 09:00-17:00' ] } ],
	[ 'a', 'timeswitch', { timeframe: 'tf', dest_in: 'timeswitch:b', dest_out: 'hangup:busy' } ],
	[ 'b', 'timeswitch', { timeframe: 'tf', dest_in: 'hangup:busy', dest_out: 'timeswitch:a' } ]
));
ok(has(r.errors, 'a', null) && has(r.errors, 'b', null), 'time switch loop detected');

r = validate(cfg([ 'tf', 'timeframe', { interval: [ 'mon-fri 9:00-17:00' ] } ]));
ok(has(r.errors, 'tf', 'interval'), 'bad interval rejected');

r = validate(cfg([ 'tf', 'timeframe', { exclude: [ '12-25' ] } ]));
ok(has(r.errors, 'tf', 'interval'), 'timeframe needs an interval');

r = validate(cfg([ 'voicemail', 'voicemail', { email_body: 'Hi ${VM_NAME},\nnew message.' } ]));
is(r.errors, [], 'newline allowed in email_body');

r = validate(cfg([ 'voicemail', 'voicemail', { email_subject: 'Hi ${SHELL(id)}' } ]));
ok(has(r.errors, 'voicemail', 'email_subject'), 'dialplan functions in e-mail text rejected');

r = validate(cfg([ 'voicemail', 'voicemail', { email_subject: 'Cost $[1+1]' } ]));
ok(has(r.errors, 'voicemail', 'email_subject'), 'expressions in e-mail text rejected');

r = validate(cfg([ 'smtp', 'smtp', { password: 'abc\\def' } ]));
ok(has(r.errors, 'smtp', 'password'), 'backslash in password rejected');

r = validate(cfg([ 'smtp', 'smtp', { password: 'a]b[c{d}~!' } ]));
is(r.errors, [], 'brackets in password accepted');

done();
