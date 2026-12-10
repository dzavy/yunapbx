// SPDX-License-Identifier: GPL-2.0-or-later
//
// Real-time state for Status -> Telephony, built by yunapbx-live from AMI
// list actions (ami.uc) and the configuration model. build() is pure: the
// lists are the events each query returned.
'use strict';

// [ key, action, fields, single ]: what yunapbx-live asks after each burst
// of events (and every few seconds, for what changes without events:
// round-trip times, signal strength). single: the answer is one response,
// not a list of events.
export function queries(m) {
	let q = [
		[ 'channels',      'CoreShowChannels' ],
		[ 'queues',        'QueueStatus' ],
		[ 'rooms',         'ConfbridgeListRooms' ],
		[ 'parked',        'ParkedCalls' ],
		[ 'hints',         'ExtensionStateList' ],
		[ 'registrations', 'PJSIPShowRegistrationsOutbound' ],
		[ 'contacts',      'PJSIPShowContacts' ],
		[ 'db',            'DBGetTree', { Family: 'YUNA' } ],
		[ 'core',          'CoreStatus', null, true ],
		[ 'settings',      'CoreSettings', null, true ],
	];
	let dongle = false;
	for (let t in (m?.trunk ?? [])) {
		if (!t.enabled)
			continue;
		if (t.mode == 'dongle')
			dongle = true;
		else
			// The trunk's contact (static, so not in PJSIPShowContacts).
			push(q, [ `endpoint:${t['.name']}`, 'PJSIPShowEndpoint', { Endpoint: `trunk-${t['.name']}` } ]);
	}
	if (dongle)
		push(q, [ 'dongles', 'DongleShowDevices' ]);
	return q;
};

// Events that are answers to our own queries never trigger a new query
// (they carry our ActionID); these never change what the page shows.
const QUIET_EVENTS = {
	FullyBooted: true, SuccessfulAuth: true, ChallengeSent: true,
	RTCPSent: true, RTCPReceived: true, VarSet: true, Newexten: true,
};

export function interesting(msg) {
	return msg.Event != null && msg.ActionID == null && !QUIET_EVENTS[msg.Event];
};

// "Status" of ExtensionStatus (a bit field).
function phone_state(code) {
	code = int(code);
	if (code < 0 || code == 4) return 'offline';
	if (code & 8) return 'ringing';
	if (code & 16) return 'hold';
	if (code & 2) return 'busy';
	if (code & 1) return 'inuse';
	return 'idle';
}

// QueueMember "Status": AST_DEVICE_* values.
const MEMBER_STATE = [ 'unknown', 'idle', 'inuse', 'busy', 'invalid', 'offline', 'ringing', 'ringing', 'hold' ];

function seconds(hms) {
	let m = match(hms ?? '', /^([0-9]+):([0-9]{2}):([0-9]{2})$/);
	return m ? int(m[1]) * 3600 + int(m[2]) * 60 + int(m[3]) : int(hms ?? 0) || 0;
}

// Placeholders Asterisk uses for "no number" ("s": the start extension of
// a subroutine).
function value(v) {
	return (v == null || v in [ '', '<unknown>', 'unknown', 's' ]) ? null : v;
}

// The number a Dial() called through a trunk: PJSIP/<number>@trunk-x,
// Dongle/<trunk>/<number>.
function dialled(ch) {
	if (ch.Application != 'Dial')
		return null;
	let m = match(ch.ApplicationData ?? '', /^PJSIP\/([^@&,]+)@trunk-/) ??
		match(ch.ApplicationData ?? '', /^Dongle\/[^\/&,]+\/([^&,]+)/);
	return m ? m[1] : null;
}

// Qualify result of a contact: reachable, unreachable or null (not
// qualified), and the round trip in ms.
function health(c) {
	let st = { Reachable: 'reachable', Unreachable: 'unreachable' }[c.Status] ?? null;
	let us = match(c.RoundtripUsec ?? '', /^[0-9]+$/) ? int(c.RoundtripUsec) : null;
	return { status: st, rtt: (st == 'reachable' && us != null) ? int((us + 50) / 100) / 10.0 : null };
}

// chan_dongle's RSSI: "17, -79 dBm" (the modem's 0..31 scale; 99 unknown).
// signal: 0..4 bars.
function gsm_signal(text) {
	let m = match(text ?? '', /^([0-9]+)/);
	let rssi = m ? int(m[1]) : null;
	if (rssi == null || rssi > 31)
		return { rssi: null, dbm: null, signal: 0 };
	let bars = (rssi < 2) ? 0 : (rssi < 10) ? 1 : (rssi < 15) ? 2 : (rssi < 20) ? 3 : 4;
	return { rssi: rssi, dbm: -113 + 2 * rssi, signal: bars };
}

// A date and time from CoreStatus (local time) as a Unix time.
function epoch(date, tm) {
	let d = match(date ?? '', /^([0-9]{4})-([0-9]{2})-([0-9]{2})$/);
	let t = match(tm ?? '', /^([0-9]{2}):([0-9]{2}):([0-9]{2})$/);
	if (!d || !t)
		return null;
	return timelocal({ year: int(d[1]), mon: int(d[2]), mday: int(d[3]),
		hour: int(t[1]), min: int(t[2]), sec: int(t[3]) });
}

// Who is behind a channel: { kind: phone|trunk|other, id, label }.
function party_of(idx, channel) {
	let m = match(channel, /^PJSIP\/(.+)-[0-9a-f]+$/);
	if (m) {
		let t = match(m[1], /^trunk-(.+)$/);
		if (t && idx.trunk[t[1]])
			return { kind: 'trunk', id: t[1], label: idx.trunk[t[1]].name };
		let ph = idx.phone[m[1]];
		if (ph)
			return { kind: 'phone', id: ph['.name'], label: ph.name, number: ph.number };
	}
	m = match(channel, /^Dongle\/([^-]+)-/);
	if (m && idx.trunk[m[1]])
		return { kind: 'trunk', id: m[1], label: idx.trunk[m[1]].name };
	return { kind: match(channel, /^Local\//) ? 'local' : 'other', id: null, label: null };
}

// What the caller is doing while not talking to anyone, by the dialplan
// application of its channel.
const ACTIVITY = {
	Queue: 'queue', VoiceMail: 'voicemail', VoiceMailMain: 'voicemail',
	ConfBridge: 'conference', Park: 'parked',
	BackGround: 'ivr', Background: 'ivr', Read: 'ivr', WaitExten: 'ivr',
	Playback: 'announcement', Record: 'recording',
};

function first_arg(data) {
	return split(data ?? '', ',')[0];
}

// The destination of a caller in an application: ring group, conference,
// parking space or mailbox.
function app_target(idx, ch) {
	let arg = first_arg(ch.ApplicationData);
	switch (ch.Application) {
	case 'Queue':
		let rg = idx.rg[arg];
		return rg ? { kind: 'ringgroup', id: rg['.name'], label: rg.name, number: rg.number } : null;
	case 'ConfBridge':
		let c = idx.conf[arg];
		return c ? { kind: 'conference', id: c['.name'], label: c.name, number: c.number } : null;
	case 'Park':
		return { kind: 'parking', id: null, label: null, number: idx.parked[ch.Uniqueid] };
	case 'VoiceMail':
		return { kind: 'voicemail', id: null, label: null, number: split(arg, '@')[0] || null };
	}
	return null;
}

function build_calls(idx, channels) {
	let by_call = {}, order = [];
	for (let c in channels) {
		let id = c.Linkedid ?? c.Uniqueid;
		if (!by_call[id]) {
			by_call[id] = [];
			push(order, id);
		}
		push(by_call[id], c);
	}
	let calls = [];
	for (let id in order) {
		let chans = by_call[id];
		let first = filter(chans, (c) => c.Uniqueid == id)[0] ?? chans[0];
		let real = filter(chans, (c) => party_of(idx, c.Channel).kind != 'local');
		// Only Local channels (e.g. originated calls): the one running an
		// application tells what is happening.
		let origin = filter(real, (c) => c === first)[0] ?? real[0] ??
			filter(chans, (c) => ACTIVITY[c.Application])[0] ?? first;
		let others = filter(real, (c) => c !== origin);
		let from = party_of(idx, origin.Channel);
		let duration = 0;
		for (let c in chans)
			duration = max(duration, seconds(c.Duration));

		let state, to = null;
		let bridged = filter(real, (c) => c.ChannelStateDesc == 'Up' && value(c.BridgeId));
		if (length(others) && length(bridged) >= 2 && length(filter(bridged, (c) => c === origin))) {
			state = 'talking';
			to = party_of(idx, filter(bridged, (c) => c !== origin)[0].Channel);
		}
		else if (ACTIVITY[origin.Application]) {
			state = ACTIVITY[origin.Application];
			to = app_target(idx, origin);
		}
		else if (length(filter(others, (c) => c.ChannelStateDesc in [ 'Ring', 'Ringing' ])) ||
		         origin.Application in [ 'Dial', 'AppDial' ]) {
			state = 'ringing';
		}
		else
			state = 'dialing';
		if (!to && length(others))
			to = party_of(idx, others[0].Channel);
		// Dialling out before the trunk channel exists.
		if (!to) {
			let data = (origin.Application == 'Dial') ? (origin.ApplicationData ?? '') : '';
			let t = match(data, /^PJSIP\/[^@&,]+@trunk-([^&,]+)/) ?? match(data, /^Dongle\/([^\/&,]+)/);
			if (t && idx.trunk[t[1]])
				to = { kind: 'trunk', id: t[1], label: idx.trunk[t[1]].name };
		}

		// The number called: what the target is known as, else the
		// caller's connected line, else the extension it is in.
		let to_number = to?.number ?? dialled(origin);
		if (to_number == null) {
			to_number = value(origin.ConnectedLineNum);
			if (to_number == null || to_number == value(origin.CallerIDNum))
				to_number = (value(origin.Exten) != 's') ? value(origin.Exten) : null;
		}

		push(calls, {
			id: id,
			duration: duration,
			state: state,
			from: {
				kind: from.kind, id: from.id, label: from.label,
				number: value(origin.CallerIDNum), name: value(origin.CallerIDName),
			},
			to: {
				kind: to?.kind ?? null, id: to?.id ?? null, label: to?.label ?? null,
				number: to_number,
			},
		});
	}
	return sort(calls, (a, b) => b.duration - a.duration);
}

// Call counters for the statistics (yunapbx-statistics). A call is counted
// when it ends, with what was known of it at any time: its direction
// (inbound when it came from a trunk, outbound when it went to one), the
// trunk and whether someone answered it (talked to a person: not
// voicemail or an announcement). totals: { inbound, outbound, internal,
// answered, unanswered, trunk: { <name>: { inbound, outbound } } };
// active: { <call id>: what is known so far }, kept between rounds. Calls
// shorter than a round of queries (about a second) are not seen. totals
// can also be a list of such counters, all counted alike.
export function tally(totals, active, calls) {
	let seen = {};
	for (let c in calls) {
		seen[c.id] = true;
		let a = active[c.id] ??= { direction: 'internal', trunk: null, answered: false };
		if (c.from.kind == 'trunk') {
			a.direction = 'inbound';
			a.trunk = c.from.id;
		}
		else if (c.to.kind == 'trunk' && a.direction == 'internal') {
			a.direction = 'outbound';
			a.trunk = c.to.id;
		}
		if (c.state == 'talking')
			a.answered = true;
	}
	for (let id, a in active) {
		if (seen[id])
			continue;
		delete active[id];
		for (let tot in (type(totals) == 'array' ? totals : [ totals ])) {
			tot[a.direction] = (tot[a.direction] ?? 0) + 1;
			if (a.answered)
				tot.answered = (tot.answered ?? 0) + 1;
			else
				tot.unanswered = (tot.unanswered ?? 0) + 1;
			if (a.trunk) {
				tot.trunk ??= {};
				let t = tot.trunk[a.trunk] ??= { inbound: 0, outbound: 0 };
				t[a.direction]++;
			}
		}
	}
	return totals;
};

// m: validated model; lists: { <queries() key>: [ events ] }.
export function build(m, lists, now) {
	let idx = { phone: {}, trunk: {}, rg: {}, conf: {}, parked: {} };
	for (let p in (lists.parked ?? []))
		idx.parked[p.ParkeeUniqueid] = p.ParkingSpace;
	for (let ph in m.phone)
		if (ph.enabled)
			idx.phone[ph.number] = ph;
	for (let t in m.trunk)
		idx.trunk[t['.name']] = t;
	for (let rg in m.ringgroup)
		idx.rg[`rg-${rg['.name']}`] = rg;
	for (let c in m.conference)
		idx.conf[c['.name']] = c;

	let channels = lists.channels ?? [];
	let calls = build_calls(idx, channels);

	// Phones: device state through the dialplan hints in yuna-int.
	let phones = {};
	for (let n, ph in idx.phone)
		phones[ph['.name']] = {
			number: n, label: ph.name, state: 'offline',
			contacts: [], dnd: false, forward: null,
		};
	for (let h in (lists.hints ?? [])) {
		let ph = (h.Context == 'yuna-int') ? idx.phone[h.Exten] : null;
		if (ph)
			phones[ph['.name']].state = phone_state(h.Status);
	}
	// Registrations (the endpoint of a phone is its number).
	for (let c in (lists.contacts ?? [])) {
		let ph = (c.Event == 'ContactList') ? idx.phone[c.Endpoint] : null;
		if (!ph)
			continue;
		let h = health(c);
		let exp = int(c.ExpirationTime);
		push(phones[ph['.name']].contacts, {
			address: value(c.ViaAddr) ? `${c.ViaAddr}${value(c.ViaPort) ? ':' + c.ViaPort : ''}` : null,
			user_agent: value(c.UserAgent),
			status: h.status, rtt: h.rtt,
			expires: (exp > 0 && now) ? max(0, exp - now) : null,
		});
	}
	// Do not disturb and call forwarding: AstDB YUNA/<dnd|cfu|cfb|cfna>/<number>.
	const FORWARD = { cfu: 'always', cfb: 'busy', cfna: 'noanswer' };
	for (let e in (lists.db ?? [])) {
		let k = match(e.Key ?? '', /^\/YUNA\/(dnd|cfu|cfb|cfna)\/(.+)$/);
		let ph = k ? idx.phone[k[2]] : null;
		if (!ph)
			continue;
		let p = phones[ph['.name']];
		if (k[1] == 'dnd')
			p.dnd = true;
		else if (value(e.Val)) {
			p.forward ??= {};
			p.forward[FORWARD[k[1]]] = e.Val;
		}
	}

	// Trunks: registration (register mode) and calls on them.
	let trunks = {};
	for (let name, t in idx.trunk)
		trunks[name] = {
			label: t.name, mode: t.mode ?? 'register',
			enabled: t.enabled != false,
			registration: null, calls: 0,
			// max_calls; a GSM modem carries one call.
			capacity: (t.mode == 'dongle') ? 1 : (t.max_calls ?? null),
			usage: null,
			status: null, rtt: null,
		};
	for (let key, list in lists) {
		let t = match(key, /^endpoint:(.+)$/);
		if (!t || !trunks[t[1]])
			continue;
		for (let e in list)
			if (e.Event == 'ContactStatusDetail') {
				let h = health(e);
				trunks[t[1]].status = h.status;
				trunks[t[1]].rtt = h.rtt;
			}
	}
	for (let d in (lists.dongles ?? [])) {
		if (d.Event != 'DongleDeviceEntry' || !trunks[d.Device])
			continue;
		// No modem, no signal (chan_dongle still says 0).
		let sig = gsm_signal((d.State == 'Not connected') ? null : d.RSSI);
		trunks[d.Device].gsm = {
			state: value(d.State),
			registration: (d.GSMRegistrationStatus == 'Unknown') ? null : value(d.GSMRegistrationStatus),
			operator: (d.ProviderName == 'NONE') ? null : value(d.ProviderName),
			mode: (d.Mode == 'No Service') ? null : value(d.Mode),
			submode: (d.Submode == 'No service') ? null : value(d.Submode),
			rssi: sig.rssi, dbm: sig.dbm, signal: sig.signal,
			voice: d.Voice == 'Yes', sms: d.SMS == 'Yes',
			manufacturer: value(d.Manufacturer), model: value(d.Model),
			number: (d.SubscriberNumber == 'Unknown') ? null : value(d.SubscriberNumber),
		};
	}
	for (let r in (lists.registrations ?? [])) {
		// The list also has AuthDetail events (same ObjectName, no Status).
		if (r.Event != 'OutboundRegistrationDetail')
			continue;
		let t = match(r.ObjectName ?? '', /^trunk-(.+)$/);
		if (t && trunks[t[1]])
			trunks[t[1]].registration = r.Status;
	}
	for (let c in channels) {
		let p = party_of(idx, c.Channel);
		if (p.kind == 'trunk')
			trunks[p.id].calls++;
	}
	for (let name, t in trunks)
		if (t.capacity)
			t.usage = min(100, int((t.calls * 100 + int(t.capacity / 2)) / t.capacity));

	// Ring groups (queues rg-<name>): members and waiting callers.
	let queues = {};
	for (let e in (lists.queues ?? [])) {
		let rg = idx.rg[e.Queue];
		if (!rg)
			continue;
		let q = queues[rg['.name']] ??= {
			number: rg.number, label: rg.name,
			waiting: 0, completed: 0, abandoned: 0, holdtime: 0,
			members: [], callers: [],
		};
		if (e.Event == 'QueueParams') {
			q.waiting = int(e.Calls);
			q.completed = int(e.Completed);
			q.abandoned = int(e.Abandoned);
			q.holdtime = int(e.Holdtime);
		}
		else if (e.Event == 'QueueMember')
			push(q.members, {
				label: e.Name ?? e.MemberName,
				state: MEMBER_STATE[int(e.Status)] ?? 'unknown',
				in_call: e.InCall == '1',
				paused: e.Paused == '1',
			});
		else if (e.Event == 'QueueEntry')
			push(q.callers, {
				position: int(e.Position),
				number: value(e.CallerIDNum), name: value(e.CallerIDName),
				wait: int(e.Wait),
			});
	}

	let conferences = {};
	for (let r in (lists.rooms ?? [])) {
		let c = idx.conf[r.Conference];
		if (c)
			conferences[r.Conference] = {
				number: c.number, label: c.name,
				members: int(r.Parties), locked: r.Locked == 'Yes',
			};
	}

	let parked = [];
	for (let p in (lists.parked ?? []))
		push(parked, {
			space: p.ParkingSpace, lot: p.Parkinglot,
			number: value(p.ParkeeCallerIDNum), name: value(p.ParkeeCallerIDName),
			duration: int(p.ParkingDuration), timeout: int(p.ParkingTimeout),
		});
	parked = sort(parked, (a, b) => int(a.space) - int(b.space));

	// Asterisk itself.
	let core = (lists.core ?? [])[0] ?? {}, settings = (lists.settings ?? [])[0] ?? {};
	let pbx = {
		version: value(settings.AsteriskVersion),
		started: epoch(core.CoreStartupDate, core.CoreStartupTime),
		reloaded: epoch(core.CoreReloadDate, core.CoreReloadTime),
		processed: (core.CoreProcessedCalls != null) ? int(core.CoreProcessedCalls) : null,
	};

	return {
		time: now,
		pbx: pbx,
		calls: calls,
		phones: phones,
		trunks: trunks,
		queues: queues,
		conferences: conferences,
		parked: parked,
	};
};
