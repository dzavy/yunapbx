// SPDX-License-Identifier: GPL-2.0-or-later
//
// Status -> Telephony: real-time calls, phones, trunks, ring groups,
// conferences and parked calls, from yunapbx-live (ubus yunapbx.live).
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

function values(o) {
	return Object.keys(o || {}).map(function(k) { return o[k]; });
}

function summary(s) {
	var phones = values(s.phones);
	var online = phones.filter(function(p) { return p.state != 'offline'; }).length;
	var waiting = values(s.queues).reduce(function(n, q) { return n + q.waiting; }, 0);
	var tile = function(label, value) {
		return E('div', { 'style': 'flex:1;min-width:9em;padding:.6em 1em;border:1px solid rgba(128,128,128,.3);border-radius:4px' }, [
			E('div', { 'style': 'font-size:1.8em;font-weight:bold' }, String(value)),
			E('div', { 'style': 'opacity:.8' }, label)
		]);
	};
	return E('div', { 'style': 'display:flex;gap:1em;flex-wrap:wrap;margin-bottom:1em' }, [
		tile(_('Active calls'), s.calls.length),
		tile(_('Phones online'), '%d / %d'.format(online, phones.length)),
		tile(_('Callers waiting'), waiting),
		tile(_('Parked calls'), s.parked.length)
	]);
}

function render_snapshot(s) {
	if (!s || !s.connected)
		return E('div', { 'class': 'alert-message warning' },
			_('No connection to Asterisk: %s').format((s && s.error) || _('the yunapbx service is not running')));

	var out = [ summary(s) ];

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

	out.push(section(_('Phones'), table(
		[ _('Number'), _('Name'), _('State') ],
		values(s.phones).sort(function(a, b) { return a.number.localeCompare(b.number, undefined, { numeric: true }); })
			.map(function(p) { return [ p.number, p.label, state(p.state) ]; }),
		_('No phones'))));

	var trunks = Object.keys(s.trunks).map(function(n) { return s.trunks[n]; });
	out.push(section(_('Trunks'), table(
		[ _('Trunk'), _('Registration'), _('Calls') ],
		trunks.map(function(t) {
			var reg = (t.mode == 'register') ? (t.registration || _('Unknown'))
				: (t.mode == 'dongle') ? _('GSM modem') : _('IP trunk');
			return [ t.label, reg, String(t.calls) ];
		}),
		_('No trunks'))));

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
