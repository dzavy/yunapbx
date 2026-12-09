// SPDX-License-Identifier: GPL-2.0-or-later
'use strict';
'require view';
'require uci';
'require ui';
'require rpc';
'require poll';
'require yunapbx.common as common';

var callLogTail = rpc.declare({
	object: 'yunapbx',
	method: 'log_tail',
	params: [ 'log', 'lines' ]
});

var callTestCall = rpc.declare({
	object: 'yunapbx',
	method: 'test_call',
	params: [ 'number' ]
});

var callSipDebug = rpc.declare({
	object: 'yunapbx',
	method: 'sip_debug',
	params: [ 'enabled' ]
});

var callTestEmail = rpc.declare({
	object: 'yunapbx',
	method: 'test_email',
	params: [ 'to' ]
});

function notify(res, okText) {
	if (res && res.error)
		ui.addNotification(null, E('pre', { 'style': 'white-space:pre-wrap' }, res.error), 'error');
	else
		ui.addNotification(null, E('p', {}, okText), 'info');
}

function field(title, input, description) {
	return E('div', { 'class': 'cbi-value' }, [
		E('label', { 'class': 'cbi-value-title' }, title),
		E('div', { 'class': 'cbi-value-field' }, [ input,
			description ? E('div', { 'class': 'cbi-value-description' }, description) : '' ])
	]);
}

return view.extend({
	handleSaveApply: null,
	handleSave: null,
	handleReset: null,

	load: function() {
		return Promise.all([
			uci.load('yunapbx'),
			callLogTail('messages', 200),
			callLogTail('sip', 200)
		]);
	},

	render: function(data) {
		var messages = data[1] || {}, sip = data[2] || {};
		var which = 'messages';

		var logView = E('textarea', {
			'class': 'cbi-input-textarea', 'readonly': 'readonly', 'wrap': 'off',
			'style': 'width:100%; font-family:monospace; font-size:12px', 'rows': 25
		}, messages.text || '');

		var sipState = E('span');
		var sipButton = E('button', { 'class': 'btn' });
		var showSip = function(st) {
			sip.enabled = !!st.enabled;
			sip.until = st.until;
			sipState.textContent = st.enabled
				? _('On until %s').format(common.formatTime(st.until))
				: _('Off');
			sipButton.textContent = st.enabled ? _('Stop') : _('Start');
			sipButton.className = 'btn ' + (st.enabled ? 'cbi-button-reset' : 'cbi-button-action');
		};
		showSip(sip);
		sipButton.addEventListener('click', ui.createHandlerFn(this, function() {
			return callSipDebug(!sip.enabled).then(function(res) {
				if (res.error)
					return notify(res);
				showSip(res);
				if (res.enabled)
					ui.addNotification(null, E('p', {}, _('SIP messages are now logged; choose "SIP messages" above the log to read them. Logging stops by itself after 15 minutes.')), 'info');
			});
		}));

		var refresh = function() {
			return callLogTail(which, 500).then(function(res) {
				var atEnd = logView.scrollTop + logView.clientHeight >= logView.scrollHeight - 20;
				logView.value = res.text || (which == 'sip' ? _('(no SIP messages logged)') : '');
				if (atEnd)
					logView.scrollTop = logView.scrollHeight;
				if (which == 'sip')
					showSip(res);
			});
		};

		var logSelect = E('select', { 'class': 'cbi-input-select', 'change': function(ev) {
			which = ev.target.value;
			refresh();
		} }, [
			E('option', { 'value': 'messages' }, _('Asterisk messages')),
			E('option', { 'value': 'sip' }, _('SIP messages'))
		]);
		poll.add(refresh, 5);

		// Test call: enabled phones.
		var phoneSelect = E('select', { 'class': 'cbi-input-select' });
		uci.sections('yunapbx', 'phone', function(ph) {
			if (ph.enabled != '0' && ph.number)
				phoneSelect.appendChild(E('option', { 'value': ph.number }, '%s (%s)'.format(ph.name || ph['.name'], ph.number)));
		});

		var mailInput = E('input', { 'type': 'email', 'class': 'cbi-input-text', 'placeholder': 'admin@example.com' });

		window.setTimeout(function() { logView.scrollTop = logView.scrollHeight; }, 0);

		return E('div', {}, [
			E('h2', {}, _('Diagnostics')),

			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('Log')),
				E('div', { 'style': 'margin-bottom:.5em' }, [ logSelect ]),
				logView
			]),

			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('Tests')),
				field(_('SIP message logging'), E('div', {}, [ sipButton, ' ', sipState ]),
					_('Logs every SIP message, e.g. to see why a phone or trunk does not register.')),
				field(_('Test call'), E('div', {}, [
					phoneSelect, ' ',
					E('button', { 'class': 'btn cbi-button-action', 'click': ui.createHandlerFn(this, function() {
						if (!phoneSelect.value)
							return;
						return callTestCall(phoneSelect.value).then(function(res) {
							notify(res, _('Calling %s; answer to hear a test message.').format(phoneSelect.value));
						});
					}) }, _('Call'))
				]), _('Rings the phone and plays a message when it is answered.')),
				field(_('Test e-mail'), E('div', {}, [
					mailInput, ' ',
					E('button', { 'class': 'btn cbi-button-action', 'click': ui.createHandlerFn(this, function() {
						return callTestEmail(mailInput.value.trim()).then(function(res) {
							notify(res, _('Test message sent to %s.').format(mailInput.value.trim()));
						});
					}) }, _('Send'))
				]), _('Sends a message with the saved and applied e-mail settings, as used for voicemail.'))
			]),

			E('p', {}, _('The generated Asterisk configuration and the revert button are on the <a href="%s">Overview</a> page.')
				.format(L.url('admin/services/yunapbx/overview')))
		]);
	}
});
