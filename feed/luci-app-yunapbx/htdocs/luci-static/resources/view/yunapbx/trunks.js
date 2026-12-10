// SPDX-License-Identifier: GPL-2.0-or-later
'use strict';
'require view';
'require form';
'require uci';
'require poll';
'require dom';
'require yunapbx.common as common';

var V = common.validators;

return view.extend({
	live: null,

	load: function() {
		return Promise.all([
			common.callLastApply(),
			common.callLiveStatus().catch(function() { return null; }),
			common.callStatus().catch(function() { return {}; }),
			uci.load('yunapbx')
		]);
	},

	renderStatusCell: function(section_id) {
		var st = this.live && this.live.trunks ? this.live.trunks[section_id] : null;
		var out;
		if (!this.live || !this.live.running)
			out = E('em', {}, _('PBX not running'));
		else if (!st)
			out = E('em', {}, _('Not applied yet'));
		else if (!st.enabled)
			out = E('em', {}, _('Disabled'));
		else if (st.mode == 'dongle') {
			var d = st.device;
			out = [];
			if (!d)
				out.push(E('span', { 'class': 'label warning' }, _('Modem not found')));
			else {
				var busy = [ 'Free', 'Ring', 'Dialing', 'Outgoing', 'Incoming', 'Active', 'Held', 'Waiting' ];
				out.push(E('span', { 'class': 'label' + (busy.indexOf(d.state) >= 0 ? ' success' : ' warning') }, d.state));
				if (d.provider && d.provider != 'NONE')
					out.push(' ', d.provider);
				if (d.dbm != null)
					out.push(' ', _('signal %d dBm').format(d.dbm));
			}
			if (st.calls)
				out.push(' ', E('span', { 'class': 'label notice' }, _('%d calls').format(st.calls)));
		}
		else {
			out = [];
			if (st.mode == 'register')
				out.push(E('span', { 'class': 'label' + (st.registration == 'Registered' ? ' success' : ' warning') },
					st.registration == 'Registered' ? _('Registered') : _('Not registered (%s)').format(st.registration)));
			else
				out.push(E('span', { 'class': 'label' }, _('IP trunk')));
			if (st.reachable == 'Avail')
				out.push(' ', _('reachable'), st.rtt_ms != null ? ' (%.0f ms)'.format(st.rtt_ms) : '');
			else if (st.reachable == 'Unavail')
				out.push(' ', E('strong', {}, _('unreachable')));
			if (st.calls)
				out.push(' ', E('span', { 'class': 'label notice' }, _('%d calls').format(st.calls)));
		}
		return E('span', { 'class': 'yunapbx-trunk-status', 'data-section': section_id }, out);
	},

	refresh: function() {
		return common.callLiveStatus().then(L.bind(function(live) {
			this.live = live;
			document.querySelectorAll('.yunapbx-trunk-status').forEach(L.bind(function(node) {
				dom.content(node.parentNode, this.renderStatusCell(node.getAttribute('data-section')));
			}, this));
		}, this)).catch(function() {});
	},

	render: function(data) {
		var report = data[0], view = this;
		this.live = data[1];
		// GSM modems: when yunapbx-dongle is installed, or still configured.
		var dongle = !!(data[2] && data[2].modules && data[2].modules.dongle) ||
			uci.sections('yunapbx', 'trunk').some(function(t) { return t.mode == 'dongle'; });
		var m, s, o;
		// Options that only apply to SIP trunks. Reverse, so that trunks
		// without a mode option (= register) keep them.
		var sip = function(o) {
			if (dongle)
				o.depends({ mode: 'dongle', '!reverse': true });
			return o;
		};

		m = new form.Map('yunapbx', _('Trunks'),
			_('Connections to SIP providers. Calls go out through the <a href="%s">outgoing routes</a>; incoming calls are routed by the <a href="%s">incoming rules</a>.')
				.format(L.url('admin/services/yunapbx/outgoing'), L.url('admin/services/yunapbx/incoming')));

		s = m.section(form.GridSection, 'trunk');
		s.addremove = true;
		s.anonymous = true;  // section names are generated from the display name
		s.nodescriptions = true;
		s.addbtntitle = _('Add trunk');
		s.handleAdd = function(ev) {
			var sid = uci.add('yunapbx', 'trunk', common.nameFromLabel('provider', 'trunk'));
			uci.set('yunapbx', sid, 'name', _('Provider'));
			return this.map.save(null, true).then(L.bind(function() {
				return this.renderMoreOptionsModal(sid);
			}, this));
		};

		s.tab('general', _('General'));
		s.tab('callerid', _('Caller ID'));
		s.tab('inbound', _('Incoming calls'));
		s.tab('advanced', _('Advanced'));

		o = s.taboption('general', form.Flag, 'enabled', _('Enabled'));
		o.default = '1';
		o.editable = true;

		o = s.taboption('general', form.Value, 'name', _('Name'));
		o.rmempty = false;
		o.validate = V.label;

		o = s.taboption('general', form.DummyValue, '_status', _('Status'));
		o.modalonly = false;
		o.cfgvalue = function(section_id) { return view.renderStatusCell(section_id); };

		o = s.taboption('general', form.ListValue, 'mode', _('Mode'));
		o.value('register', _('Register with user name and password'));
		o.value('ip', _('IP authentication (no registration)'));
		if (dongle)
			o.value('dongle', _('GSM USB modem'));
		o.default = 'register';
		o.modalonly = true;

		o = sip(s.taboption('general', form.Value, 'host', _('Server')));
		o.datatype = 'host';
		o.rmempty = false;

		o = s.taboption('general', form.Value, 'imei', _('Modem IMEI'),
			_('15 digits, printed on the modem.'));
		o.depends('mode', 'dongle');
		o.datatype = 'and(uinteger,rangelength(15,15))';
		o.rmempty = false;
		o.modalonly = true;

		o = s.taboption('general', form.DynamicList, 'sms_email', _('E-mail received SMS to'),
			_('Uses the e-mail settings on the <a href="%s">settings page</a>. All messages are also listed on the <a href="%s">SMS page</a>.')
				.format(L.url('admin/services/yunapbx/settings'), L.url('admin/services/yunapbx/sms')));
		o.depends('mode', 'dongle');
		o.validate = V.email;
		o.modalonly = true;

		o = s.taboption('advanced', form.Value, 'rxgain', _('Incoming volume'), _('-20 to 20'));
		o.depends('mode', 'dongle');
		o.datatype = 'range(-20,20)';
		o.placeholder = '0';
		o.modalonly = true;

		o = s.taboption('advanced', form.Value, 'txgain', _('Outgoing volume'), _('-20 to 20'));
		o.depends('mode', 'dongle');
		o.datatype = 'range(-20,20)';
		o.placeholder = '0';
		o.modalonly = true;

		o = sip(s.taboption('general', form.Value, 'port', _('Port')));
		o.datatype = 'port';
		o.placeholder = '5060';
		o.modalonly = true;

		o = sip(s.taboption('general', form.ListValue, 'transport', _('Transport'), _('TLS encrypts signalling; it must be enabled in the <a href="%s">SIP settings</a>.').format(L.url('admin/services/yunapbx/settings'))));
		o.value('udp', 'UDP');
		o.value('tls', 'TLS');
		o.modalonly = true;

		o = sip(s.taboption('general', form.Flag, 'srtp', _('Encrypted audio (SRTP)'),
			_('Only if the provider supports SRTP (SDES).')));
		o.depends('transport', 'tls');
		o.modalonly = true;

		o = s.taboption('general', form.Value, 'username', _('User name'));
		o.depends('mode', 'register');
		o.validate = V.username;
		o.modalonly = true;

		o = s.taboption('general', form.Value, 'secret', _('Password'));
		o.depends('mode', 'register');
		o.password = true;
		o.validate = V.password;
		o.modalonly = true;

		o = s.taboption('general', form.DynamicList, 'match', _('Provider addresses'),
			_('Calls from these IP addresses or networks are accepted as calls from this provider, in addition to the server address.'));
		o.depends('mode', 'ip');
		o.datatype = 'or(ipaddr,cidr)';
		o.modalonly = true;

		o = sip(s.taboption('callerid', form.Value, 'cid_number', _('Default caller ID'),
			_('Used when neither the route nor the phone sets one.')));
		o.validate = V.dialstr;
		o.modalonly = true;

		o = sip(s.taboption('callerid', form.Value, 'cid_name', _('Caller ID name')));
		o.validate = V.label;
		o.modalonly = true;

		o = sip(s.taboption('callerid', form.ListValue, 'cid_method', _('Send caller ID in'),
			_('Many providers expect the account in the From header and the caller ID in P-Asserted-Identity.')));
		o.value('from', _('From header'));
		o.value('pai', 'P-Asserted-Identity');
		o.value('rpid', 'Remote-Party-ID');
		o.modalonly = true;

		o = sip(s.taboption('callerid', form.Flag, 'trust_rpid', _('Trust provider identity headers'),
			_('Take the caller ID of incoming calls from P-Asserted-Identity / Remote-Party-ID.')));
		o.modalonly = true;

		o = s.taboption('callerid', form.Flag, 'cid_normalize', _('Normalise incoming caller ID'),
			_('Turn +CC… and 00CC… into national format (uses the country code from the settings).'));
		o.default = '1';
		o.modalonly = true;

		o = s.taboption('inbound', form.ListValue, 'inbound', _('Incoming calls'));
		o.value('did', _('Route by dialled number (DIDs)'));
		o.value('dest', _('Send all calls to one destination'));
		o.modalonly = true;

		o = common.destOption(s, 'inbound', 'inbound_dest', _('Destination'),
			_('All calls, or calls to numbers without a DID rule.'));
		o.modalonly = true;

		o = s.taboption('advanced', form.Value, 'auth_user', _('Authentication user'),
			_('Only if it differs from the user name.'));
		o.depends('mode', 'register');
		o.validate = V.username;
		o.modalonly = true;

		o = sip(s.taboption('advanced', form.Value, 'outbound_proxy', _('Outbound proxy')));
		o.datatype = 'host';
		o.modalonly = true;

		o = sip(s.taboption('advanced', form.Value, 'from_user', _('From user')));
		o.validate = V.username;
		o.modalonly = true;

		o = sip(s.taboption('advanced', form.Value, 'from_domain', _('From domain')));
		o.datatype = 'host';
		o.modalonly = true;

		o = sip(s.taboption('advanced', form.Flag, 'user_eq_phone', _('Add user=phone')));
		o.modalonly = true;

		o = s.taboption('advanced', form.Value, 'expiry', _('Registration interval'), _('Seconds'));
		o.datatype = 'range(60,3600)';
		o.placeholder = '300';
		o.depends('mode', 'register');
		o.modalonly = true;

		o = sip(s.taboption('advanced', form.Value, 'max_calls', _('Maximum simultaneous calls'),
			_('Channels the provider allows, incoming and outgoing together. When they are all in use, outgoing calls go to the next trunk of the route. Empty: no limit.')));
		o.datatype = 'range(1,999)';
		o.modalonly = true;

		o = sip(s.taboption('advanced', form.Value, 'qualify', _('Keep-alive interval'), _('Seconds; 0 disables.')));
		o.datatype = 'range(0,3600)';
		o.placeholder = '60';
		o.modalonly = true;

		o = sip(s.taboption('advanced', form.MultiValue, 'codec', _('Codecs')));
		o.value('alaw', 'G.711 A-law');
		o.value('ulaw', 'G.711 μ-law');
		o.value('g722', 'G.722');
		o.default = 'alaw ulaw';
		o.modalonly = true;

		o = sip(s.taboption('advanced', form.ListValue, 'dtmf_mode', _('DTMF')));
		o.value('rfc4733', 'RFC 4733');
		o.value('inband', _('In-band'));
		o.value('info', 'SIP INFO');
		o.value('auto', _('Automatic'));
		o.modalonly = true;

		return m.render().then(L.bind(function(node) {
			poll.add(L.bind(this.refresh, this), 10);
			return E('div', {}, [ common.renderApplyBanner(report), node ]);
		}, this));
	}
});
