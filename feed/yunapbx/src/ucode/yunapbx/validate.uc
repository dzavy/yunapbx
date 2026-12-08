// SPDX-License-Identifier: GPL-2.0-or-later
//
// Server-side validation of /etc/config/yunapbx.
//
// Every value that ends up in a generated Asterisk file passes through here.
// UCI can be edited outside LuCI, so client-side checks are never trusted.
// Values that could inject Asterisk configuration are REJECTED, not escaped.
'use strict';

// ---------------------------------------------------------------------------
// Primitive checks. Each returns null when valid, or an error message.
// ---------------------------------------------------------------------------

// Reject ASCII control characters (incl. newline, CR, NUL, DEL) everywhere.
function has_control_chars(v) {
	for (let i = 0; i < length(v); i++) {
		let c = ord(v, i);
		if (c < 32 || c == 127)
			return true;
	}
	return false;
}

function re_check(re, msg) {
	return (v) => match(v, re) ? null : msg;
}

function uint_check(min, max) {
	return (v) => {
		if (!match(v, /^[0-9]+$/))
			return 'must be a whole number';
		let n = int(v);
		if (n < min || n > max)
			return `must be between ${min} and ${max}`;
		return null;
	};
}

function enum_check(...allowed) {
	return (v) => (v in allowed) ? null : `must be one of: ${join(', ', allowed)}`;
}

function is_ipv4(v) {
	let m = match(v, /^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$/);
	if (!m)
		return false;
	for (let i = 1; i <= 4; i++)
		if (int(m[i]) > 255)
			return false;
	return true;
}

function is_ipv6(v) {
	// Deliberately simple: hex groups, colons, optional embedded IPv4.
	return index(v, ':') >= 0 && length(v) <= 45 &&
		match(v, /^[0-9A-Fa-f:.]+$/) != null && index(v, ':::') < 0;
}

function is_hostname(v) {
	return length(v) <= 253 &&
		match(v, /^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$/) != null;
}

function host_check(v) {
	return (is_ipv4(v) || is_ipv6(v) || is_hostname(v)) ? null : 'must be a hostname or IP address';
}

function cidr_check(v) {
	let m = match(v, regexp('^([^/]+)/([0-9]{1,3})$'));
	if (m && is_ipv4(m[1]) && int(m[2]) <= 32)
		return null;
	if (m && is_ipv6(m[1]) && int(m[2]) <= 128)
		return null;
	return 'must be a network in CIDR notation, e.g. 192.168.1.0/24';
}

function path_check(v) {
	if (!match(v, regexp('^/[A-Za-z0-9._/-]*$')))
		return 'must be an absolute path using only letters, digits, ".", "_", "-" and "/"';
	for (let part in split(v, '/'))
		if (part == '..' || part == '.')
			return 'must not contain "." or ".." path components';
	return null;
}

const check = {
	bool:      enum_check('0', '1'),
	port:      uint_check(1, 65535),
	rtp_port:  uint_check(1024, 65535),
	digits3:   re_check(/^[0-9]{1,3}$/, 'must be 1 to 3 digits'),
	prefix:    re_check(/^[0-9]{1,6}$/, 'must be 1 to 6 digits'),
	timezone:  re_check(regexp('^[A-Za-z]+(/[A-Za-z0-9_+-]+){0,2}$'), 'must be an IANA timezone name, e.g. Europe/London'),
	language:  re_check(/^[a-z]{2}(_[A-Za-z]{2})?$/, 'must be a language code, e.g. en or en_GB'),
	ifname:    re_check(/^[A-Za-z0-9_]{1,15}$/, 'must be an OpenWrt interface name'),
	username:  re_check(/^[A-Za-z0-9._@+-]{1,64}$/, 'may only contain letters, digits and . _ @ + -'),
	email:     re_check(/^[A-Za-z0-9._%+-]{1,64}@[A-Za-z0-9.-]{1,253}$/, 'must be an e-mail address'),
	// SMTP password is only ever written to a mail helper config, never into
	// Asterisk dialplan; still restrict it to printable ASCII without quotes.
	password:  re_check(/^[!#-&(-~]{1,128}$/, 'must be printable ASCII without quotes or spaces'),
	// Free text that Asterisk may see (e-mail subject/body). Control chars are
	// already rejected globally; also forbid characters with meaning in .conf.
	text:      re_check(/^[^];[|]*$/, 'must not contain ; [ ] or |'),
	host:      host_check,
	cidr:      cidr_check,
	path:      path_check,
};

// ---------------------------------------------------------------------------
// Schema. One entry per section type.
//   singleton: section must be named after its type (e.g. 'settings')
//   options:   name -> { check, type: 'int'|'bool'|'string', list, default }
// ---------------------------------------------------------------------------

export const SCHEMA = {
	settings: {
		singleton: true,
		options: {
			country_code:   { check: check.digits3 },
			intl_prefix:    { check: check.prefix, default: '00' },
			natl_prefix:    { check: check.prefix, default: '0' },
			timezone:       { check: check.timezone },
			sound_language: { check: check.language, default: 'en' },
			storage:        { check: check.path },
			ext_min_len:    { check: uint_check(2, 6), type: 'int', default: '3' },
			ext_max_len:    { check: uint_check(2, 6), type: 'int', default: '4' },
			sip_message:    { check: check.bool, type: 'bool', default: '1' },
		},
	},
	network: {
		singleton: true,
		options: {
			sip_port:         { check: check.port, type: 'int', default: '5060' },
			sip_tls_port:     { check: check.port, type: 'int' },
			rtp_start:        { check: check.rtp_port, type: 'int', default: '10000' },
			rtp_end:          { check: check.rtp_port, type: 'int', default: '10200' },
			external_address: { check: check.host },
			local_net:        { check: check.cidr, list: true },
			bind_interface:   { check: check.ifname, default: 'lan' },
			open_wan:         { check: check.bool, type: 'bool', default: '0' },
		},
	},
	smtp: {
		singleton: true,
		options: {
			host:     { check: check.host },
			port:     { check: check.port, type: 'int', default: '587' },
			tls:      { check: check.bool, type: 'bool', default: '1' },
			user:     { check: check.username },
			password: { check: check.password },
			from:     { check: check.email },
		},
	},
	voicemail: {
		singleton: true,
		options: {
			max_msg_secs:       { check: uint_check(10, 3600), type: 'int', default: '180' },
			attach:             { check: check.bool, type: 'bool', default: '1' },
			delete_after_email: { check: check.bool, type: 'bool', default: '0' },
			email_subject:      { check: check.text },
			email_body:         { check: check.text },
		},
	},
};

// ---------------------------------------------------------------------------

function convert(spec, v) {
	if (v == null)
		return null;
	switch (spec.type) {
	case 'int':  return int(v);
	case 'bool': return v == '1';
	default:     return v;
	}
}

function default_section(stype) {
	let out = {};
	for (let name, spec in SCHEMA[stype].options)
		out[name] = spec.list ? [] : convert(spec, spec.default);
	return out;
}

// Cross-field checks that a per-option check cannot express.
function cross_checks(model, err) {
	let n = model.network;
	if (n.rtp_start >= n.rtp_end)
		err('network', 'rtp_end', 'must be greater than rtp_start');
	else if (n.rtp_end - n.rtp_start > 20000)
		err('network', 'rtp_end', 'RTP range must not exceed 20000 ports');
	if (n.sip_port >= n.rtp_start && n.sip_port <= n.rtp_end)
		err('network', 'sip_port', 'must not be inside the RTP port range');
	if (n.sip_tls_port != null && n.sip_tls_port == n.sip_port)
		err('network', 'sip_tls_port', 'must differ from sip_port');

	let s = model.settings;
	if (s.ext_min_len > s.ext_max_len)
		err('settings', 'ext_max_len', 'must be greater than or equal to ext_min_len');
}

// Validate the raw output of uci get_all('yunapbx') (or null for no config).
// Returns { model, errors: [...], warnings: [...] }; errors and warnings are
// { section, option, message } objects. 'model' is only meaningful when there
// are no errors.
export function validate(raw) {
	let errors = [], warnings = [];
	let err  = (section, option, message) => push(errors,   { section: section, option: option, message: message });
	let warn = (section, option, message) => push(warnings, { section: section, option: option, message: message });

	let model = {};
	for (let stype in keys(SCHEMA))
		model[stype] = default_section(stype);

	raw = raw ?? {};
	let sections = map(keys(raw), (k) => raw[k]);
	sections = sort(sections, (a, b) => a['.index'] - b['.index']);

	for (let s in sections) {
		let name = s['.name'], stype = s['.type'];
		let schema = SCHEMA[stype];

		if (!schema) {
			warn(name, null, `unknown section type '${stype}' ignored`);
			continue;
		}
		if (schema.singleton && name != stype) {
			err(name, null, `section of type '${stype}' must be named '${stype}'`);
			continue;
		}
		if (!s['.anonymous'] && !match(name, /^[a-z0-9_]{1,24}$/)) {
			err(name, null, 'section name may only contain a-z, 0-9 and _ (max. 24 characters)');
			continue;
		}

		let out = model[stype];
		for (let opt in keys(s)) {
			if (substr(opt, 0, 1) == '.')
				continue;
			let spec = schema.options[opt];
			if (!spec) {
				warn(name, opt, 'unknown option ignored');
				continue;
			}

			let value = s[opt];
			let items;
			if (type(value) == 'array') {
				if (!spec.list) {
					err(name, opt, 'must be a single value, not a list');
					continue;
				}
				items = value;
			}
			else {
				items = [ value ];
			}

			let ok = true;
			for (let v in items) {
				let msg = null;
				if (type(v) != 'string')
					msg = 'must be a string';
				else if (has_control_chars(v))
					msg = 'must not contain control characters';
				else if (v != '')
					msg = spec.check(v);
				if (msg) {
					err(name, opt, msg);
					ok = false;
				}
			}
			if (!ok)
				continue;

			if (spec.list)
				out[opt] = filter(items, (v) => v != '');
			else if (value == '')
				out[opt] = convert(spec, spec.default);
			else
				out[opt] = convert(spec, value);
		}
	}

	if (!length(errors))
		cross_checks(model, err);

	return { model: model, errors: errors, warnings: warnings };
};
