// SPDX-License-Identifier: GPL-2.0-or-later
//
// Status -> Overview card: PBX state at a glance from yunapbx-live; the full
// view is Status -> Telephony. Hidden without permission (load fails).
'use strict';
'require baseclass';
'require rpc';

var callSnapshot = rpc.declare({
	object: 'yunapbx.live',
	method: 'snapshot'
});

function values(o) {
	return Object.keys(o || {}).map(function(k) { return o[k]; });
}

return baseclass.extend({
	title: _('Telephony'),

	load: function() {
		return callSnapshot();
	},

	render: function(s) {
		if (!s)
			return null;
		var link = E('a', { 'href': L.url('admin/status/telephony') }, _('Show calls'));
		if (!s.connected)
			return E('div', {}, [ E('p', {}, _('No connection to Asterisk: %s').format(s.error || '-')), link ]);

		var phones = values(s.phones);
		var online = phones.filter(function(p) { return p.state != 'offline'; }).length;
		var trunks = values(s.trunks).filter(function(t) { return t.mode == 'register'; });
		var registered = trunks.filter(function(t) { return t.registration == 'Registered'; }).length;
		var waiting = values(s.queues).reduce(function(n, q) { return n + q.waiting; }, 0);

		var rows = [
			[ _('Active calls'), String(s.calls.length) ],
			[ _('Phones online'), '%d / %d'.format(online, phones.length) ],
			[ _('Trunks registered'), trunks.length ? '%d / %d'.format(registered, trunks.length) : '-' ],
			[ _('Callers waiting'), String(waiting) ],
			[ _('Parked calls'), String(s.parked.length) ]
		];
		if (s.today)
			rows.push([ _('Calls today'), _('%d (%d not answered)').format(
				s.today.inbound + s.today.outbound + s.today.internal, s.today.unanswered) ]);
		// GSM modems: signal, or what is wrong.
		values(s.trunks).forEach(function(t) {
			if (t.gsm)
				rows.push([ t.label, (t.gsm.dbm != null)
					? '%s, %d dBm (%d/4)'.format(t.gsm.operator || t.gsm.state || '-', t.gsm.dbm, t.gsm.signal)
					: (t.gsm.state || '-') ]);
		});
		return E('div', {}, [
			E('table', { 'class': 'table' }, rows.map(function(r) {
				return E('tr', { 'class': 'tr' }, [
					E('td', { 'class': 'td left', 'width': '33%' }, r[0]),
					E('td', { 'class': 'td left' }, r[1])
				]);
			})),
			link
		]);
	}
});
