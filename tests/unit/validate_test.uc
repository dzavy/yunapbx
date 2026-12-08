// Unit tests for yunapbx.validate. Run via tests/run.sh.
'use strict';

import { validate } from 'yunapbx.validate';

let count = 0, failures = 0;

function ok(cond, name) {
	count++;
	if (cond) {
		print(`ok ${count} - ${name}\n`);
	}
	else {
		failures++;
		print(`not ok ${count} - ${name}\n`);
	}
}

// Build a raw section the way uci get_all() returns it.
function sec(name, stype, opts, idx) {
	let s = { '.name': name, '.type': stype, '.index': idx ?? 0, '.anonymous': false };
	for (let k, v in (opts ?? {}))
		s[k] = v;
	return s;
}

function cfg(...sections) {
	let out = {};
	for (let s in sections)
		out[s['.name']] = s;
	return out;
}

function has(list, section, option) {
	for (let e in list)
		if (e.section == section && e.option == option)
			return true;
	return false;
}

let r;

// --- defaults -------------------------------------------------------------
r = validate(null);
ok(length(r.errors) == 0, 'empty config validates');
ok(r.model.network.sip_port === 5060, 'default sip_port is int 5060');
ok(r.model.settings.sip_message === true, 'default sip_message is true');
ok(type(r.model.network.local_net) == 'array' && length(r.model.network.local_net) == 0, 'default local_net is empty list');
ok(r.model.network.external_address == null, 'unset external_address is null');

// --- conversion -----------------------------------------------------------
r = validate(cfg(
	sec('network', 'network', { sip_port: '5070', open_wan: '1', local_net: [ '192.168.1.0/24', '' ] }),
	sec('settings', 'settings', { intl_prefix: '', sip_message: '0' }, 1)
));
ok(length(r.errors) == 0, 'valid values accepted');
ok(r.model.network.sip_port === 5070, 'sip_port converted to int');
ok(r.model.network.open_wan === true, "bool '1' converted to true");
ok(r.model.settings.sip_message === false, "bool '0' converted to false");
ok(r.model.settings.intl_prefix == '00', 'empty string falls back to default');
ok(length(r.model.network.local_net) == 1, 'empty list items are dropped');

// --- control characters / injection ---------------------------------------
r = validate(cfg(sec('network', 'network', { external_address: 'pbx.example.com\n[evil]\nexten => _X.,1,System(reboot)' })));
ok(has(r.errors, 'network', 'external_address'), 'newline injection rejected');

r = validate(cfg(sec('smtp', 'smtp', { user: 'user\tname' })));
ok(has(r.errors, 'smtp', 'user'), 'tab character rejected');

r = validate(cfg(sec('voicemail', 'voicemail', { email_body: 'Hello\r\nWorld' })));
ok(has(r.errors, 'voicemail', 'email_body'), 'CR/LF in free text rejected');

r = validate(cfg(sec('voicemail', 'voicemail', { email_subject: 'New voicemail from ${VM_CALLERID}' })));
ok(length(r.errors) == 0, 'placeholders allowed in free text');

// --- addresses --------------------------------------------------------------
r = validate(cfg(sec('network', 'network', { external_address: '203.0.113.5', local_net: [ 'fd00::/64', '10.0.0.0/8' ] })));
ok(length(r.errors) == 0, 'IPv4 address and IPv6/IPv4 CIDRs accepted');

r = validate(cfg(sec('network', 'network', { local_net: [ '300.1.1.1/24' ] })));
ok(has(r.errors, 'network', 'local_net'), 'IPv4 octet > 255 rejected');

r = validate(cfg(sec('network', 'network', { external_address: '-bad-.example.com' })));
ok(has(r.errors, 'network', 'external_address'), 'invalid hostname rejected');

// --- unknown things are warnings, not errors -------------------------------
r = validate(cfg(
	sec('alice', 'phone', { number: '201' }),
	sec('settings', 'settings', { no_such_option: 'x' }, 1)
));
ok(length(r.errors) == 0, 'unknown section type / option are not errors');
ok(has(r.warnings, 'alice', null), 'unknown section type warns');
ok(has(r.warnings, 'settings', 'no_such_option'), 'unknown option warns');

// --- section names ----------------------------------------------------------
r = validate(cfg(sec('Bad-Name', 'settings', {})));
ok(has(r.errors, 'Bad-Name', null), 'singleton with wrong name rejected');

print(`1..${count}\n`);
exit(failures ? 1 : 0);
