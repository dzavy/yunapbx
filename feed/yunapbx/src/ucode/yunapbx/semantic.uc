// SPDX-License-Identifier: GPL-2.0-or-later
//
// Checks between options and sections that a per-option check cannot
// express: ranges, uniqueness, references and destination loops.
// Only run when every option passed its own check.
'use strict';

import { parse as parse_dest, check_target } from 'yunapbx.dest';
import { parse_interval } from 'yunapbx.timeframe';
import { internal_numbers, parking_slots, moh_classes } from 'yunapbx.model';

function names(list) {
	let out = {};
	for (let s in list)
		out[s['.name']] = s;
	return out;
}

// Number ranges given as digit strings of equal length.
function range_ok(a, b) {
	return length(a) == length(b) && a <= b;
}

function check_sip(model, err) {
	let n = model.sip;
	if (n.rtp_start >= n.rtp_end)
		err('sip', 'rtp_end', 'must be greater than rtp_start');
	else if (n.rtp_end - n.rtp_start > 20000)
		err('sip', 'rtp_end', 'RTP range must not exceed 20000 ports');
	if (n.sip_port >= n.rtp_start && n.sip_port <= n.rtp_end)
		err('sip', 'sip_port', 'must not be inside the RTP port range');
	if (n.sip_tls_port != null && n.sip_tls_port == n.sip_port)
		err('sip', 'sip_tls_port', 'must differ from sip_port');
	if (n.sip_tls_port != null && n.sip_tls_port >= n.rtp_start && n.sip_tls_port <= n.rtp_end)
		err('sip', 'sip_tls_port', 'must not be inside the RTP port range');
	if (n.sip_tls_port != null && n.tls_cert == null)
		err('sip', 'tls_cert', 'is required for SIP over TLS');
	if (n.sip_tls_port != null && n.tls_key == null)
		err('sip', 'tls_key', 'is required for SIP over TLS');

	// Phones and trunks using TLS, encrypted audio only over TLS.
	for (let s in [ ...model.phone, ...filter(model.trunk, (t) => t.mode != 'dongle') ]) {
		if (s.transport == 'tls' && n.sip_tls_port == null)
			err(s['.name'], 'transport', 'TLS is not enabled in the SIP settings');
		if (s.srtp && s.transport != 'tls')
			err(s['.name'], 'srtp', 'encrypted audio needs the TLS transport');
	}

	let s = model.settings;
	if (s.ext_min_len > s.ext_max_len)
		err('settings', 'ext_max_len', 'must be greater than or equal to ext_min_len');
}

function check_phones(model, err) {
	let routes = names(model.route);

	for (let ph in model.phone) {
		let n = ph['.name'];
		if (ph.secret == ph.number || ph.secret == n)
			err(n, 'secret', 'must not be the same as the number or name');
		if (ph.voicemail && ph.vm_pin == null)
			err(n, 'vm_pin', 'is required when voicemail is enabled');
		if (ph.vm_pin != null && ph.vm_pin == ph.number)
			err(n, 'vm_pin', 'must not be the same as the number');
		for (let r in ph.route)
			if (!routes[r])
				err(n, 'route', `route "${r}" does not exist`);
	}
}

// One number space for phones, ring groups, conferences, IVRs and parking.
function check_numbers(model, err) {
	let s = model.settings;
	let taken = {};
	for (let e in model.emergency)
		taken[e.number] = 'an emergency number';

	let p = model.parking;
	if (p.enabled) {
		if (length(p.first) != length(p.last) || p.first > p.last)
			err('parking', 'last', 'must have as many digits as first and not be lower');
		else if (int(p.last) - int(p.first) >= 100)
			err('parking', 'last', 'at most 100 parking slots');
		else {
			for (let slot in parking_slots(model))
				taken[slot] = 'a parking slot';
			if (taken[p.number])
				err('parking', 'number', `is ${taken[p.number]}`);
			taken[p.number] = 'the parking number';
		}
	}

	for (let x in internal_numbers(model)) {
		let num = x[0], kind = x[1], n = x[2];
		let len = length(num);
		if (len < s.ext_min_len || len > s.ext_max_len)
			err(n, 'number', `must have ${s.ext_min_len} to ${s.ext_max_len} digits (see settings)`);
		else if (taken[num])
			err(n, 'number', `is already used: ${taken[num]}`);
		taken[num] = `${kind} "${n}"`;
	}
}

function check_ringgroups(model, err, warn) {
	let phones = names(model.phone);
	let classes = {};
	for (let c in moh_classes(model))
		classes[c['.name']] = true;

	for (let rg in model.ringgroup) {
		let n = rg['.name'];
		let seen = {};
		for (let m in rg.member) {
			if (!phones[m])
				err(n, 'member', `phone "${m}" does not exist`);
			else if (!phones[m].enabled)
				warn(n, 'member', `phone "${m}" is disabled and is left out`);
			else if (seen[m])
				err(n, 'member', `phone "${m}" is listed twice`);
			seen[m] = true;
		}
		if (rg.moh != null && !classes[rg.moh])
			err(n, 'moh', `music on hold class "${rg.moh}" does not exist`);
	}

	for (let c in model.conference)
		if (c.pin != null && c.pin == c.admin_pin)
			err(c['.name'], 'admin_pin', 'must differ from the PIN');
}

// Options each IVR action type needs; the rest are ignored for that type.
const IVR_ACTIONS = {
	play:        [ 'sound' ],
	wait:        [ 'seconds' ],
	say_digits:  [ 'value' ],
	say_number:  [ 'value' ],
	set_var:     [ 'name', 'value' ],
	set_cid:     [ 'part', 'value' ],
	read_digits: [ 'var' ],
	if:          [ 'var', 'value', 'dest' ],
	if_time:     [ 'timeframe', 'dest' ],
	pin:         [ 'pin' ],
	goto:        [ 'dest' ],
	hangup:      [],
};

function is_var_ref(v) {
	return match(v, /^\$\{/) != null;
}

function check_ivrs(model, err) {
	let ivrs = names(model.ivr);
	let tfs = names(model.timeframe);

	for (let a in model.ivr_action) {
		let n = a['.name'];
		if (!ivrs[a.ivr])
			err(n, 'ivr', `IVR "${a.ivr}" does not exist`);
		let missing = false;
		for (let opt in IVR_ACTIONS[a.type])
			if (a[opt] == null) {
				err(n, opt, `is required for action type ${a.type}`);
				missing = true;
			}
		if (missing)
			continue;
		let v = a.value;
		switch (a.type) {
		case 'say_digits':
		case 'say_number':
			if (!is_var_ref(v) && !match(v, /^[0-9]{1,18}$/))
				err(n, 'value', 'must be digits or ${NAME}');
			break;
		case 'set_cid':
			if (a.part == 'number' && !is_var_ref(v) && !match(v, /^[0-9*#+]{1,32}$/))
				err(n, 'value', 'a caller ID number may only contain digits, *, # and +');
			break;
		case 'if':
			if ((a.op == '<' || a.op == '>') && !match(v, /^[0-9]{1,18}$/))
				err(n, 'value', 'must be a number for < and >');
			break;
		case 'if_time':
			if (!tfs[a.timeframe])
				err(n, 'timeframe', `timeframe "${a.timeframe}" does not exist`);
			break;
		}
	}

	let keys_seen = {};
	for (let o in model.ivr_option) {
		let n = o['.name'];
		if (!ivrs[o.ivr]) {
			err(n, 'ivr', `IVR "${o.ivr}" does not exist`);
			continue;
		}
		let k = `${o.ivr}/${o.key}`;
		if (keys_seen[k])
			err(n, 'key', `key ${o.key} is already used in IVR "${o.ivr}"`);
		keys_seen[k] = true;
	}
}

function check_trunks(model, err, warn) {
	let imeis = {};
	for (let t in model.trunk) {
		let n = t['.name'];
		if (t.mode == 'dongle') {
			if (t.imei == null)
				err(n, 'imei', 'is required for a GSM dongle');
			else if (imeis[t.imei])
				err(n, 'imei', `is already used by trunk "${imeis[t.imei]}"`);
			else
				imeis[t.imei] = n;
			if (t.max_calls != null)
				warn(n, 'max_calls', 'a GSM modem carries one call at a time; ignored');
			if (!model.modules?.dongle && t.enabled) {
				warn(n, 'mode', 'the yunapbx-dongle package is not installed; trunk disabled');
				t.enabled = false;
			}
		}
		else if (t.host == null)
			err(n, 'host', 'is required');
		if (t.mode == 'register') {
			if (t.username == null)
				err(n, 'username', 'is required in register mode');
			if (t.secret == null)
				err(n, 'secret', 'is required in register mode');
		}
		if (t.inbound == 'dest' && t.inbound_dest == null)
			err(n, 'inbound_dest', 'is required when all calls go to one destination');
	}
}

function check_routes(model, err) {
	let trunks = names(model.trunk);
	let ref_trunk = (sec, opt, name) => {
		if (!trunks[name])
			err(sec, opt, `trunk "${name}" does not exist`);
	};

	for (let e in model.emergency)
		if (e.trunk != null)
			ref_trunk(e['.name'], 'trunk', e.trunk);

	for (let r in model.route) {
		let n = r['.name'];
		if (r.min_len > r.max_len)
			err(n, 'max_len', 'must be greater than or equal to min_len');
		else if (r.max_len - r.min_len > 10)
			err(n, 'max_len', 'may be at most 10 more than min_len');
		else if (r.max_len + length(r.prefix) == 0)
			err(n, 'max_len', 'a route needs a prefix or digits');
		if (r.strip > length(r.prefix) + r.min_len)
			err(n, 'strip', 'must not remove more digits than the shortest match has');
		for (let t in r.trunk)
			ref_trunk(n, 'trunk', t);
	}

	for (let c in model.cid_map)
		if (!range_ok(c.first, c.last))
			err(c['.name'], 'last', 'must have as many digits as first and not be lower');
}

function check_inbound(model, err) {
	let trunks = names(model.trunk);
	let tfs = names(model.timeframe);

	for (let c in model.caller_rule) {
		let n = c['.name'];
		if (c.action == 'dest' && c.dest == null)
			err(n, 'dest', 'is required when the action is dest');
		if (c.timeframe != null && !tfs[c.timeframe])
			err(n, 'timeframe', `timeframe "${c.timeframe}" does not exist`);
	}

	let dids = {};
	for (let d in model.did) {
		let n = d['.name'];
		if (d.trunk != null && !trunks[d.trunk])
			err(n, 'trunk', `trunk "${d.trunk}" does not exist`);
		if (d.did_end != null) {
			if (!range_ok(d.did, d.did_end))
				err(n, 'did_end', 'must have as many digits as did and not be lower');
			else if (length(d.did) > 15)
				err(n, 'did_end', 'ranges are limited to numbers of 15 digits');
			else if (d.strip >= length(d.did))
				err(n, 'strip', 'must leave at least one digit');
		}
		else if (d.dest == null)
			err(n, 'dest', 'is required for a single DID');
		let key = `${d.trunk ?? '*'}/${d.did}`;
		if (dids[key])
			err(n, 'did', 'is already defined');
		dids[key] = true;
	}

	for (let tf in model.timeframe)
		if (!length(tf.interval))
			err(tf['.name'], 'interval', 'is required');

	for (let ts in model.timeswitch)
		if (!tfs[ts.timeframe])
			err(ts['.name'], 'timeframe', `timeframe "${ts.timeframe}" does not exist`);
}

// Every destination option in the config: [ section, option, value ].
function all_dests(model) {
	let out = [];
	for (let t in model.trunk)
		if (t.inbound_dest != null)
			push(out, [ t['.name'], 'inbound_dest', t.inbound_dest ]);
	for (let c in model.caller_rule)
		if (c.action == 'dest' && c.dest != null)
			push(out, [ c['.name'], 'dest', c.dest ]);
	for (let d in model.did)
		if (d.dest != null && d.did_end == null)
			push(out, [ d['.name'], 'dest', d.dest ]);
	for (let ts in model.timeswitch) {
		push(out, [ ts['.name'], 'dest_in', ts.dest_in ]);
		push(out, [ ts['.name'], 'dest_out', ts.dest_out ]);
	}
	for (let list in [ model.ringgroup, model.ivr, model.ivr_action ])
		for (let x in list)
			for (let opt in [ 'dest_timeout', 'dest_empty', 'dest_fail' ])
				if (x[opt] != null)
					push(out, [ x['.name'], opt, x[opt] ]);
	for (let a in model.ivr_action)
		if (a.dest != null && a.type in [ 'if', 'if_time', 'goto' ])
			push(out, [ a['.name'], 'dest', a.dest ]);
	for (let o in model.ivr_option)
		push(out, [ o['.name'], 'dest', o.dest ]);
	return out;
}

// Jumps taken without waiting for the caller: time switches always, and
// an IVR's goto actions when nothing before them plays, waits or reads.
// A loop of these would spin forever.
function instant_jumps(model) {
	let out = {};
	for (let ts in model.timeswitch)
		out[`timeswitch:${ts['.name']}`] = [ ts.dest_in, ts.dest_out ];
	for (let ivr in model.ivr) {
		let key = `ivr:${ivr['.name']}`;
		out[key] = [];
		for (let a in model.ivr_action) {
			if (a.ivr != ivr['.name'])
				continue;
			if (a.type in [ 'play', 'wait', 'read_digits', 'pin', 'say_digits', 'say_number' ])
				break;
			if (a.type in [ 'goto', 'if', 'if_time' ])
				push(out[key], a.dest);
		}
	}
	return out;
}

function check_dests(model, err) {
	for (let x in all_dests(model)) {
		let d = parse_dest(x[2]);
		let msg = d.error ?? check_target(model, d);
		if (msg)
			err(x[0], x[1], msg);
	}

	// Refuse loops of jumps that never wait for the caller.
	let jumps = instant_jumps(model);
	for (let start in keys(jumps)) {
		let seen = {}, todo = [ start ];
		while (length(todo)) {
			let cur = pop(todo);
			if (seen[cur])
				continue;
			seen[cur] = true;
			for (let v in jumps[cur]) {
				let d = parse_dest(v);
				let next = `${d.kind}:${d.target}`;
				if (!jumps[next])
					continue;
				if (next == start) {
					err(split(start, ':')[1], null, 'destinations refer to each other in a loop');
					todo = [];
					break;
				}
				push(todo, next);
			}
		}
	}
}

export function semantic_checks(model, err, warn) {
	check_sip(model, err);
	check_phones(model, err);
	check_numbers(model, err);
	check_ringgroups(model, err, warn);
	check_ivrs(model, err);
	check_trunks(model, err, warn);
	check_routes(model, err);
	check_inbound(model, err);
	check_dests(model, err);

	let recorders = filter(model.phone, (p) => p.record != null && p.record != '0');
	if (length(recorders) && !model.modules?.recording)
		warn(recorders[0]['.name'], 'record', 'the yunapbx-recording package is not installed; calls are not recorded');
	else if (length(recorders) && model.settings.storage == null)
		warn('settings', 'storage', 'call recording needs storage; calls are not recorded');

	if (!length(model.trunk) && length(model.route))
		warn('route', null, 'routes have no trunk to use');
	if (model.settings.storage == null && length(filter(model.phone, (p) => p.voicemail)))
		warn('settings', 'storage', 'no storage set: voicemail and call history are lost on reboot');
};
