// SPDX-License-Identifier: GPL-2.0-or-later
// SMS and USSD through GSM dongles (yunapbx-dongle).
'use strict';
'require view';
'require rpc';
'require ui';
'require uci';
'require dom';
'require poll';
'require yunapbx.common as common';

var callSmsList = rpc.declare({
	object: 'yunapbx',
	method: 'sms_list',
	params: [ 'limit' ]
});

var callSmsSend = rpc.declare({
	object: 'yunapbx',
	method: 'sms_send',
	params: [ 'trunk', 'kind', 'number', 'text' ]
});

function when(t) {
	var d = new Date(t * 1000);
	return '%04d-%02d-%02d %02d:%02d'.format(d.getFullYear(), d.getMonth() + 1, d.getDate(), d.getHours(), d.getMinutes());
}

return view.extend({
	handleSaveApply: null,
	handleSave: null,
	handleReset: null,

	messages: [],
	trunks: [],

	load: function() {
		return Promise.all([
			uci.load('yunapbx'),
			callSmsList(200).catch(function() { return {}; })
		]);
	},

	trunkName: function(id) {
		for (var i = 0; i < this.trunks.length; i++)
			if (this.trunks[i]['.name'] == id)
				return this.trunks[i].name || id;
		return id;
	},

	renderTable: function() {
		var table = E('table', { 'class': 'table', 'id': 'yunapbx-sms-table' }, [
			E('tr', { 'class': 'tr table-titles' }, [
				E('th', { 'class': 'th' }, _('Time')),
				E('th', { 'class': 'th' }, _('Modem')),
				E('th', { 'class': 'th' }, _('Direction')),
				E('th', { 'class': 'th' }, _('Number')),
				E('th', { 'class': 'th' }, _('Message'))
			])
		]);
		this.messages.forEach(L.bind(function(m) {
			var dir = (m.dir == 'in') ? _('Received') : _('Sent');
			if (m.kind == 'ussd')
				dir = (m.dir == 'in') ? _('USSD reply') : _('USSD request');
			table.appendChild(E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td', 'style': 'white-space:nowrap' }, when(m.time)),
				E('td', { 'class': 'td' }, this.trunkName(m.trunk)),
				E('td', { 'class': 'td' }, dir),
				E('td', { 'class': 'td' }, m.number || '-'),
				E('td', { 'class': 'td', 'style': 'white-space:pre-wrap' }, m.text)
			]));
		}, this));
		if (!this.messages.length)
			table.appendChild(E('tr', { 'class': 'tr placeholder' }, E('td', { 'class': 'td' }, E('em', {}, _('No messages')))));
		return table;
	},

	refresh: function() {
		return callSmsList(200).then(L.bind(function(r) {
			if (!r || !r.messages)
				return;
			this.messages = r.messages;
			var old = document.getElementById('yunapbx-sms-table');
			if (old)
				old.parentNode.replaceChild(this.renderTable(), old);
		}, this)).catch(function() {});
	},

	handleSend: function(kind) {
		var trunk = document.getElementById('yunapbx-sms-trunk').value;
		var number = kind == 'sms' ? document.getElementById('yunapbx-sms-number').value.trim() : null;
		var text = document.getElementById(kind == 'sms' ? 'yunapbx-sms-text' : 'yunapbx-sms-ussd').value;
		if (kind == 'ussd')
			text = text.trim();
		return callSmsSend(trunk, kind, number, text).then(L.bind(function(r) {
			if (!r || r.error) {
				ui.addNotification(null, E('p', (r && r.error) || _('Sending failed')), 'error');
				return;
			}
			ui.addNotification(null, E('p', kind == 'sms' ? _('The message was queued for sending.') : _('The request was sent; the reply appears below.')), 'info');
			if (kind == 'sms')
				document.getElementById('yunapbx-sms-text').value = '';
			return this.refresh();
		}, this));
	},

	render: function(data) {
		this.messages = (data[1] && data[1].messages) || [];
		this.trunks = uci.sections('yunapbx', 'trunk').filter(function(t) {
			return t.mode == 'dongle' && t.enabled != '0';
		});

		var body = [
			E('h2', {}, _('SMS')),
			E('p', { 'class': 'cbi-map-descr' },
				_('Text messages and USSD requests through the GSM modems set up on the <a href="%s">trunks page</a>.')
					.format(L.url('admin/services/yunapbx/trunks')))
		];

		if (!this.trunks.length) {
			body.push(E('p', {}, E('em', {}, _('No GSM modem trunk is enabled.'))));
		}
		else {
			var select = E('select', { 'id': 'yunapbx-sms-trunk', 'class': 'cbi-input-select' },
				this.trunks.map(function(t) { return E('option', { 'value': t['.name'] }, t.name || t['.name']); }));
			body.push(E('div', { 'class': 'cbi-section' }, [
				E('div', { 'class': 'cbi-value' }, [
					E('label', { 'class': 'cbi-value-title', 'for': 'yunapbx-sms-trunk' }, _('Modem')),
					E('div', { 'class': 'cbi-value-field' }, select)
				]),
				E('div', { 'class': 'cbi-value' }, [
					E('label', { 'class': 'cbi-value-title', 'for': 'yunapbx-sms-number' }, _('Number')),
					E('div', { 'class': 'cbi-value-field' }, E('input', {
						'id': 'yunapbx-sms-number', 'type': 'text', 'class': 'cbi-input-text', 'placeholder': '+420777000111'
					}))
				]),
				E('div', { 'class': 'cbi-value' }, [
					E('label', { 'class': 'cbi-value-title', 'for': 'yunapbx-sms-text' }, _('Message')),
					E('div', { 'class': 'cbi-value-field' }, [
						E('textarea', { 'id': 'yunapbx-sms-text', 'rows': 3, 'maxlength': 1000, 'style': 'width:100%' }),
						E('div', { 'class': 'cbi-value-description' }, _('Line breaks are sent as spaces.'))
					])
				]),
				E('div', { 'class': 'cbi-value' }, [
					E('label', { 'class': 'cbi-value-title' }),
					E('div', { 'class': 'cbi-value-field' }, E('button', {
						'class': 'btn cbi-button-action',
						'click': ui.createHandlerFn(this, 'handleSend', 'sms')
					}, _('Send SMS')))
				]),
				E('div', { 'class': 'cbi-value' }, [
					E('label', { 'class': 'cbi-value-title', 'for': 'yunapbx-sms-ussd' }, _('USSD code')),
					E('div', { 'class': 'cbi-value-field' }, [
						E('input', { 'id': 'yunapbx-sms-ussd', 'type': 'text', 'class': 'cbi-input-text', 'placeholder': '*100#', 'style': 'width:10em' }),
						' ',
						E('button', {
							'class': 'btn cbi-button',
							'click': ui.createHandlerFn(this, 'handleSend', 'ussd')
						}, _('Send')),
						E('div', { 'class': 'cbi-value-description' }, _('For example to check the prepaid balance.'))
					])
				])
			]));
		}

		body.push(E('h3', {}, _('Messages')), this.renderTable());
		poll.add(L.bind(this.refresh, this), 15);
		return E('div', {}, body);
	}
});
