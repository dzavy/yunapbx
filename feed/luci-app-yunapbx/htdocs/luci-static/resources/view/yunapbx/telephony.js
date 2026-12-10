// SPDX-License-Identifier: GPL-2.0-or-later
//
// Status -> Telephony: real-time calls, phones, trunks, GSM modems, ring
// groups, conferences and parked calls, from yunapbx-live (ubus
// yunapbx.live).
'use strict';
'require view';
'require rpc';
'require poll';
'require dom';

var callSnapshot = rpc.declare({
	object: 'yunapbx.live',
	method: 'snapshot'
});

var STATES = {
	idle:      [ '#2e8540', _('Idle') ],
	inuse:     [ '#d96500', _('On a call') ],
	busy:      [ '#d96500', _('Busy') ],
	ringing:   [ '#1f6fd1', _('Ringing') ],
	hold:      [ '#7a4fbf', _('On hold') ],
	offline:   [ '#888888', _('Offline') ],
	talking:   [ '#d96500', _('Talking') ],
	dialing:   [ '#1f6fd1', _('Dialling') ],
	queue:     [ '#1f6fd1', _('Waiting in ring group') ],
	voicemail: [ '#7a4fbf', _('Voicemail') ],
	conference:[ '#2e8540', _('In conference') ],
	parked:    [ '#7a4fbf', _('Parked') ],
	ivr:       [ '#1f6fd1', _('In IVR menu') ],
	announcement: [ '#1f6fd1', _('Announcement') ],
	recording: [ '#7a4fbf', _('Recording') ],
	other:     [ '#888888', _('Other') ]
};

function state(s) {
	var st = STATES[s] || [ '#888888', s || '-' ];
	return E('span', { 'style': 'white-space:nowrap' }, [
		E('span', { 'style': 'color:%s'.format(st[0]) }, '● '), st[1]
	]);
}

function duration(secs) {
	secs = Math.max(0, Math.floor(secs));
	var h = Math.floor(secs / 3600), m = Math.floor(secs / 60) % 60, s = secs % 60;
	return (h ? h + ':' + ('0' + m).slice(-2) : m) + ':' + ('0' + s).slice(-2);
}

// Counts up between two snapshots (see tick()).
function timer(secs, down) {
	return E('span', { 'class': 'yuna-timer', 'data-secs': secs, 'data-down': down ? 1 : 0 }, duration(secs));
}

function party(p) {
	if (!p)
		return '-';
	var label = p.label || p.name;
	if (p.kind == 'parking')
		label = _('Parking');
	else if (p.kind == 'voicemail')
		label = _('Voicemail');
	if (label && p.number)
		return E('span', {}, [ label, ' ', E('small', { 'style': 'opacity:.7' }, p.number) ]);
	return label || p.number || '-';
}

function table(headers, rows, empty) {
	var t = E('table', { 'class': 'table' }, [
		E('tr', { 'class': 'tr table-titles' }, headers.map(function(h) {
			return E('th', { 'class': 'th' }, h);
		}))
	]);
	if (!rows.length)
		t.appendChild(E('tr', { 'class': 'tr placeholder' }, E('td', { 'class': 'td', 'colspan': headers.length }, E('em', {}, empty))));
	rows.forEach(function(r) {
		t.appendChild(E('tr', { 'class': 'tr' }, r.map(function(c) { return E('td', { 'class': 'td' }, c); })));
	});
	return t;
}

function section(title, content) {
	return E('div', { 'class': 'cbi-section' }, [ E('h3', {}, title), content ]);
}

var MUTED = 'opacity:.7';

// "3 d 4 h", "2 h 5 min", "7 min", "40 s".
function span_of(secs) {
	secs = Math.max(0, Math.floor(secs));
	var d = Math.floor(secs / 86400), h = Math.floor(secs / 3600) % 24, m = Math.floor(secs / 60) % 60;
	if (d) return _('%d d %d h').format(d, h);
	if (h) return _('%d h %d min').format(h, m);
	if (m) return _('%d min').format(m);
	return _('%d s').format(secs);
}

function latency(rtt) {
	return (rtt != null) ? '%.1f ms'.format(rtt) : '-';
}

// Reachability from qualify (OPTIONS): reachable, unreachable, unknown.
function reach(status) {
	if (status == 'reachable')
		return E('span', {}, [ E('span', { 'style': 'color:#2e8540' }, '● '), _('Reachable') ]);
	if (status == 'unreachable')
		return E('span', {}, [ E('span', { 'style': 'color:#c0392b' }, '● '), _('Unreachable') ]);
	return E('span', { 'style': MUTED }, _('Not checked'));
}

// Calls / capacity, with a bar when the capacity is known.
function usage(t) {
	if (!t.capacity)
		return String(t.calls);
	var color = (t.usage >= 100) ? '#c0392b' : (t.usage >= 75) ? '#d96500' : '#2e8540';
	return E('div', { 'style': 'min-width:8em' }, [
		E('div', {}, '%d / %d (%d %%)'.format(t.calls, t.capacity, t.usage)),
		E('div', { 'style': 'height:.4em;background:rgba(128,128,128,.25);border-radius:2px;margin-top:.2em' },
			E('div', { 'style': 'height:100%%;width:%d%%;background:%s;border-radius:2px'.format(Math.min(100, t.usage), color) }))
	]);
}

// Four bars, as on a phone.
function signal_bars(g) {
	var bars = [];
	for (var i = 1; i <= 4; i++)
		bars.push(E('span', { 'style': 'display:inline-block;width:.35em;margin-right:.12em;vertical-align:bottom;height:%.2fem;background:%s'
			.format(0.3 + i * 0.2, (g.rssi != null && i <= g.signal) ? '#2e8540' : 'rgba(128,128,128,.3)') }));
	return E('span', { 'style': 'white-space:nowrap', 'title': (g.rssi != null) ? 'RSSI %d'.format(g.rssi) : '' }, [
		E('span', { 'style': 'display:inline-block;height:1.1em' }, bars),
		' ', (g.dbm != null) ? '%d dBm'.format(g.dbm) : _('No signal')
	]);
}

function forwards(p) {
	var out = [];
	if (p.dnd)
		out.push(E('div', {}, _('Do not disturb')));
	var f = p.forward || {};
	if (f.always) out.push(E('div', {}, _('Forwards all calls to %s').format(f.always)));
	if (f.busy) out.push(E('div', {}, _('When busy to %s').format(f.busy)));
	if (f.noanswer) out.push(E('div', {}, _('When not answered to %s').format(f.noanswer)));
	return out.length ? E('div', {}, out) : '-';
}

function values(o) {
	return Object.keys(o || {}).map(function(k) { return o[k]; });
}

function summary(s) {
	var phones = values(s.phones);
	var online = phones.filter(function(p) { return p.state != 'offline'; }).length;
	var waiting = values(s.queues).reduce(function(n, q) { return n + q.waiting; }, 0);
	var tile = function(label, value, detail) {
		return E('div', { 'style': 'flex:1;min-width:9em;padding:.6em 1em;border:1px solid rgba(128,128,128,.3);border-radius:4px' }, [
			E('div', { 'style': 'font-size:1.8em;font-weight:bold' }, String(value)),
			E('div', { 'style': 'opacity:.8' }, label),
			detail ? E('div', { 'style': 'font-size:.85em;' + MUTED }, detail) : ''
		]);
	};
	var t = s.today;
	var today = t ? t.inbound + t.outbound + t.internal : null;
	return E('div', { 'style': 'display:flex;gap:1em;flex-wrap:wrap;margin-bottom:1em' }, [
		tile(_('Active calls'), s.calls.length),
		tile(_('Phones online'), '%d / %d'.format(online, phones.length)),
		tile(_('Callers waiting'), waiting),
		tile(_('Parked calls'), s.parked.length),
		t ? tile(_('Calls today'), today,
			_('%d in, %d out, %d internal; %d not answered').format(t.inbound, t.outbound, t.internal, t.unanswered)) : ''
	]);
}

// Asterisk version, uptime, last reload.
function pbx_line(s) {
	var p = s.pbx || {}, parts = [];
	if (p.version)
		parts.push(_('Asterisk %s').format(p.version));
	if (p.started)
		parts.push(_('running for %s').format(span_of(s.time - p.started)));
	if (p.reloaded && p.reloaded > p.started)
		parts.push(_('configuration loaded %s ago').format(span_of(s.time - p.reloaded)));
	if (p.processed != null)
		parts.push(_('%d calls since start').format(p.processed));
	// Counting started after midnight (the service was installed today).
	if (s.today) {
		var since = new Date(s.today.since * 1000);
		if (since - new Date(since.getFullYear(), since.getMonth(), since.getDate()) > 60000)
			parts.push(_('calls today counted since %s').format(since.toLocaleTimeString()));
	}
	return parts.length ? E('p', { 'style': MUTED }, parts.join(' · ')) : '';
}

// Whether the phone list is unfolded; kept across refreshes.
var phones_open = false;

function phones_section(s) {
	var phones = values(s.phones).sort(function(a, b) { return a.number.localeCompare(b.number, undefined, { numeric: true }); });
	var online = phones.filter(function(p) { return p.state != 'offline'; }).length;
	var busy = phones.filter(function(p) { return [ 'inuse', 'busy', 'ringing', 'hold' ].indexOf(p.state) >= 0; }).length;
	var dnd = phones.filter(function(p) { return p.dnd; }).length;
	var fwd = phones.filter(function(p) { return p.forward; }).length;
	var line = [ _('%d of %d registered').format(online, phones.length) ];
	if (busy) line.push(_('%d on a call').format(busy));
	if (dnd) line.push(_('%d do not disturb').format(dnd));
	if (fwd) line.push(_('%d forwarding').format(fwd));

	var rows = phones.map(function(p) {
		var c = p.contacts || [];
		var first = c[0] || {};
		return [
			p.number, p.label, state(p.state),
			c.length ? E('div', {}, c.map(function(x) {
				return E('div', {}, [ x.address || '-', x.user_agent ? E('div', { 'style': MUTED }, x.user_agent) : '' ]);
			})) : '-',
			first.status ? E('div', {}, [ reach(first.status), first.rtt != null ? E('div', { 'style': MUTED }, latency(first.rtt)) : '' ]) : '-',
			forwards(p)
		];
	});

	var details = E('details', { 'class': 'cbi-section' }, [
		E('summary', { 'style': 'cursor:pointer' }, [
			E('h3', { 'style': 'display:inline' }, _('Phones')), ' ',
			E('span', { 'style': MUTED }, line.join(', '))
		]),
		table([ _('Number'), _('Name'), _('State'), _('Address'), _('Connection'), _('Do not disturb / forwarding') ], rows, _('No phones'))
	]);
	if (phones_open)
		details.setAttribute('open', '');
	details.addEventListener('toggle', function() { phones_open = details.open; });
	return details;
}

function render_snapshot(s) {
	if (!s || !s.connected)
		return E('div', { 'class': 'alert-message warning' },
			_('No connection to Asterisk: %s').format((s && s.error) || _('the yunapbx service is not running')));

	var out = [ summary(s), pbx_line(s) ];

	out.push(section(_('Active calls'), table(
		[ _('From'), _('To'), _('State'), _('Duration') ],
		s.calls.map(function(c) { return [ party(c.from), party(c.to), state(c.state), timer(c.duration) ]; }),
		_('No calls'))));

	var queues = values(s.queues);
	if (queues.length)
		out.push(section(_('Ring groups'), table(
			[ _('Ring group'), _('Waiting'), _('Members'), _('Callers'), _('Answered / abandoned') ],
			queues.map(function(q) {
				return [
					party({ label: q.label, number: q.number }),
					String(q.waiting),
					E('span', {}, q.members.map(function(m) {
						return E('div', {}, [ m.label, m.paused ? ' (' + _('paused') + ')' : '', ': ', state(m.state) ]);
					})),
					E('span', {}, q.callers.map(function(c) {
						return E('div', {}, [ '%d. '.format(c.position), c.name || c.number || _('Unknown'), ' ', timer(c.wait) ]);
					})),
					'%d / %d'.format(q.completed, q.abandoned)
				];
			}), '')));

	var confs = values(s.conferences);
	if (confs.length)
		out.push(section(_('Conferences'), table(
			[ _('Conference'), _('Participants'), _('Locked') ],
			confs.map(function(c) { return [ party({ label: c.label, number: c.number }), String(c.members), c.locked ? _('yes') : _('no') ]; }),
			'')));

	if (s.parked.length)
		out.push(section(_('Parked calls'), table(
			[ _('Space'), _('Caller'), _('Parked for'), _('Returns in') ],
			s.parked.map(function(p) { return [ p.space, p.name || p.number || _('Unknown'), timer(p.duration), timer(p.timeout, true) ]; }),
			'')));

	var trunks = Object.keys(s.trunks).map(function(n) { return s.trunks[n]; })
		.filter(function(t) { return t.enabled !== false; });
	out.push(section(_('Trunks'), table(
		[ _('Trunk'), _('Status'), _('Calls'), _('Latency') ],
		trunks.map(function(t) {
			var st;
			if (t.mode == 'dongle')
				st = (t.gsm && t.gsm.state) || _('GSM modem');
			else if (t.mode == 'register')
				st = E('div', {}, [ t.registration || _('Unknown'),
					t.status ? E('div', { 'style': MUTED }, reach(t.status)) : '' ]);
			else
				st = reach(t.status);
			return [ t.label, st, usage(t), (t.mode == 'dongle') ? '-' : latency(t.rtt) ];
		}),
		_('No trunks'))));

	var modems = trunks.filter(function(t) { return t.gsm; });
	if (modems.length)
		out.push(section(_('GSM modems'), table(
			[ _('Trunk'), _('State'), _('Operator'), _('Network'), _('Signal'), _('Modem') ],
			modems.map(function(t) {
				var g = t.gsm;
				return [
					E('span', {}, [ t.label, g.number ? E('div', { 'style': MUTED }, g.number) : '' ]),
					E('span', {}, [ g.state || '-', g.registration ? E('div', { 'style': MUTED }, g.registration) : '' ]),
					g.operator || '-',
					[ g.mode, g.submode ].filter(function(x) { return x; }).join(' / ') || '-',
					signal_bars(g),
					[ g.manufacturer, g.model ].filter(function(x) { return x; }).join(' ') || '-'
				];
			}), '')));

	// Phones last and folded away: there can be many.
	out.push(phones_section(s));

	return E('div', {}, out);
}

return view.extend({
	fetched: 0,

	load: function() {
		return callSnapshot().catch(function(e) { return { connected: false, error: e.message }; });
	},

	update: function(s) {
		this.fetched = Date.now();
		dom.content(this.container, render_snapshot(s));
	},

	// Advance the durations shown since the last snapshot.
	tick: function() {
		var elapsed = (Date.now() - this.fetched) / 1000;
		this.container.querySelectorAll('.yuna-timer').forEach(function(n) {
			var secs = +n.getAttribute('data-secs');
			n.textContent = duration(n.getAttribute('data-down') == '1' ? secs - elapsed : secs + elapsed);
		});
	},

	render: function(s) {
		this.container = E('div', { 'id': 'yunapbx-telephony' });
		this.update(s);
		poll.add(L.bind(function() {
			return this.load().then(L.bind(this.update, this));
		}, this), 2);
		window.setInterval(L.bind(this.tick, this), 1000);
		return E('div', {}, [
			E('h2', {}, _('Telephony')),
			E('div', { 'class': 'cbi-map-descr' }, _('Calls and PBX state in real time.')),
			this.container
		]);
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});
