// SPDX-License-Identifier: GPL-2.0-or-later
//
// extensions.conf. Context overview:
//
//   ph-<phone>          what a phone may dial: emergency, feature codes,
//                       internal numbers, then its routes in order
//   yuna-int            internal numbers (hints + ring logic)
//   yuna-ring           ring a phone: DND, call forwarding, voicemail
//   yuna-vm             leave a message: u<ext> / b<ext>
//   yuna-fc             feature codes
//   yuna-emergency      emergency numbers, all trunks, no PIN
//   route-<r>           numbers matching route r -> route-<r>-dial
//   yuna-dialout        all routes; used by external: destinations
//   tr-<t>-in           calls from trunk t -> tr-<t>-main -> tr-<t>-did
//   tf-<tf>             Gosub; returns 1 inside timeframe tf, else 0
//   ts-<ts>             time switch
//
// Everything that comes from the network (caller ID, DID) is filtered to
// dial characters before it is used in an expression.
'use strict';

import { section, file, exten } from 'yunapbx.conf';
import { parse_interval, interval_lines } from 'yunapbx.timeframe';
import { resolve } from 'yunapbx.dest';
import { by_name, enabled, outbound_cid, trunks_preferring } from 'yunapbx.model';

const DIAL_CHARS = '0123456789*#+';

// ---------------------------------------------------------------------------
// Dialling trunks

// Caller ID number expression for a call through trunk t: the route's
// number, else the phone's (YUNA_OUTCID), else the trunk default.
function cid_expr(t, route_cid) {
	if (route_cid != null)
		return route_cid;
	if (t.cid_number != null)
		return `\${IF($[\${LEN(\${YUNA_OUTCID})}]?\${YUNA_OUTCID}:${t.cid_number})}`;
	return '${YUNA_OUTCID}';
}

// Dial ${num} through each trunk in turn; try the next one only if the
// trunk is unavailable. Jumps to label 'done' after a real attempt.
function dial_trunks(trunks, route_cid) {
	let out = [];
	for (let t in trunks) {
		push(out, `Set(CDR(yuna_trunk)=${t['.name']})`);
		push(out, `Dial(PJSIP/\${num}@trunk-${t['.name']},,b(yuna-predial^s^1(${cid_expr(t, route_cid)},${t.cid_name ?? ''})))`);
		push(out, 'GotoIf($["${DIALSTATUS}" != "CHANUNAVAIL" & "${DIALSTATUS}" != "CONGESTION"]?done)');
	}
	push(out, 'Congestion(5)');
	push(out, [ 'done', 'Return()' ]);
	return out;
}

function ctx_predial() {
	return section('yuna-predial', [
		'; Runs on the outgoing trunk channel. ARG1: caller ID number, ARG2: name.',
		...exten('s', [
			'ExecIf($[${LEN(${ARG1})}]?Set(CONNECTEDLINE(num,i)=${ARG1}))',
			'ExecIf($[${LEN(${ARG2})}]?Set(CONNECTEDLINE(name,i)=${ARG2}))',
			'Return()',
		]),
	]);
}

function ctx_emergency(m) {
	// Dial context per preferred trunk ('' = none): emerg-dial[-<trunk>].
	let ctx = (p) => (p == '') ? 'yuna-emerg-dial' : `yuna-emerg-dial-${p}`;
	let lines = [ '; Reachable from every phone; bypasses routes and PINs.' ];
	let seen = {}, prefs = {};
	for (let e in m.emergency) {
		if (seen[e.number])
			continue;
		seen[e.number] = true;
		prefs[e.trunk ?? ''] = true;
		push(lines, ...exten(e.number, [
			`Gosub(${ctx(e.trunk ?? '')},s,1(\${EXTEN}))`,
			'Hangup()',
		]));
	}
	let blocks = [ section('yuna-emergency', lines) ];
	for (let p in sort(keys(prefs)))
		push(blocks, section(ctx(p), exten('s', [
			'Set(LOCAL(num)=${ARG1})',
			'Set(CDR(yuna_dir)=out)',
			...dial_trunks(trunks_preferring(m, p), null),
		])));
	return blocks;
}

// Dialplan pattern for a fixed prefix plus n digits.
function pattern(prefix, n) {
	if (n == 0)
		return prefix;
	let x = '';
	for (let i = 0; i < n; i++)
		x += 'X';
	return `_${prefix}${x}`;
}

function ctx_routes(m) {
	let blocks = [];
	for (let r in m.route) {
		let name = r['.name'];
		let lines = [ `; ${r.name}` ];
		for (let n = r.min_len; n <= r.max_len; n++)
			push(lines, ...exten(pattern(r.prefix, n), [
				`Gosub(route-${name}-dial,s,1(\${EXTEN}))`,
				'Hangup()',
			]));
		push(blocks, section(`route-${name}`, lines));

		let trunks = filter(map(r.trunk, (t) => by_name(m.trunk, t)), (t) => t.enabled);
		push(blocks, section(`route-${name}-dial`, exten('s', [
			`Set(LOCAL(num)=${r.prepend ?? ''}\${ARG1:${r.strip}})`,
			'Set(CDR(yuna_dir)=out)',
			r.pin ? `Authenticate(${r.pin})` : null,
			...dial_trunks(trunks, r.cid_number),
		])));
	}

	let dialout = [ '; Destinations of type external: use any route.' ];
	for (let r in m.route)
		push(dialout, `include => route-${r['.name']}`);
	push(blocks, section('yuna-dialout', dialout));
	return blocks;
}

// ---------------------------------------------------------------------------
// Phones

function ctx_phones(m) {
	let blocks = [];
	for (let ph in enabled(m.phone)) {
		let lines = [
			'include => yuna-emergency',
			'include => yuna-fc',
			'include => yuna-int',
		];
		for (let r in ph.route)
			push(lines, `include => route-${r}`);
		push(blocks, section(`ph-${ph['.name']}`, lines));
	}
	return blocks;
}

function ctx_int(m) {
	let lines = [];
	for (let ph in enabled(m.phone)) {
		let n = ph.number;
		push(lines, `exten => ${n},hint,PJSIP/${n}`);
		push(lines, ...exten(n, [
			`Gosub(yuna-ring,s,1(${n},${ph.ring_timeout},${ph.voicemail ? 1 : 0},${ph['.name']},${outbound_cid(m, ph) ?? ''}))`,
			'Hangup()',
		]));
	}
	return section('yuna-int', lines);
}

function ctx_ring() {
	return section('yuna-ring', [
		'; ARG1: extension, ARG2: ring timeout, ARG3: voicemail (1/0),',
		'; ARG4: phone, ARG5: its outbound caller ID (for forwards).',
		'; Forward and DND state is in AstDB: YUNA/<cfu|cfb|cfna|dnd>/<extension>.',
		...exten('s', [
			'Set(LOCAL(num)=${ARG1})',
			'GotoIf($[${DB_EXISTS(YUNA/dnd/${num})}]?dnd)',
			'GotoIf($[${DB_EXISTS(YUNA/cfu/${num})}]?fwd)',
			'Dial(PJSIP/${num},${ARG2})',
			'GotoIf($["${DIALSTATUS}" = "BUSY"]?busy)',
			'GotoIf($[${DB_EXISTS(YUNA/cfna/${num})}]?fwd)',
			'GotoIf($[${ARG3}]?yuna-vm,u${num},1)',
			'Return()',
			[ 'busy', 'GotoIf($[${DB_EXISTS(YUNA/cfb/${num})}]?fwd)' ],
			[ 'dnd', 'GotoIf($[${ARG3}]?yuna-vm,b${num},1)' ],
			'Busy(10)',
			'Return()',
			// DB_EXISTS() left the forward target in DB_RESULT.
			[ 'fwd', 'Set(YUNA_HOPS=$[0${YUNA_HOPS} + 1])' ],
			'GotoIf($[${YUNA_HOPS} > 3]?dnd)',
			// Not LOCAL(): StackPop() drops local variables.
			'Set(YUNA_FWD_TO=${FILTER(' + DIAL_CHARS + ',${DB_RESULT})})',
			'Set(YUNA_FWD_CTX=ph-${ARG4})',
			'Set(YUNA_OUTCID=${ARG5})',
			'StackPop()',
			'Goto(${YUNA_FWD_CTX},${YUNA_FWD_TO},1)',
		]),
	]);
}

function ctx_vm() {
	return section('yuna-vm', [
		'; u<extension>: unavailable greeting, b<extension>: busy greeting.',
		...exten('_[ub]X.', [
			'VoiceMail(${EXTEN:1}@default,${EXTEN:0:1})',
			'Hangup()',
		]),
	]);
}

function ctx_hangup() {
	return section('yuna-hangup', [
		...exten('busy', [ 'Busy(10)' ]),
		...exten('congestion', [ 'Congestion(10)' ]),
		...exten('hangup', [ 'Hangup()' ]),
	]);
}

function ctx_fc() {
	let set = (key, value) => `Gosub(yuna-fc-set,s,1(${key},${value}))`;
	return [
		section('yuna-fc', [
			...exten('*97', [ 'VoiceMailMain(${YUNA_EXT}@default)', 'Hangup()' ]),
			...exten('*98', [ 'VoiceMailMain(@default)', 'Hangup()' ]),
			...exten('_*72X.', [ set('cfu', '${EXTEN:3}') ]),
			...exten('*73',    [ set('cfu', '') ]),
			...exten('_*90X.', [ set('cfb', '${EXTEN:3}') ]),
			...exten('*91',    [ set('cfb', '') ]),
			...exten('_*92X.', [ set('cfna', '${EXTEN:3}') ]),
			...exten('*93',    [ set('cfna', '') ]),
			...exten('*78',    [ set('dnd', '1') ]),
			...exten('*79',    [ set('dnd', '') ]),
			...exten('*8',     [ 'Pickup()', 'Hangup()' ]),
			...exten('_**X.',  [ 'PickupChan(PJSIP/${FILTER(0123456789,${EXTEN:2})}-,p)', 'Hangup()' ]),
		]),
		section('yuna-fc-set', [
			'; ARG1: cfu|cfb|cfna|dnd, ARG2: value (empty clears).',
			...exten('s', [
				'Answer()',
				'GotoIf($["${ARG1}" = "dnd"]?dnd)',
				'GotoIf($[${YUNA_FWD}]?check:denied)',
				[ 'dnd', 'GotoIf($[${YUNA_DND}]?check:denied)' ],
				[ 'check', 'GotoIf($[${LEN(${ARG2})}]?store)' ],
				'NoOp(${DB_DELETE(YUNA/${ARG1}/${YUNA_EXT})})',
				'Playback(beep)',
				'Hangup()',
				[ 'store', 'GotoIf($[${REGEX("^[0-9*#+]{1,32}$" ${ARG2})}]?:denied)' ],
				'Set(DB(YUNA/${ARG1}/${YUNA_EXT})=${ARG2})',
				'Playback(beep)',
				'Hangup()',
				[ 'denied', 'Playback(beeperr)' ],
				'Hangup()',
			]),
		]),
	];
}

// ---------------------------------------------------------------------------
// Time

function ctx_timeframes(m) {
	let tz = m.settings.timezone;
	let blocks = [];
	for (let tf in m.timeframe) {
		let ex = map(tf.exclude, parse_interval);
		let inc = map(tf.interval, parse_interval);
		let dates = length(filter([ ...ex, ...inc ], (iv) => iv.kind == 'date'));
		let apps = [];
		if (dates) {
			push(apps, `Set(LOCAL(ymd)=\${STRFTIME(\${EPOCH},${tz ?? ''},%Y%m%d)})`);
			push(apps, `Set(LOCAL(md)=\${STRFTIME(\${EPOCH},${tz ?? ''},%m%d)})`);
		}
		for (let iv in ex)
			push(apps, ...interval_lines(iv, tz, 'no'));
		for (let iv in inc)
			push(apps, ...interval_lines(iv, tz, 'yes'));
		push(apps, [ 'no', 'Return(0)' ]);
		push(apps, [ 'yes', 'Return(1)' ]);
		push(blocks, section(`tf-${tf['.name']}`, [
			`; ${tf.name ?? tf['.name']}`,
			...exten('s', apps),
		]));
	}
	for (let ts in m.timeswitch)
		push(blocks, section(`ts-${ts['.name']}`, exten('s', [
			`Gosub(tf-${ts.timeframe},s,1)`,
			`GotoIf($[\${GOSUB_RETVAL}]?${resolve(m, ts.dest_in)}:${resolve(m, ts.dest_out)})`,
		])));
	return blocks;
}

// ---------------------------------------------------------------------------
// Inbound

function ctx_cid_norm(m) {
	let s = m.settings;
	let apps = [
		'Set(LOCAL(n)=${CALLERID(num)})',
		`ExecIf($["\${n:0:1}" = "+"]?Set(LOCAL(n)=${s.intl_prefix}\${n:1}))`,
	];
	if (s.country_code != null) {
		let own = s.intl_prefix + s.country_code;
		push(apps, `ExecIf($["\${n:0:${length(own)}}" = "${own}"]?Set(LOCAL(n)=${s.natl_prefix}\${n:${length(own)}}))`);
	}
	push(apps, 'Set(CALLERID(num)=${n})', 'Return()');
	return section('yuna-cid-norm', [
		'; +CC... and 00CC... to national format, other + to the international prefix.',
		...exten('s', apps),
	]);
}

function ctx_caller_rules(m) {
	let apps = [];
	let i = 0;
	for (let c in m.caller_rule) {
		let skip = `r${++i}`;
		let cond = c.exact
			? `"\${CALLERID(num)}" != "${c.match}"`
			: `"\${CALLERID(num):0:${length(c.match)}}" != "${c.match}"`;
		push(apps, `GotoIf($[${cond}]?${skip})`);
		if (c.timeframe != null) {
			push(apps, `Gosub(tf-${c.timeframe},s,1)`);
			push(apps, `GotoIf($[\${GOSUB_RETVAL}]?:${skip})`);
		}
		let target = (c.action == 'dest') ? resolve(m, c.dest) : `yuna-hangup,${c.block},1`;
		push(apps, 'StackPop()');
		push(apps, `Goto(${target})`);
		push(apps, [ skip, 'NoOp()' ]);
	}
	push(apps, 'Return()');
	return section('yuna-caller-rules', exten('s', apps));
}

// Longest common prefix of two equal-length digit strings.
function common_prefix(a, b) {
	let i = 0;
	while (i < length(a) && substr(a, i, 1) == substr(b, i, 1))
		i++;
	return substr(a, 0, i);
}

function trunk_contexts(m, t) {
	let n = t['.name'];
	let fallback = (t.inbound_dest != null) ? resolve(m, t.inbound_dest) : 'yuna-hangup,congestion,1';
	let use_did = (t.inbound == 'did');
	let blocks = [];

	// The DID is the request URI user part; calls to our registration
	// contact arrive as "s", so then take it from the To header instead.
	let in_apps = [ 'Set(YUNA_DID=${FILTER(0123456789,${EXTEN})})', `Goto(tr-${n}-main,s,1)` ];
	push(blocks, section(`tr-${n}-in`, [
		...exten('_X!', in_apps),
		...exten('_+!', in_apps),
		...exten('s', in_apps),
	]));

	let main = [
		'Set(CDR(yuna_dir)=in)',
		`Set(CDR(yuna_trunk)=${n})`,
		`Set(CALLERID(num)=\${FILTER(${DIAL_CHARS},\${CALLERID(num)})})`,
		'GotoIf($[${LEN(${YUNA_DID})}]?did)',
		'Set(YUNA_TO=${PJSIP_HEADER(read,To)})',
		'Set(YUNA_TO=${CUT(YUNA_TO,@,1)})',
		'Set(YUNA_DID=${FILTER(0123456789,${CUT(YUNA_TO,:,2)})})',
		[ 'did', 'Set(CDR(yuna_did)=${YUNA_DID})' ],
		t.cid_normalize ? 'Gosub(yuna-cid-norm,s,1)' : null,
		length(m.caller_rule) ? 'Gosub(yuna-caller-rules,s,1)' : null,
		use_did ? `GotoIf($[\${DIALPLAN_EXISTS(tr-${n}-did,\${YUNA_DID},1)}]?tr-${n}-did,\${YUNA_DID},1)` : null,
		[ 'fallback', `Goto(${fallback})` ],
	];
	push(blocks, section(`tr-${n}-main`, exten('s', main)));

	if (use_did) {
		let lines = [];
		for (let d in m.did) {
			if (d.trunk != null && d.trunk != n)
				continue;
			if (d.did_end == null) {
				push(lines, ...exten(d.did, [ `Goto(${resolve(m, d.dest)})` ]));
				continue;
			}
			let p = common_prefix(d.did, d.did_end);
			push(lines, ...exten(pattern(p, length(d.did) - length(p)), [
				`GotoIf($[\${EXTEN} < ${d.did} | \${EXTEN} > ${d.did_end}]?tr-${n}-main,s,fallback)`,
				`Set(YUNA_DID_EXT=$[\${EXTEN:${d.strip}} + ${d.add}])`,
				'GotoIf($[${DIALPLAN_EXISTS(yuna-int,${YUNA_DID_EXT},1)}]?yuna-int,${YUNA_DID_EXT},1)',
				`Goto(tr-${n}-main,s,fallback)`,
			]));
		}
		push(blocks, section(`tr-${n}-did`, lines));
	}
	return blocks;
}

// ---------------------------------------------------------------------------

export function render_extensions(m) {
	let blocks = [
		section('general', [
			[ 'static', 'yes' ],
			[ 'writeprotect', 'yes' ],
			[ 'clearglobalvars', 'yes' ],
		]),
		section('globals', []),
		...ctx_phones(m),
		ctx_int(m),
		ctx_ring(),
		ctx_vm(),
		ctx_hangup(),
		...ctx_fc(),
		...ctx_emergency(m),
		...ctx_routes(m),
		ctx_predial(),
		...ctx_timeframes(m),
	];
	// Inbound processing only exists when there is a trunk to call in.
	if (length(enabled(m.trunk)))
		push(blocks, ctx_cid_norm(m), ctx_caller_rules(m));
	for (let t in enabled(m.trunk))
		push(blocks, ...trunk_contexts(m, t));
	push(blocks, section('yuna-reject', [
		'; Fallback for anything that is not explicitly routed.',
		'exten => _X.,1,Hangup(21)',
		'exten => _[*#+].,1,Hangup(21)',
	]));
	return file(blocks);
};
