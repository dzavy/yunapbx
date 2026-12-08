// SPDX-License-Identifier: GPL-2.0-or-later
//
// Destinations (spec 3.2): "phone:alice", "voicemail:alice:busy",
// "external:0123456", "hangup:busy", "timeswitch:daynight", ...
//
// parse() checks the syntax, find_target() checks that the referenced
// section exists and goto() turns a destination into a dialplan Goto()
// target ("context,extension,priority").
'use strict';

// Kinds that are part of the syntax but implemented in a later phase.
const LATER = [ 'ringgroup', 'ivr', 'conference' ];

const HANGUP = [ 'busy', 'congestion', 'hangup' ];
const VM_GREETING = [ 'busy', 'unavail' ];

// Returns { kind, target, option } or { error }.
export function parse(v) {
	let p = split(v ?? '', ':');
	let kind = p[0], target = p[1], option = p[2];

	if (length(p) < 2 || target == '')
		return { error: 'must be a destination like phone:alice' };
	if (kind in LATER)
		return { error: `${kind} destinations are not available yet` };

	switch (kind) {
	case 'phone':
	case 'timeswitch':
		if (length(p) != 2 || !match(target, /^[a-z0-9_]{1,24}$/))
			return { error: `must be ${kind}:<section name>` };
		break;

	case 'voicemail':
		if (length(p) > 3 || !match(target, /^[a-z0-9_]{1,24}$/))
			return { error: 'must be voicemail:<phone>[:busy|:unavail]' };
		if (option != null && !(option in VM_GREETING))
			return { error: 'voicemail greeting must be busy or unavail' };
		break;

	case 'external':
		if (length(p) != 2 || !match(target, /^[0-9*#+]{1,32}$/))
			return { error: 'must be external:<number>' };
		break;

	case 'hangup':
		if (length(p) != 2 || !(target in HANGUP))
			return { error: 'must be hangup:busy, hangup:congestion or hangup:hangup' };
		break;

	default:
		return { error: `unknown destination type "${kind}"` };
	}

	return { kind: kind, target: target, option: option };
};

function by_name(list, name) {
	for (let s in list)
		if (s['.name'] == name)
			return s;
	return null;
}

// Returns null if the destination's target exists, else an error message.
export function check_target(model, d) {
	switch (d.kind) {
	case 'phone':
	case 'voicemail': {
		let ph = by_name(model.phone, d.target);
		if (!ph)
			return `phone "${d.target}" does not exist`;
		if (!ph.enabled)
			return `phone "${d.target}" is disabled`;
		if (d.kind == 'voicemail' && !ph.voicemail)
			return `phone "${d.target}" has no voicemail`;
		return null;
	}
	case 'timeswitch':
		return by_name(model.timeswitch, d.target) ? null : `time switch "${d.target}" does not exist`;
	default:
		return null;
	}
};

// Dialplan Goto() target for a valid destination.
export function goto_target(model, d) {
	switch (d.kind) {
	case 'phone':
		return `yuna-int,${by_name(model.phone, d.target).number},1`;
	case 'voicemail': {
		let flag = (d.option == 'busy') ? 'b' : 'u';
		return `yuna-vm,${flag}${by_name(model.phone, d.target).number},1`;
	}
	case 'external':
		return `yuna-dialout,${d.target},1`;
	case 'hangup':
		return `yuna-hangup,${d.target},1`;
	case 'timeswitch':
		return `ts-${d.target},s,1`;
	}
};

// Convenience for render: parse + goto in one step (input is validated).
export function resolve(model, v) {
	return goto_target(model, parse(v));
};
