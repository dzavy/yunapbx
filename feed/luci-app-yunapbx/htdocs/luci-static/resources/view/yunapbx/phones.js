// SPDX-License-Identifier: GPL-2.0-or-later
'use strict';
'require view';
'require form';
'require uci';
'require ui';
'require poll';
'require dom';
'require rpc';
'require yunapbx.common as common';

var V = common.validators;

var callPhoneCredentials = rpc.declare({
	object: 'yunapbx',
	method: 'phone_credentials',
	params: [ 'name', 'host', 'format' ]
});

// Account details and QR code for setting up a softphone. The server
// address defaults to the one this browser uses to reach the router.
function showCredentials(section_id) {
	var host = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'value': window.location.hostname });
	var format = E('select', { 'class': 'cbi-input-select' }, [
		E('option', { 'value': 'wave' }, _('Grandstream Wave (XML)')),
		E('option', { 'value': 'uri' }, _('SIP address with password'))
	]);
	var details = E('div');

	var row = function(title, value) {
		return E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td left', 'style': 'width:35%' }, title),
			E('td', { 'class': 'td left' }, E('code', { 'style': 'user-select:all' }, String(value)))
		]);
	};
	var update = function() {
		return callPhoneCredentials(section_id, host.value.trim(), format.value).then(function(c) {
			if (c.error)
				return dom.content(details, E('p', { 'class': 'alert-message warning' }, c.error));
			dom.content(details, [
				E('table', { 'class': 'table' }, [
					row(_('Server'), c.server),
					row(_('Port'), c.port),
					row(_('Transport'), c.transport.toUpperCase()),
					row(_('User name / authentication ID'), c.username),
					row(_('Password'), c.password)
				]),
				c.qr_svg
					? E('div', { 'style': 'text-align:center' }, [
						E('img', { 'src': 'data:image/svg+xml;base64,' + btoa(c.qr_svg), 'style': 'width:260px;height:260px;background:#fff' }),
						E('p', {}, E('em', {}, _('Scan with the softphone. The code contains the password: do not share it.')))
					])
					: E('p', {}, E('em', {}, _('Install the qrencode package to show a QR code.')))
			]);
		});
	};
	host.addEventListener('change', update);
	format.addEventListener('change', update);

	ui.showModal(_('Softphone set-up: %s').format(uci.get('yunapbx', section_id, 'name') || section_id), [
		E('div', { 'class': 'cbi-value' }, [ E('label', { 'class': 'cbi-value-title' }, _('Server address')), E('div', { 'class': 'cbi-value-field' }, host) ]),
		E('div', { 'class': 'cbi-value' }, [ E('label', { 'class': 'cbi-value-title' }, _('QR code for')), E('div', { 'class': 'cbi-value-field' }, format) ]),
		details,
		E('p', {}, E('em', {}, _('Phones outside this network need the SIP port opened in Network → Firewall, see Settings → SIP.'))),
		E('div', { 'class': 'right' }, E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Close')))
	]);
	return update();
}
var FEATURES = { cfu: _('Forward'), cfb: _('Forward if busy'), cfna: _('Forward if no answer'), dnd: _('DND') };

return view.extend({
	live: null,

	load: function() {
		return Promise.all([
			common.callLastApply(),
			common.callLiveStatus().catch(function() { return null; }),
			uci.load('yunapbx'),
			common.callStatus().catch(function() { return {}; })
		]);
	},

	renderStatusCell: function(section_id) {
		var st = this.live && this.live.phones ? this.live.phones[section_id] : null;
		if (!this.live || !this.live.running)
			return E('em', {}, _('PBX not running'));
		if (!st)
			return E('em', {}, _('Not applied yet'));
		if (!st.enabled)
			return E('em', {}, _('Disabled'));

		var parts = [];
		if (st.registered) {
			var c = st.contacts[0] || {};
			var host = (c.uri || '').replace(/^sip:[^@]*@/, '').replace(/;.*$/, '');
			parts.push(E('span', { 'class': 'label success' }, _('Registered')), ' ', host);
			if (c.rtt_ms != null)
				parts.push(' (%.0f ms)'.format(c.rtt_ms));
		}
		else
			parts.push(E('span', { 'class': 'label' }, _('Offline')));

		if (st.calls)
			parts.push(' ', E('span', { 'class': 'label notice' }, _('In call')));

		Object.keys(FEATURES).forEach(function(k) {
			if (!st.features || st.features[k] == null)
				return;
			var text = (k == 'dnd') ? FEATURES[k] : '%s → %s'.format(FEATURES[k], st.features[k]);
			parts.push(' ', E('span', {
				'class': 'label warning',
				'title': _('Set from the phone with a feature code. Click to clear.'),
				'style': 'cursor:pointer',
				'click': ui.createHandlerFn(this, function() {
					return common.callClearFeature(st.number, k).then(L.bind(this.refresh, this));
				})
			}, text + ' ✕'));
		}, this);

		return E('span', { 'class': 'yunapbx-phone-status', 'data-section': section_id }, parts);
	},

	refresh: function() {
		return common.callLiveStatus().then(L.bind(function(live) {
			this.live = live;
			document.querySelectorAll('.yunapbx-phone-status').forEach(L.bind(function(node) {
				dom.content(node.parentNode, this.renderStatusCell(node.getAttribute('data-section')));
			}, this));
		}, this)).catch(function() {});
	},

	render: function(data) {
		var report = data[0], view = this;
		this.live = data[1];
		var modules = (data[3] && data[3].modules) || {};

		var m, s, o;
		m = new form.Map('yunapbx', _('Phones'),
			_('SIP phones and softphones. Each phone registers with its number as user name and the secret as password.'));

		s = m.section(form.GridSection, 'phone');
		s.addremove = true;
		s.anonymous = true;  // section names are generated from the display name
		s.sortable = false;
		s.nodescriptions = true;
		s.addbtntitle = _('Add phone');

		// New phones get a section name, a secret, a voicemail PIN and the
		// values from the phone_defaults section.
		s.handleAdd = function(ev, name) {
			var number = null, used = {};
			uci.sections('yunapbx', 'phone', function(p) { used[p.number] = true; });
			var len = +(uci.get('yunapbx', 'settings', 'ext_min_len') || 3);
			for (var n = Math.pow(10, len - 1) * 2 + 1; n < Math.pow(10, len); n++)
				if (!used[String(n)]) { number = String(n); break; }

			return Promise.all([ common.callGenSecret('secret'), common.callGenSecret('pin') ]).then(L.bind(function(r) {
				var sid = uci.add('yunapbx', 'phone', common.nameFromLabel('phone_' + number, 'phone'));
				uci.set('yunapbx', sid, 'number', number);
				uci.set('yunapbx', sid, 'name', _('Phone %s').format(number));
				uci.set('yunapbx', sid, 'secret', r[0]);
				uci.set('yunapbx', sid, 'vm_pin', r[1]);
				var d = uci.get('yunapbx', 'defaults') || {};
				[ 'codec', 'dtmf_mode', 'nat', 'route', 'voicemail', 'ring_timeout' ].forEach(function(k) {
					if (d[k] != null)
						uci.set('yunapbx', sid, k, d[k]);
				});
				return this.map.save(null, true).then(L.bind(function() {
					return this.renderMoreOptionsModal(sid);
				}, this));
			}, this));
		};

		// "Softphone" next to Edit: saved phones only (the secret must be applied).
		s.renderRowActions = function(section_id) {
			var td = form.GridSection.prototype.renderRowActions.apply(this, [ section_id ]);
			td.lastChild.insertBefore(E('button', {
				'class': 'btn cbi-button-action',
				'title': _('Account details and QR code for a softphone'),
				'click': ui.createHandlerFn(this, function(ev) {
					ev.preventDefault();
					return showCredentials(section_id);
				})
			}, _('Softphone')), td.lastChild.firstChild);
			return td;
		};

		s.tab('general', _('General'));
		s.tab('media', _('Media'));
		s.tab('routing', _('Routing'));
		s.tab('voicemail', _('Voicemail'));
		s.tab('features', _('Features'));

		o = s.taboption('general', form.Flag, 'enabled', _('Enabled'));
		o.default = '1';
		o.editable = true;

		o = s.taboption('general', form.Value, 'number', _('Number'));
		o.rmempty = false;
		o.validate = function(section_id, value) {
			var r = V.extension(section_id, value);
			if (r !== true)
				return r;
			var dup = null;
			uci.sections('yunapbx', 'phone', function(p) {
				if (p['.name'] != section_id && p.number == value)
					dup = p.name || p['.name'];
			});
			return dup ? _('Already used by %s').format(dup) : true;
		};

		o = s.taboption('general', form.Value, 'name', _('Name'));
		o.rmempty = false;
		o.validate = V.label;

		o = s.taboption('general', form.DummyValue, '_status', _('Status'));
		o.modalonly = false;
		o.rawhtml = true;
		o.cfgvalue = function(section_id) { return view.renderStatusCell(section_id); };
		o.textvalue = o.cfgvalue;

		o = s.taboption('general', form.Value, 'secret', _('Secret'),
			_('SIP password. Use the button for a new random secret.'));
		o.modalonly = true;
		o.password = true;
		o.rmempty = false;
		o.validate = V.secret;
		o.renderWidget = function(section_id, option_index, cfgvalue) {
			var node = form.Value.prototype.renderWidget.apply(this, arguments);
			var input = node.querySelector('input');
			return E('div', { 'class': 'control-group' }, [
				node,
				E('button', {
					'class': 'btn',
					'click': ui.createHandlerFn(this, function() {
						return common.callGenSecret('secret').then(function(v) {
							input.value = v;
							input.type = 'text';
							input.dispatchEvent(new Event('input'));
						});
					})
				}, _('Generate'))
			]);
		};

		o = s.taboption('general', form.Value, 'cid_name', _('Caller ID name'),
			_('Name shown to other phones. Defaults to the name above.'));
		o.modalonly = true;
		o.validate = V.label;

		o = s.taboption('general', form.Value, 'max_contacts', _('Devices'),
			_('How many devices may register with this account at the same time; all of them ring.'));
		o.modalonly = true;
		o.datatype = 'range(1,10)';
		o.placeholder = '1';

		o = s.taboption('media', form.MultiValue, 'codec', _('Codecs'), _('In order of preference.'));
		o.modalonly = true;
		o.value('g722', 'G.722 (HD)');
		o.value('alaw', 'G.711 A-law');
		o.value('ulaw', 'G.711 μ-law');
		o.default = 'g722 alaw ulaw';

		o = s.taboption('media', form.ListValue, 'dtmf_mode', _('DTMF'));
		o.modalonly = true;
		o.value('rfc4733', 'RFC 4733');
		o.value('inband', _('In-band'));
		o.value('info', 'SIP INFO');
		o.value('auto', _('Automatic'));

		o = s.taboption('media', form.ListValue, 'transport', _('Transport'), _('TLS encrypts signalling; it must be enabled in the <a href="%s">SIP settings</a>.').format(L.url('admin/services/yunapbx/settings')));
		o.modalonly = true;
		o.value('udp', 'UDP');
		o.value('tls', 'TLS');

		o = s.taboption('media', form.Flag, 'srtp', _('Encrypted audio (SRTP)'),
			_('The phone must offer SRTP (SDES); calls without it are rejected.'));
		o.modalonly = true;
		o.depends('transport', 'tls');

		o = s.taboption('media', form.Flag, 'nat', _('Behind NAT'),
			_('Keep on unless the phone is on a local network and has problems.'));
		o.modalonly = true;
		o.default = '1';

		o = common.refOption(s, 'routing', form.MultiValue, 'route', _('Outgoing routes'), 'route',
			_('External numbers this phone may call. Internal numbers and emergency numbers always work.'));
		o.modalonly = true;

		o = s.taboption('routing', form.Value, 'outbound_cid', _('Outgoing caller ID'),
			_('Number sent to the provider for this phone\'s external calls. Overrides the caller ID map; a route\'s caller ID overrides this.'));
		o.modalonly = true;
		o.validate = V.dialstr;

		o = s.taboption('routing', form.DynamicList, 'pickup_group', _('Pickup groups'),
			_('Phones in the same group can answer each other\'s calls with *8.'));
		o.modalonly = true;
		o.validate = V.sectionName;

		o = s.taboption('routing', form.Value, 'ring_timeout', _('Ring time'), _('Seconds before voicemail or forward on no answer.'));
		o.modalonly = true;
		o.datatype = 'range(5,300)';
		o.placeholder = '25';

		o = s.taboption('voicemail', form.Flag, 'voicemail', _('Voicemail'));
		o.default = '1';
		o.editable = true;

		o = s.taboption('voicemail', form.Value, 'vm_pin', _('Voicemail PIN'));
		o.modalonly = true;
		o.depends('voicemail', '1');
		o.validate = V.pin;

		o = s.taboption('voicemail', form.Value, 'vm_email', _('E-mail new messages to'));
		o.modalonly = true;
		o.depends('voicemail', '1');
		o.validate = V.email;

		o = s.taboption('features', form.Flag, 'allow_forward', _('May forward calls'),
			_('*72&lt;number&gt; / *73 always, *90 / *91 if busy, *92 / *93 on no answer.'));
		o.modalonly = true;
		o.default = '1';

		o = s.taboption('features', form.Flag, 'allow_dnd', _('May use do-not-disturb'), _('*78 on / *79 off.'));
		o.modalonly = true;
		o.default = '1';

		o = s.taboption('features', form.Flag, 'allow_record', _('May record sounds'),
			_('Dial <code>*55</code> and a number to record a sound for IVR menus, e.g. <code>*551</code>.'));
		o.modalonly = true;

		if (modules.recording) {
			o = s.taboption('features', form.ListValue, 'record', _('Record calls'),
				_('Recordings are kept on the storage device; play them from the call history. Recording calls may require telling the other party.'));
			o.value('0', _('no'));
			o.value('in', _('calls to this phone'));
			o.value('out', _('calls from this phone'));
			o.value('both', _('all calls'));
			o.default = '0';
			o.modalonly = true;
		}

		return m.render().then(L.bind(function(node) {
			poll.add(L.bind(this.refresh, this), 10);
			return E('div', {}, [ common.renderApplyBanner(report), node ]);
		}, this));
	}
});
