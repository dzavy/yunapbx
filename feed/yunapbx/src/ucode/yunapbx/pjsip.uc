// SPDX-License-Identifier: GPL-2.0-or-later
//
// pjsip.conf: transports (UDP; TLS when enabled, tls.uc), phones
// (endpoint/auth/aor named after the extension number) and trunks
// (trunk-<name>).
'use strict';

import { section, file, yesno } from 'yunapbx.conf';
import { outbound_cid, recording } from 'yunapbx.model';
import { LIVE_DIR } from 'yunapbx.tls';

// net.tls: the certificate files apply found (tls.read_files), or null.
function tls_on(net) {
	return net.tls?.hash != null;
}

// Transport for a phone or trunk; a TLS one without usable certificate
// files gets no transport line (apply warns).
function transport_of(s, net) {
	if (s.transport == 'tls')
		return tls_on(net) ? 'transport-tls' : null;
	return 'transport-udp';
}

function transport(m, net, tls) {
	let sip = m.sip;
	let lines = [
		[ 'type', 'transport' ],
		[ 'protocol', tls ? 'tls' : 'udp' ],
		// Bound to all addresses; exposure is controlled by the OpenWrt
		// firewall (input from wan is rejected by default).
		[ 'bind', `0.0.0.0:${tls ? sip.sip_tls_port : sip.sip_port}` ],
		[ 'allow_reload', 'yes' ],
	];
	if (tls) {
		push(lines, [ 'cert_file', `${LIVE_DIR}/${net.tls.cert_name}` ]);
		push(lines, [ 'priv_key_file', `${LIVE_DIR}/${net.tls.key_name}` ]);
		// TLS 1.2, which every current phone and provider speaks.
		push(lines, [ 'method', 'tlsv1_2' ]);
	}
	for (let n in net.local_nets)
		push(lines, [ 'local_net', n ]);
	if (sip.external_address) {
		push(lines, [ 'external_media_address', sip.external_address ]);
		push(lines, [ 'external_signaling_address', sip.external_address ]);
	}
	return section(tls ? 'transport-tls' : 'transport-udp', lines);
}

function phone_blocks(m, ph, net) {
	let id = ph.number;
	let cid_name = ph.cid_name ?? ph.name;
	let groups = length(ph.pickup_group) ? join(',', ph.pickup_group) : null;

	let ep = [
		[ 'type', 'endpoint' ],
		[ 'transport', transport_of(ph, net) ],
		[ 'context', `ph-${ph['.name']}` ],
		[ 'disallow', 'all' ],
		[ 'allow', join(',', ph.codec) ],
		[ 'auth', id ],
		[ 'aors', id ],
		[ 'dtmf_mode', ph.dtmf_mode ],
		[ 'direct_media', 'no' ],
		[ 'callerid', `"${cid_name}" <${id}>` ],
		[ 'language', m.settings.sound_language ],
		ph.voicemail ? [ 'mailboxes', `${id}@default` ] : null,
		[ 'rtp_symmetric', yesno(ph.nat) ],
		[ 'rewrite_contact', yesno(ph.nat) ],
		[ 'force_rport', yesno(ph.nat) ],
		[ 'named_call_group', groups ],
		[ 'named_pickup_group', groups ],
		ph.srtp ? [ 'media_encryption', 'sdes' ] : null,
		// Channel variables for the dialplan; phones cannot change them.
		[ 'set_var', `YUNA_PHONE=${ph['.name']}` ],
		[ 'set_var', `YUNA_EXT=${id}` ],
		[ 'set_var', `YUNA_OUTCID=${outbound_cid(m, ph) ?? ''}` ],
		[ 'set_var', `YUNA_FWD=${ph.allow_forward ? 1 : 0}` ],
		[ 'set_var', `YUNA_DND=${ph.allow_dnd ? 1 : 0}` ],
		[ 'set_var', `YUNA_REC=${ph.allow_record ? 1 : 0}` ],
		// Records its outgoing calls (checked on the caller's channel).
		recording(m) && (ph.number in recording(m).out) ? [ 'set_var', 'YUNA_RECOUT=1' ] : null,
	];

	return [
		`; ${ph['.name']}: ${ph.name}\n` + section(id, ep),
		section(id, [
			[ 'type', 'auth' ],
			[ 'auth_type', 'userpass' ],
			[ 'username', id ],
			[ 'password', ph.secret ],
		]),
		section(id, [
			[ 'type', 'aor' ],
			[ 'max_contacts', ph.max_contacts ],
			[ 'remove_existing', 'yes' ],
			[ 'qualify_frequency', 60 ],
		]),
	];
}

// ";" starts a comment in Asterisk's config files: URI parameters are
// written as "\;".
function sip_uri(user, host, port, tls) {
	let h = (index(host, ':') >= 0) ? `[${host}]` : host;
	return `sip:${user ? user + '@' : ''}${h}${port != 5060 ? ':' + port : ''}${tls ? '\\;transport=tls' : ''}`;
}

function trunk_blocks(m, t, net) {
	let id = `trunk-${t['.name']}`;
	let tls = (t.transport == 'tls');
	let reg = (t.mode == 'register');
	let proxy = t.outbound_proxy ? `sip:${t.outbound_proxy}\\;lr` : null;
	let from_user = t.from_user ?? ((t.cid_method != 'from' && reg) ? t.username : null);
	let out = [];

	if (reg) {
		push(out, section(id, [
			[ 'type', 'registration' ],
			[ 'transport', transport_of(t, net) ],
			[ 'outbound_auth', id ],
			[ 'server_uri', sip_uri(null, t.host, t.port, tls) ],
			[ 'client_uri', sip_uri(t.username, t.host, t.port, tls) ],
			[ 'expiration', t.expiry ],
			[ 'retry_interval', 60 ],
			[ 'forbidden_retry_interval', 600 ],
			[ 'max_retries', 10000 ],
			[ 'outbound_proxy', proxy ],
			[ 'line', 'yes' ],
			[ 'endpoint', id ],
		]));
		push(out, section(id, [
			[ 'type', 'auth' ],
			[ 'auth_type', 'userpass' ],
			[ 'username', t.auth_user ?? t.username ],
			[ 'password', t.secret ],
		]));
	}

	push(out, section(id, [
		[ 'type', 'aor' ],
		[ 'contact', sip_uri(null, t.host, t.port, tls) ],
		[ 'qualify_frequency', t.qualify ],
	]));

	push(out, section(id, [
		[ 'type', 'endpoint' ],
		[ 'transport', transport_of(t, net) ],
		[ 'context', `tr-${t['.name']}-in` ],
		[ 'disallow', 'all' ],
		[ 'allow', join(',', t.codec) ],
		reg ? [ 'outbound_auth', id ] : null,
		[ 'aors', id ],
		[ 'outbound_proxy', proxy ],
		[ 'dtmf_mode', t.dtmf_mode ],
		[ 'direct_media', 'no' ],
		[ 'rtp_symmetric', 'yes' ],
		[ 'rewrite_contact', 'yes' ],
		[ 'from_user', from_user ],
		[ 'from_domain', t.from_domain ],
		[ 'send_pai', yesno(t.cid_method == 'pai') ],
		[ 'send_rpid', yesno(t.cid_method == 'rpid') ],
		[ 'trust_id_inbound', yesno(t.trust_rpid) ],
		[ 'user_eq_phone', yesno(t.user_eq_phone) ],
		t.srtp ? [ 'media_encryption', 'sdes' ] : null,
		[ 'language', m.settings.sound_language ],
	]));

	let ident = [
		[ 'type', 'identify' ],
		[ 'endpoint', id ],
		[ 'match', t.host ],
	];
	for (let x in t.match)
		push(ident, [ 'match', x ]);
	push(out, section(id, ident));

	out[0] = `; ${t['.name']}: ${t.name}\n` + out[0];
	return out;
}

export function render_pjsip(m, net) {
	let blocks = [
		section('global', [
			[ 'type', 'global' ],
			[ 'user_agent', 'YunaPBX' ],
		]),
		transport(m, net, false),
		tls_on(net) ? transport(m, net, true) : null,
	];
	for (let ph in m.phone)
		if (ph.enabled)
			push(blocks, ...phone_blocks(m, ph, net));
	for (let t in m.trunk)
		if (t.enabled && t.mode != 'dongle')
			push(blocks, ...trunk_blocks(m, t, net));
	return file(blocks);
};
