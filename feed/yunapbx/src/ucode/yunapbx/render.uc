// SPDX-License-Identifier: GPL-2.0-or-later
//
// Renders a validated model (see validate.uc) into Asterisk config files.
//
// Output must be deterministic (no timestamps, stable ordering) so it can be
// compared against golden files in tests/. Values reaching this module have
// already been validated; nothing here escapes or sanitises input.
'use strict';

import { section, file } from 'yunapbx.conf';
import { render_pjsip } from 'yunapbx.pjsip';
import { render_extensions } from 'yunapbx.dialplan';
import { render_voicemail, render_msmtprc } from 'yunapbx.voicemail';
import { render_queues, render_confbridge, render_parking, render_moh } from 'yunapbx.apps';
import { render_dongle, render_sms_conf, SMS_CONF } from 'yunapbx.dongle';
import { PORT as AMI_PORT, USER as AMI_USER } from 'yunapbx.ami';

function render_rtp(m) {
	return file([
		section('general', [
			[ 'rtpstart', m.sip.rtp_start ],
			[ 'rtpend', m.sip.rtp_end ],
		]),
	]);
}

// Asterisk's own log goes to the system log (logread, LuCI's System Log,
// OpenWrt's remote syslog), not to files in RAM. The full SIP trace is a
// temporary channel added by diag.sip_debug while SIP logging is on.
// queue_log is off: nothing reads it, and it would grow in /var/log.
function render_logger(m) {
	return file([
		section('general', [
			[ 'queue_log', 'no' ],
		]),
		section('logfiles', [
			[ 'console', 'notice,warning,error' ],
			[ 'syslog.local0', 'notice,warning,error,security' ],
		]),
	]);
}

// AMI for yunapbx-live (the Status -> Telephony dashboard), on localhost
// only, with one user that can read call state but not control calls
// beyond what the "call" class allows. Managing the file also ensures no
// sample manager.conf with well-known credentials is ever active.
// net.ami_secret: kept across applies by apply.uc; without it AMI is off.
function render_manager(m, net) {
	let general = section('general', [
		[ 'enabled', net.ami_secret ? 'yes' : 'no' ],
		[ 'bindaddr', '127.0.0.1' ],
		[ 'port', AMI_PORT ],
		[ 'displayconnects', 'no' ],
	]);
	if (!net.ami_secret)
		return file([ general ]);
	return file([
		general,
		section(AMI_USER, [
			[ 'secret', net.ami_secret ],
			[ 'deny', '0.0.0.0/0.0.0.0' ],
			[ 'permit', '127.0.0.1/255.255.255.255' ],
			// Events: channels, queues, registrations. Actions: the
			// queries of the dashboard (dashboard.uc); PJSIPShowContacts
			// and PJSIPShowEndpoint need system. Only root and the
			// asterisk group can read the secret, and they control
			// Asterisk anyway.
			[ 'read', 'call,agent,system' ],
			[ 'write', 'call,reporting,system' ],
		]),
	]);
}

function render_cdr(m) {
	return file([
		section('general', [
			[ 'enable', 'yes' ],
			[ 'unanswered', 'yes' ],
			[ 'congestion', 'yes' ],
		]),
	]);
}

// Call history (spec 5.6): one CSV line per call leg in
// /var/log/asterisk/cdr-custom/Master.csv. Column order is fixed; the rpcd
// call history reader depends on it.
export const CDR_COLUMNS = [
	'start', 'answer', 'end', 'clid', 'src', 'dst', 'dcontext',
	'channel', 'dstchannel', 'disposition', 'duration', 'billsec',
	'uniqueid', 'yuna_dir', 'yuna_trunk', 'yuna_did', 'yuna_rec',
	// Appended only, so older lines still parse (missing fields are '').
	// yuna_trunk is the trunk used last, yuna_in_trunk the one the call
	// came in on: they differ for calls forwarded back out.
	'yuna_in_trunk',
];

function render_cdr_custom(m) {
	let cols = map(CDR_COLUMNS, (c) => `\${CSV_QUOTE(\${CDR(${c})})}`);
	return file([
		section('mappings', [
			`Master.csv => ${join(',', cols)}`,
		]),
	]);
}

// [ name, renderer, file mode, owner ]. Order here is also reload order.
// Files holding secrets are not world-readable; Asterisk reads them as
// group asterisk.
export const FILES = [
	[ 'rtp.conf',        render_rtp,        420 ],               // 0644
	[ 'pjsip.conf',      render_pjsip,      416, 'root:asterisk' ], // 0640
	[ 'manager.conf',    render_manager,    416, 'root:asterisk' ],  // AMI secret
	[ 'logger.conf',     render_logger,     420 ],
	[ 'voicemail.conf',  render_voicemail,  416, 'root:asterisk' ],
	[ 'cdr.conf',        render_cdr,        420 ],
	[ 'cdr_custom.conf', render_cdr_custom, 420 ],
	[ 'musiconhold.conf', render_moh,       420 ],
	[ 'queues.conf',     render_queues,     420 ],
	[ 'confbridge.conf', render_confbridge, 420 ],
	[ 'res_parking.conf', render_parking,   420 ],
	[ 'dongle.conf',     render_dongle,     420 ],               // yunapbx-dongle only
	[ SMS_CONF,          render_sms_conf,   420 ],
	[ 'extensions.conf', render_extensions, 420 ],
	[ 'msmtprc',         render_msmtprc,    384, 'asterisk:asterisk' ], // 0600
];

// model: validated config (validate.uc); net: router facts (netinfo.uc).
// Returns { "<file name>": "<content>", ... }; renderers returning null
// produce no file.
export function render(model, net) {
	let out = {};
	for (let f in FILES) {
		let content = f[1](model, net ?? { local_nets: [] });
		if (content != null)
			out[f[0]] = content;
	}
	// TLS certificate and key copied from where the configuration points
	// (tls.uc); pjsip.conf refers to them by these names.
	if (net?.tls?.hash != null) {
		out[net.tls.cert_name] = net.tls.cert;
		out[net.tls.key_name] = net.tls.key;
	}
	return out;
};

export function file_meta(name) {
	for (let f in FILES)
		if (f[0] == name)
			return { mode: f[2], owner: f[3] };
	if (match(name, /^tls-[0-9a-f]+\.(crt|key)$/))
		return { mode: 416, owner: 'root:asterisk' };
	return { mode: 420 };
};
