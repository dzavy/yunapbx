// SPDX-License-Identifier: GPL-2.0-or-later
//
// Live state read from Asterisk's CLI (spec section 6): registrations,
// contacts, channels and the forward/DND state in AstDB. The parse_*
// functions are pure so they can be tested against captured CLI output.
'use strict';

import { rx } from 'yunapbx.asterisk';
import { parse_devices, dongles } from 'yunapbx.dongle';

export const FEATURE_KEYS = [ 'cfu', 'cfb', 'cfna', 'dnd' ];

function lines(out) {
	return split(out ?? '', '\n');
}

// "pjsip show contacts": { "<aor>": [ { uri, status, rtt_ms } ] }
export function parse_contacts(out) {
	let res = {};
	for (let l in lines(out)) {
		let m = match(l, /^ *Contact: +([^ \/<]+)\/([^ ]+) +[0-9a-f]+ +([A-Za-z]+) +([0-9.]+|nan)/);
		if (!m)
			continue;
		res[m[1]] ??= [];
		push(res[m[1]], {
			uri: m[2],
			status: m[3],
			rtt_ms: (m[4] == 'nan') ? null : +m[4],
		});
	}
	return res;
};

// "pjsip show registrations": { "<registration id>": { server, status } }
export function parse_registrations(out) {
	let res = {};
	for (let l in lines(out)) {
		let m = match(l, /^ ([^ \/<]+)\/([^ ]+) +[^ ]+ +([A-Za-z]+)/);
		if (m)
			res[m[1]] = { server: m[2], status: m[3] };
	}
	return res;
};

// "core show channels concise": one "!"-separated line per channel.
export function parse_channels(out) {
	let res = [];
	for (let l in lines(out)) {
		let f = split(l, '!');
		if (length(f) < 12)
			continue;
		push(res, {
			channel: f[0], context: f[1], exten: f[2], state: f[4],
			application: f[5], data: f[6], callerid: f[7],
			duration: int(f[11]), bridge: f[12] ?? '', uniqueid: f[13] ?? '',
		});
	}
	return res;
};

// "database show YUNA": { "<extension>": { cfu: "...", dnd: "1", ... } }
export function parse_features(out) {
	let res = {};
	for (let l in lines(out)) {
		let m = match(l, /^\/YUNA\/([a-z]+)\/([0-9]+) *: *([^ ]*)/);
		if (!m || !(m[1] in FEATURE_KEYS))
			continue;
		res[m[2]] ??= {};
		res[m[2]][m[1]] = m[3];
	}
	return res;
};

// Status of every enabled phone and trunk in the model.
export function status(bin, model) {
	let contacts = parse_contacts(rx(bin, 'pjsip show contacts').output);
	let regs = parse_registrations(rx(bin, 'pjsip show registrations').output);
	let features = parse_features(rx(bin, 'database show YUNA').output);
	let channels = parse_channels(rx(bin, 'core show channels concise').output);

	let phones = {};
	for (let ph in model.phone) {
		let c = contacts[ph.number] ?? [];
		phones[ph['.name']] = {
			number: ph.number,
			enabled: ph.enabled,
			registered: length(filter(c, (x) => x.status != 'Unavail' && x.status != 'Unknown')) > 0,
			contacts: c,
			features: features[ph.number] ?? {},
			calls: length(filter(channels, (ch) => index(ch.channel, `PJSIP/${ph.number}-`) == 0)),
		};
	}

	let devs = length(dongles(model)) ? parse_devices(rx(bin, 'dongle show devices').output) : {};
	let trunks = {};
	for (let t in model.trunk) {
		if (t.mode == 'dongle') {
			let d = devs[t['.name']];
			trunks[t['.name']] = {
				enabled: t.enabled,
				mode: t.mode,
				// null: chan_dongle has not found the modem (yet).
				device: d,
				calls: length(filter(channels, (ch) => index(ch.channel, `Dongle/${t['.name']}-`) == 0)),
			};
			continue;
		}
		let id = `trunk-${t['.name']}`;
		let c = contacts[id]?.[0];
		trunks[t['.name']] = {
			enabled: t.enabled,
			mode: t.mode,
			registration: (t.mode == 'register') ? (regs[id]?.status ?? 'Unknown') : null,
			reachable: c?.status ?? null,
			rtt_ms: c?.rtt_ms ?? null,
			calls: length(filter(channels, (ch) => index(ch.channel, `PJSIP/${id}-`) == 0)),
		};
	}

	return { phones: phones, trunks: trunks, channels: channels };
};

// Remove forward/DND state of an extension (all keys when key is null).
export function clear_feature(bin, number, key) {
	if (!match(number ?? '', /^[0-9]{2,6}$/))
		return { error: 'invalid extension' };
	if (key != null && !(key in FEATURE_KEYS))
		return { error: 'invalid feature' };
	for (let k in (key != null ? [ key ] : FEATURE_KEYS))
		rx(bin, `database del YUNA/${k} ${number}`);
	return { ok: true };
};
