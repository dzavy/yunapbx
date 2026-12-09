// SPDX-License-Identifier: GPL-2.0-or-later
//
// IVR menus (spec 3.10). Each menu is one context, ivr-<name>:
//
//   s       answer, reset the retry counter, then (label "start") run the
//           actions in config order and wait for a key
//   <key>   one extension per option
//   i / t   invalid key / no key: count a try, replay the menu or, after
//           "retries" tries, go to dest_fail / dest_timeout
//
// IVR variables (set_var, read_digits, ${NAME} in values) are channel
// variables YUNA_V_<NAME>, so they cannot touch Asterisk's own variables.
// Values were validated; they hold no ',', ';', '$' other than ${NAME}.
'use strict';

import { section, exten } from 'yunapbx.conf';
import { resolve } from 'yunapbx.dest';
import { sound_path } from 'yunapbx.model';

const HANGUP = { normal: 'hangup', busy: 'busy', congestion: 'congestion' };

function value(v) {
	return replace(v, /\$\{([A-Za-z][A-Za-z0-9_]*)\}/g, (all, name) => `\${YUNA_V_${name}}`);
}

function var_name(name) {
	return `YUNA_V_${name}`;
}

function dest_or_hangup(m, v) {
	return (v != null) ? resolve(m, v) : 'yuna-hangup,hangup,1';
}

// Dialplan lines for action number i of menu ivr.
function action_lines(m, ivr, a, i) {
	let ctx = `ivr-${ivr['.name']}`;
	let label = `a${i}`;
	switch (a.type) {
	case 'play': {
		let path = sound_path(m, a.sound);
		return [ a.interruptible ? `Background(${path})` : `Playback(${path})` ];
	}
	case 'wait':
		if (!a.interruptible)
			return [ `Wait(${a.seconds})` ];
		// A key pressed while waiting is handled like a menu choice.
		return [
			`Read(YUNA_IVR_KEY,,1,n,1,${a.seconds})`,
			`GotoIf($[\${LEN(\${YUNA_IVR_KEY})}]?:${label}end)`,
			`GotoIf($[\${DIALPLAN_EXISTS(${ctx},\${YUNA_IVR_KEY},1)}]?\${YUNA_IVR_KEY},1:i,1)`,
			[ `${label}end`, 'NoOp()' ],
		];
	case 'say_digits':
		return [ `SayDigits(${value(a.value)})` ];
	case 'say_number':
		return [ `SayNumber(${value(a.value)})` ];
	case 'set_var':
		return [ `Set(${var_name(a.name)}=${value(a.value)})` ];
	case 'set_cid': {
		let fn = `CALLERID(${(a.part == 'number') ? 'num' : 'name'})`;
		let v = value(a.value);
		if (a.mode == 'prepend')
			v = `${v}\${${fn}}`;
		else if (a.mode == 'append')
			v = `\${${fn}}${v}`;
		return [ `Set(${fn}=${v})` ];
	}
	case 'read_digits':
		return [ `Read(${var_name(a.var)},${a.beep ? 'beep' : ''},${a.max},,1,${ivr.timeout})` ];
	case 'if': {
		let left = `\${${var_name(a.var)}}`;
		let cond = (a.op == '<' || a.op == '>')
			? `0${left} ${a.op} ${a.value}`
			: `"${left}" ${a.op} "${value(a.value)}"`;
		return [ `GotoIf($[${cond}]?${resolve(m, a.dest)})` ];
	}
	case 'if_time':
		return [
			`Gosub(tf-${a.timeframe},s,1)`,
			`GotoIf($[\${GOSUB_RETVAL}]?${resolve(m, a.dest)})`,
		];
	case 'pin':
		return [
			'Set(YUNA_PIN_TRIES=0)',
			[ label, 'Read(YUNA_PIN,agent-pass,12,,1,10)' ],
			`GotoIf($["\${YUNA_PIN}" = "${a.pin}"]?${label}ok)`,
			'Set(YUNA_PIN_TRIES=$[${YUNA_PIN_TRIES} + 1])',
			'Playback(agent-incorrect)',
			`GotoIf($[\${YUNA_PIN_TRIES} < 3]?${label})`,
			`Goto(${dest_or_hangup(m, a.dest_fail)})`,
			[ `${label}ok`, 'NoOp()' ],
		];
	case 'goto':
		return [ `Goto(${resolve(m, a.dest)})` ];
	case 'hangup':
		return [ `Goto(yuna-hangup,${HANGUP[a.cause]},1)` ];
	}
	return [];
}

function ivr_context(m, ivr) {
	let n = ivr['.name'];
	let apps = [
		'Answer()',
		'Set(YUNA_IVR_TRIES=0)',
		[ 'start', 'Set(TIMEOUT(digit)=3)' ],
	];
	let i = 0;
	for (let a in m.ivr_action)
		if (a.ivr == n)
			push(apps, ...action_lines(m, ivr, a, ++i));
	push(apps, `WaitExten(${ivr.timeout})`);

	let lines = [ `; ${ivr.name}`, ...exten('s', apps) ];
	for (let o in m.ivr_option)
		if (o.ivr == n)
			push(lines, ...exten(o.key, [ `Goto(${resolve(m, o.dest)})` ]));

	let invalid = (ivr.sound_invalid != null) ? sound_path(m, ivr.sound_invalid) : 'invalid';
	let retry = (dest) => [
		'Set(YUNA_IVR_TRIES=$[${YUNA_IVR_TRIES} + 1])',
		`GotoIf($[\${YUNA_IVR_TRIES} >= ${ivr.retries}]?give_up)`,
		'Goto(s,start)',
		[ 'give_up', `Goto(${dest_or_hangup(m, dest)})` ],
	];
	push(lines, ...exten('i', [ `Playback(${invalid})`, ...retry(ivr.dest_fail) ]));
	push(lines, ...exten('t', retry(ivr.dest_timeout)));

	// Callers may dial internal numbers from the menu (never routes).
	if (ivr.dial_ext)
		push(lines, 'include => yuna-int');
	return section(`ivr-${n}`, lines);
}

export function ivr_contexts(m) {
	return map(m.ivr, (ivr) => ivr_context(m, ivr));
};
