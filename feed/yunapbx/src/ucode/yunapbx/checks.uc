// SPDX-License-Identifier: GPL-2.0-or-later
//
// Primitive value checks. Each returns null when the value is valid, or an
// error message. Values reach generated Asterisk files, so the checks are
// strict allow-lists; anything that could inject configuration is rejected.
'use strict';

export function has_control_chars(v, allow_newline) {
	for (let i = 0; i < length(v); i++) {
		let c = ord(v, i);
		if (allow_newline && (c == 10 || c == 9))
			continue;
		if (c < 32 || c == 127)
			return true;
	}
	return false;
};

export function re(regex, msg) {
	return (v) => match(v, regex) ? null : msg;
};

export function uint(min, max) {
	return (v) => {
		if (!match(v, /^[0-9]+$/) || length(v) > 9)
			return 'must be a whole number';
		let n = int(v);
		if (n < min || n > max)
			return `must be between ${min} and ${max}`;
		return null;
	};
};

export function oneof(...allowed) {
	return (v) => (v in allowed) ? null : `must be one of: ${join(', ', allowed)}`;
};

export function is_ipv4(v) {
	let m = match(v, /^([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$/);
	if (!m)
		return false;
	for (let i = 1; i <= 4; i++)
		if (int(m[i]) > 255)
			return false;
	return true;
};

export function is_ipv6(v) {
	return index(v, ':') >= 0 && length(v) <= 45 &&
		match(v, /^[0-9A-Fa-f:.]+$/) != null && index(v, ':::') < 0;
};

export function is_hostname(v) {
	return length(v) <= 253 &&
		match(v, /^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$/) != null;
};

function host(v) {
	return (is_ipv4(v) || is_ipv6(v) || is_hostname(v)) ? null : 'must be a hostname or IP address';
}

function cidr(v) {
	let m = match(v, regexp('^([^/]+)/([0-9]{1,3})$'));
	if (m && is_ipv4(m[1]) && int(m[2]) <= 32)
		return null;
	if (m && is_ipv6(m[1]) && int(m[2]) <= 128)
		return null;
	if (is_ipv4(v) || is_ipv6(v))
		return null;
	return 'must be an IP address or network, e.g. 192.0.2.0/24';
}

function path(v) {
	if (!match(v, regexp('^/[A-Za-z0-9._/-]*$')))
		return 'must be an absolute path using only letters, digits, ".", "_", "-" and "/"';
	for (let part in split(v, '/'))
		if (part == '..' || part == '.')
			return 'must not contain "." or ".." path components';
	return null;
}

// Free text that Asterisk may see (voicemail e-mail subject/body). Asterisk
// expands ${...} in it, so only the voicemail placeholders ${VM_*} may be
// used; anything else could call dialplan functions.
function text(v) {
	if (match(v, /[];[|]/))
		return 'must not contain ; [ ] or |';
	if (index(replace(v, /\$\{VM_[A-Z]+\}/g, ''), '$') >= 0)
		return 'may only use ${VM_...} placeholders, no other "$"';
	return null;
}

// Printable ASCII without space, quotes, ';' (comment character in Asterisk
// config files) and backslash (escape character).
function password(v) {
	if (length(v) > 128)
		return 'must be at most 128 characters';
	for (let i = 0; i < length(v); i++) {
		let c = ord(v, i);
		if (c <= 32 || c >= 127 || c == 34 || c == 39 || c == 59 || c == 92)
			return 'must be printable ASCII without spaces, quotes, ";" or "\\"';
	}
	return null;
}

// Display names: letters (incl. any UTF-8), digits, space and . _ ' -
function label(v) {
	if (length(v) > 64)
		return 'must be at most 64 characters';
	for (let i = 0; i < length(v); i++) {
		let c = ord(v, i);
		if (c >= 128)
			continue;
		let ch = substr(v, i, 1);
		if (!match(ch, /^[A-Za-z0-9 ._'-]$/))
			return `must not contain "${ch}"`;
	}
	return null;
}

// Sound reference: an uploaded/recorded sound by name ("welcome"), or a
// prompt shipped with Asterisk ("system:vm-intro", "system:digits/1").
function sound(v) {
	if (match(v, /^[a-z0-9_-]{1,32}$/))
		return null;
	let m = match(v, /^system:([a-z0-9_-]{1,32}(\/[a-z0-9_-]{1,32})?)$/);
	if (m)
		return null;
	return 'must be a sound name (a-z, 0-9, _ -) or system:<prompt>';
}

// IVR value: literal text or a reference to an IVR variable, "${NAME}".
function ivr_value(v) {
	if (match(v, /^\$\{[A-Za-z][A-Za-z0-9_]{0,23}\}$/))
		return null;
	if (match(v, /^[A-Za-z0-9 _.+*#-]{1,64}$/))
		return null;
	return 'must be ${NAME} or up to 64 letters, digits, spaces or _ . + * # -';
}

export const check = {
	bool:      oneof('0', '1'),
	port:      uint(1, 65535),
	rtp_port:  uint(1024, 65535),
	digits3:   re(/^[0-9]{1,3}$/, 'must be 1 to 3 digits'),
	prefix:    re(/^[0-9]{1,6}$/, 'must be 1 to 6 digits'),
	timezone:  re(regexp('^[A-Za-z]+(/[A-Za-z0-9_+-]+){0,2}$'), 'must be an IANA timezone name, e.g. Europe/London'),
	language:  re(/^[a-z]{2}(_[A-Za-z]{2})?$/, 'must be a language code, e.g. en or en_GB'),
	username:  re(/^[A-Za-z0-9._@+-]{1,64}$/, 'may only contain letters, digits and . _ @ + -'),
	email:     re(/^[A-Za-z0-9._%+-]{1,64}@[A-Za-z0-9.-]{1,253}$/, 'must be an e-mail address'),
	password:  password,
	// Generated phone secrets; long and simple.
	secret:    re(/^[A-Za-z0-9._~+-]{12,64}$/, 'must be 12 to 64 letters, digits or . _ ~ + -'),
	pin:       re(/^[0-9]{4,12}$/, 'must be 4 to 12 digits'),
	extension: re(/^[0-9]{2,6}$/, 'must be 2 to 6 digits'),
	dialstr:   re(/^[0-9*#+]{1,32}$/, 'may only contain digits, *, # and +'),
	dialprefix: re(/^[0-9*#+]{0,16}$/, 'may only contain digits, *, # and +'),
	// Reference to another section by name.
	ref:       re(/^[a-z0-9_]{1,24}$/, 'must be a section name (a-z, 0-9, _)'),
	dest:      re(/^[a-z]+(:[A-Za-z0-9_+*#]+){1,2}$/, 'must be a destination like phone:alice'),
	text:      text,
	codec:     oneof('g722', 'alaw', 'ulaw'),
	dtmf:      oneof('rfc4733', 'inband', 'info', 'auto'),
	label:     label,
	host:      host,
	cidr:      cidr,
	path:      path,
	sound:     sound,
	varname:   re(/^[A-Za-z][A-Za-z0-9_]{0,23}$/, 'must be a variable name (letters, digits, _; max. 24)'),
	ivr_value: ivr_value,
	dtmf_key:  re(/^[0-9*#]$/, 'must be one of 0-9, * or #'),
};
