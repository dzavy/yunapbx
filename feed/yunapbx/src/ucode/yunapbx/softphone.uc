// SPDX-License-Identifier: GPL-2.0-or-later
//
// Account details of a phone for setting up a softphone, with a QR code
// (spec 4.1, phones: "show credentials"). There is no common QR format for
// SIP accounts; two are offered:
//   wave  Grandstream Wave's XML account configuration
//   uri   sip:<user>:<password>@<server>:<port>[;transport=tls], read by
//         several apps
'use strict';

import { run, shell_quote } from 'yunapbx.util';

export const FORMATS = [ 'wave', 'uri' ];

function xml(s) {
	return replace(replace(replace(replace(`${s}`, '&', '&amp;'), '<', '&lt;'), '>', '&gt;'), '"', '&quot;');
}

// Host name, IPv4 or IPv6 address, as the admin reaches the router.
function valid_host(h) {
	return type(h) == 'string' && length(h) <= 253 && (
		match(h, /^[A-Za-z0-9]([A-Za-z0-9-]{0,62})(\.[A-Za-z0-9]([A-Za-z0-9-]{0,62}))*$/) ||
		match(h, /^[0-9A-Fa-f:.]{2,45}$/) && index(h, ':') >= 0);
}

export function qr_text(acc, format) {
	let server = (index(acc.server, ':') >= 0) ? `[${acc.server}]` : acc.server;
	if (format == 'uri')
		return `sip:${acc.username}:${acc.password}@${server}:${acc.port}` +
			(acc.transport == 'tls' ? ';transport=tls' : '');
	return join('', [
		'<?xml version="1.0" encoding="utf-8"?><AccountConfig version="1"><Account>',
		`<RegisterServer>${xml(server)}:${acc.port}</RegisterServer>`,
		`<OutboundServer></OutboundServer>`,
		`<UserID>${xml(acc.username)}</UserID>`,
		`<AuthID>${xml(acc.username)}</AuthID>`,
		`<AuthPass>${xml(acc.password)}</AuthPass>`,
		`<AccountName>${xml(acc.name)}</AccountName>`,
		`<DisplayName>${xml(acc.name)}</DisplayName>`,
		'<Dialplan>{x+|*x+|*++|#x+}</Dialplan>',
		'<RandomPort>0</RandomPort>',
		'<Voicemail>*97</Voicemail>',
		'</Account></AccountConfig>',
	]);
};

// m: validated model. Returns the account and, when qrencode is installed,
// the QR code as SVG; or { error }.
export function credentials(m, name, host, format, qrencode) {
	if (!m)
		return { error: 'The configuration is invalid; apply it first' };
	let ph = null;
	for (let p in m.phone)
		if (p['.name'] == name)
			ph = p;
	if (!ph)
		return { error: 'No such phone' };
	if (!valid_host(host))
		return { error: 'Invalid server address' };
	format = (format in FORMATS) ? format : FORMATS[0];

	let acc = {
		name: ph.name,
		server: host,
		// Wave's XML has no documented transport field: LuCI shows the
		// transport next to the code, to be set in the app by hand.
		port: (ph.transport == 'tls') ? m.sip.sip_tls_port : m.sip.sip_port,
		transport: ph.transport ?? 'udp',
		username: ph.number,
		password: ph.secret,
		format: format,
	};
	let text = qr_text(acc, format);
	// Through stdin (printf is a shell builtin): the password never shows
	// up in the process list.
	let r = run(`printf '%s' ${shell_quote(text)} | ${qrencode ?? 'qrencode'} -t SVG -l M -m 2 -o -`);
	acc.qr_svg = (r.code == 0 && index(r.output, '<svg') >= 0) ? r.output : null;
	return acc;
};
