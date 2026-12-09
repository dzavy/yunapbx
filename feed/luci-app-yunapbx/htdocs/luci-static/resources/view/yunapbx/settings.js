// SPDX-License-Identifier: GPL-2.0-or-later
'use strict';
'require view';
'require form';
'require yunapbx.common as common';

// Client-side checks mirror the server-side ones in yunapbx/validate.uc,
// which remain authoritative.
function regexValidator(re, msg) {
	return function(section_id, value) {
		if (value == null || value === '')
			return true;
		return re.test(value) ? true : msg;
	};
}

return view.extend({
	load: function() {
		return Promise.all([
			common.callLastApply(),
			common.callStatus()
		]);
	},

	render: function(data) {
		var report = data[0], status = data[1];
		var m, s, o;

		m = new form.Map('yunapbx', _('PBX Settings'),
			_('Global settings for the YunaPBX telephone system. Changes take effect when you click "Save & Apply".'));

		// --- General ---------------------------------------------------
		s = m.section(form.NamedSection, 'settings', 'settings', _('General'));
		s.addremove = false;

		o = s.option(form.Value, 'country_code', _('Country code'),
			_('Your country calling code without prefix, e.g. 44 for the UK. Used to normalise caller IDs.'));
		o.datatype = 'and(uinteger,maxlength(3))';
		o.placeholder = '44';

		o = s.option(form.Value, 'intl_prefix', _('International prefix'));
		o.datatype = 'and(uinteger,maxlength(6))';
		o.placeholder = '00';

		o = s.option(form.Value, 'natl_prefix', _('National prefix'));
		o.datatype = 'and(uinteger,maxlength(6))';
		o.placeholder = '0';

		o = s.option(form.Value, 'timezone', _('Timezone'),
			_('IANA timezone used for time-based routing, e.g. Europe/London. Leave empty to use the system timezone.'));
		o.validate = regexValidator(/^[A-Za-z]+(\/[A-Za-z0-9_+-]+){0,2}$/, _('Expecting an IANA timezone name'));

		o = s.option(form.Value, 'sound_language', _('Sound language'));
		o.validate = regexValidator(/^[a-z]{2}(_[A-Za-z]{2})?$/, _('Expecting a language code like "en"'));
		o.placeholder = 'en';

		o = s.option(form.Value, 'storage', _('Storage directory'),
			_('Persistent directory (e.g. on a USB drive) for voicemail, recordings, sounds and call history. Without it these are kept in RAM and lost on reboot.'));
		o.validate = regexValidator(/^\/[A-Za-z0-9._\/-]*$/, _('Expecting an absolute path'));
		o.placeholder = '/mnt/usb/yunapbx';

		o = s.option(form.Value, 'ext_min_len', _('Minimum extension length'));
		o.datatype = 'range(2,6)';
		o.placeholder = '3';

		o = s.option(form.Value, 'ext_max_len', _('Maximum extension length'));
		o.datatype = 'range(2,6)';
		o.placeholder = '4';

		o = s.option(form.Flag, 'sip_message', _('SIP instant messages'),
			_('Allow phones to send text messages (SIP MESSAGE) to each other.'));
		o.default = '1';

		// --- SIP -------------------------------------------------------
		// Interfaces, local networks and firewall rules are NOT configured
		// here; they are taken from Network -> Interfaces / Firewall.
		var net = (status && status.network) || {};

		s = m.section(form.NamedSection, 'sip', 'sip', _('SIP'),
			_('Ports used by the PBX. Phones on your local networks are detected automatically from <a href="%s">Interfaces</a> and <a href="%s">Firewall</a> zones. To accept calls from the internet (remote phones or providers that need inbound traffic), open the SIP and RTP ports in the <a href="%s">Firewall</a>.')
				.format(L.url('admin/network/network'), L.url('admin/network/firewall'), L.url('admin/network/firewall')));
		s.addremove = false;

		o = s.option(form.DummyValue, '_local_nets', _('Local networks'));
		o.cfgvalue = function() {
			return (net.local_nets && net.local_nets.length)
				? net.local_nets.join(', ')
				: _('None detected');
		};

		o = s.option(form.Value, 'sip_port', _('SIP port (UDP)'));
		o.datatype = 'port';
		o.placeholder = '5060';

		o = s.option(form.Value, 'sip_tls_port', _('SIP port (TLS)'),
			_('Leave empty to disable SIP over TLS. Phones and trunks choose UDP or TLS in their own settings.'));
		o.datatype = 'port';
		o.placeholder = '5061';

		// An existing certificate (acme, uploaded, ...): obtaining and renewing
		// it is not done here. Run "yunapbx-gen apply" after a renewal.
		var tlsFile = function(name, title, description) {
			var f = s.option(form.FileUpload, name, title, description);
			f.depends({ sip_tls_port: /./ });
			f.root_directory = '/';
			f.enable_upload = false;
			f.enable_remove = false;
			f.enable_download = false;
			f.rmempty = false;
			return f;
		};
		tlsFile('tls_cert', _('TLS certificate'),
			_('An existing PEM certificate on the router; the PBX does not obtain or renew it. Use OpenWrt\'s ACME client (package <code>acme</code>, <a href="%s">ACME certificates</a>): its certificates are in <code>/etc/ssl/acme/</code>, e.g. <code>&lt;domain&gt;.fullchain.crt</code>, and the PBX picks up renewals automatically. Certificates from elsewhere need <code>yunapbx-gen apply</code> after each renewal.')
				.format(L.url('admin/services/acme')));
		tlsFile('tls_key', _('TLS private key'),
			_('The PEM private key for the certificate, e.g. <code>/etc/ssl/acme/&lt;domain&gt;.key</code>. The PBX keeps a copy that only Asterisk can read.'));

		o = s.option(form.Value, 'rtp_start', _('RTP port range start'));
		o.datatype = 'range(1024,65535)';
		o.placeholder = '10000';

		o = s.option(form.Value, 'rtp_end', _('RTP port range end'));
		o.datatype = 'range(1024,65535)';
		o.placeholder = '10200';

		o = s.option(form.Value, 'external_address', _('Public address'),
			(net.wan_private
				? '<strong>' + _('This router\'s WAN address is private, so it is behind another router or modem.') + '</strong> '
				: '') +
			_('Only needed when this router is behind another NAT device and phones or SIP providers outside your network must reach the PBX. Enter the public IP address or a DNS name. Leave empty otherwise.'));
		o.datatype = 'host';

		// --- E-mail ----------------------------------------------------
		s = m.section(form.NamedSection, 'smtp', 'smtp', _('E-mail (SMTP)'),
			_('Used to send voicemail notifications.'));
		s.addremove = false;

		o = s.option(form.Value, 'host', _('SMTP server'));
		o.datatype = 'host';

		o = s.option(form.Value, 'port', _('SMTP port'));
		o.datatype = 'port';
		o.placeholder = '587';

		o = s.option(form.Flag, 'tls', _('Use TLS'));
		o.default = '1';

		o = s.option(form.Value, 'user', _('Username'));
		o.validate = regexValidator(/^[A-Za-z0-9._@+-]{1,64}$/, _('Invalid username'));

		o = s.option(form.Value, 'password', _('Password'));
		o.password = true;
		o.validate = common.validators.password;

		o = s.option(form.Value, 'from', _('Sender address'));
		o.validate = regexValidator(/^[A-Za-z0-9._%+-]{1,64}@[A-Za-z0-9.-]{1,253}$/, _('Expecting an e-mail address'));

		// --- Voicemail -------------------------------------------------
		s = m.section(form.NamedSection, 'voicemail', 'voicemail', _('Voicemail'));
		s.addremove = false;

		o = s.option(form.Value, 'max_msg_secs', _('Maximum message length'), _('Seconds'));
		o.datatype = 'range(10,3600)';
		o.placeholder = '180';

		o = s.option(form.Flag, 'attach', _('Attach recording to e-mail'));
		o.default = '1';

		o = s.option(form.Flag, 'delete_after_email', _('Delete after e-mailing'),
			_('Remove the message from the mailbox once it was sent by e-mail.'));
		o.depends('attach', '1');

		o = s.option(form.Value, 'email_subject', _('E-mail subject'),
			_('Placeholders: ${VM_NAME}, ${VM_MAILBOX}, ${VM_CALLERID}, ${VM_DUR}, ${VM_DATE}, ${VM_MSGNUM}'));
		o.placeholder = _('New voicemail from ${VM_CALLERID}');
		o.validate = common.validators.re(/^([^$;[\]|]|\$\{VM_[A-Z]+\})*$/, _('Only ${VM_...} placeholders; no ; [ ] |'));

		o = s.option(form.TextValue, 'email_body', _('E-mail text'));
		o.rows = 5;
		o.validate = common.validators.re(/^([^$;[\]|]|\$\{VM_[A-Z]+\})*$/, _('Only ${VM_...} placeholders; no ; [ ] |'));

		// --- Call recording (yunapbx-recording) ------------------------
		if (status && status.modules && status.modules.recording) {
			s = m.section(form.NamedSection, 'recording', 'recording', _('Call recording'),
				_('Which calls are recorded is set per phone. Recordings are kept on the storage device and can be played from the call history.'));
			s.addremove = false;

			o = s.option(form.Value, 'keep_days', _('Keep recordings for'), _('Days; 0 keeps them for ever. Older recordings are deleted every night.'));
			o.datatype = 'range(0,3650)';
			o.placeholder = '90';
		}

		return m.render().then(function(node) {
			return E('div', {}, [ common.renderApplyBanner(report), node ]);
		});
	}
});
