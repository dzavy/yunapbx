// SPDX-License-Identifier: GPL-2.0-or-later
//
// Checks between options and sections that a per-option check cannot
// express: ranges, uniqueness, references and destination loops.
// Only run when every option passed its own check.
'use strict';

import { parse as parse_dest, check_target } from 'yunapbx.dest';
import { parse_interval } from 'yunapbx.timeframe';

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

	let s = model.settings;
	if (s.ext_min_len > s.ext_max_len)
		err('settings', 'ext_max_len', 'must be greater than or equal to ext_min_len');
}

function check_phones(model, err) {
	let s = model.settings;
	let routes = names(model.route);
	let seen = {};
	let emergency = {};
	for (let e in model.emergency)
		emergency[e.number] = true;

	for (let ph in model.phone) {
		let n = ph['.name'];
		let len = length(ph.number);
		if (len < s.ext_min_len || len > s.ext_max_len)
			err(n, 'number', `must have ${s.ext_min_len} to ${s.ext_max_len} digits (see settings)`);
		else if (seen[ph.number])
			err(n, 'number', `is already used by phone "${seen[ph.number]}"`);
		else if (emergency[ph.number])
			err(n, 'number', 'is an emergency number');
		seen[ph.number] = n;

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

function check_trunks(model, err) {
	for (let t in model.trunk) {
		let n = t['.name'];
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
	return out;
}

function check_dests(model, err) {
	for (let x in all_dests(model)) {
		let d = parse_dest(x[2]);
		let msg = d.error ?? check_target(model, d);
		if (msg)
			err(x[0], x[1], msg);
	}

	// Time switches may point to other time switches; refuse loops.
	let ts = names(model.timeswitch);
	for (let start in model.timeswitch) {
		let seen = {}, todo = [ start['.name'] ];
		while (length(todo)) {
			let cur = pop(todo);
			if (seen[cur])
				continue;
			seen[cur] = true;
			for (let v in [ ts[cur]?.dest_in, ts[cur]?.dest_out ]) {
				let d = parse_dest(v);
				if (d.kind != 'timeswitch')
					continue;
				if (d.target == start['.name']) {
					err(start['.name'], null, 'time switches refer to each other in a loop');
					todo = [];
					break;
				}
				push(todo, d.target);
			}
		}
	}
}

export function semantic_checks(model, err, warn) {
	check_sip(model, err);
	check_phones(model, err);
	check_trunks(model, err);
	check_routes(model, err);
	check_inbound(model, err);
	check_dests(model, err);

	if (!length(model.trunk) && length(model.route))
		warn('route', null, 'routes have no trunk to use');
	if (model.settings.storage == null && length(filter(model.phone, (p) => p.voicemail)))
		warn('settings', 'storage', 'no storage set: voicemail and call history are lost on reboot');
};
