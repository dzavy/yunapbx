// GSM dongles (dongle.uc): validation, device status, sending, receiving.
'use strict';

import * as fs from 'fs';
import { validate } from 'yunapbx.validate';
import { parse_devices, receive, send, log_read, render_sms_conf, dongles } from 'yunapbx.dongle';
import { ok, is, done, cfg, has } from 'lib';

let tmp = `/tmp/yunapbx-dongle-${time()}`;
fs.mkdir(tmp);

let conf = (...extra) => cfg(
	[ 'settings', 'settings', { storage: tmp } ],
	[ 'smtp', 'smtp', { host: 'mail.example.com', from: 'pbx@example.com' } ],
	[ 'gsm', 'trunk', { name: 'GSM', mode: 'dongle', imei: '358123456789012', sms_email: [ 'a@example.com' ] } ],
	...extra
);

// --- validation ---------------------------------------------------------------
let v = validate(conf(), { modules: { dongle: true } });
ok(!length(v.errors), 'dongle trunk needs no host');
is(map(dongles(v.model), (t) => t['.name']), [ 'gsm' ], 'active dongles');

v = validate(conf());
ok(!length(v.errors) && has(v.warnings, 'gsm', 'mode'), 'warning without yunapbx-dongle');
is(length(dongles(v.model)), 0, 'and the trunk is off');
ok(!v.model.trunk[0].enabled, 'trunk disabled in the model');

v = validate(conf([ 'gsm2', 'trunk', { name: 'Two', mode: 'dongle', imei: '358123456789012' } ],
	[ 'gsm3', 'trunk', { name: 'Three', mode: 'dongle' } ],
	[ 'sip', 'trunk', { name: 'SIP', mode: 'ip' } ]), { modules: { dongle: true } });
ok(has(v.errors, 'gsm2', 'imei'), 'duplicate IMEI');
ok(has(v.errors, 'gsm3', 'imei'), 'IMEI required');
ok(has(v.errors, 'sip', 'host'), 'SIP trunks still need a host');
v = validate(conf([ 'gsm4', 'trunk', { name: 'Four', mode: 'dongle', imei: '1234', rxgain: '-21' } ]), { modules: { dongle: true } });
ok(has(v.errors, 'gsm4', 'imei') && has(v.errors, 'gsm4', 'rxgain'), 'IMEI and gain checked');
v = validate(conf([ 'gsm5', 'trunk', { name: 'Five', mode: 'dongle', imei: '358123456789014', max_calls: '2' } ]), { modules: { dongle: true } });
ok(!length(v.errors) && has(v.warnings, 'gsm5', 'max_calls'), 'a modem carries one call: max_calls ignored with a warning');
v = validate(conf([ 'sip2', 'trunk', { name: 'SIP', mode: 'ip', host: '192.0.2.1', max_calls: '0' } ]), { modules: { dongle: true } });
ok(has(v.errors, 'sip2', 'max_calls'), 'max_calls at least 1');

let m = validate(conf([ 'off', 'trunk', { name: 'Off', mode: 'dongle', imei: '358123456789013', enabled: '0' } ]),
	{ modules: { dongle: true } }).model;

// --- device status --------------------------------------------------------------
let row = (id, state, rssi, prov, num) =>
	sprintf('%-12s %-5d %-10s %-4d %-4d %-7d %-14s %-10s %-17s %-16s %-16s %-14s',
		id, 0, state, rssi, 5, 4, prov, 'E1550', '11.608.12.02.21', '358123456789012', '230011234567890', num);
let out = 'Privilege escalation protection disabled!\n' +
	sprintf('%-12s %-5s %-10s %-4s %-4s %-7s %-14s %-10s %-17s %-16s %-16s %-14s\n',
		'ID', 'Group', 'State', 'RSSI', 'Mode', 'Submode', 'Provider Name', 'Model', 'Firmware', 'IMEI', 'IMSI', 'Number') +
	row('gsm', 'Free', 20, 'T-Mobile CZ', '+420777000111') + '\n' +
	row('off', 'Not connec', 99, 'NONE', 'Unknown') + '\n';
let d = parse_devices(out);
is([ d.gsm.state, d.gsm.rssi, d.gsm.dbm, d.gsm.provider, d.gsm.number, d.gsm.imei ],
	[ 'Free', 20, -73, 'T-Mobile CZ', '+420777000111', '358123456789012' ], 'device row, provider with a space');
is([ d.off.rssi, d.off.dbm ], [ 99, null ], 'unknown signal');
is(parse_devices('No such command'), {}, 'nothing when chan_dongle is not loaded');

// --- sending ---------------------------------------------------------------------
let ast = `${tmp}/asterisk`;
fs.writefile(ast, `#!/bin/sh\nprintf '%s\\n' "$2" >> '${tmp}/cli'\necho "No ethernet interface found for seeding global EID."\ncase "$2" in *nosuch*) echo "Device nosuch not found";; *) echo "[gsm] SMS queued for send";; esac\n`);
fs.chmod(ast, 493);
let log = `${tmp}/sms.log`;
let o = { bin: ast, log: log, now: 1700000000 };

let r = send(m, o, 'sms', 'gsm', '+420777000222', 'Hi "you"\\ there,\nok');
ok(r.ok, 'SMS queued');
is(trim(fs.readfile(`${tmp}/cli`)), 'dongle sms gsm +420777000222 "Hi \\"you\\"\\\\ there, ok"', 'one quoted CLI argument');
is(log_read(log)[0], { time: 1700000000, trunk: 'gsm', dir: 'out', kind: 'sms', number: '+420777000222', text: 'Hi "you"\\ there, ok' }, 'logged');

ok(send(m, o, 'sms', 'gsm', '12; reboot', 'x').error, 'number checked');
ok(send(m, o, 'sms', 'gsm', '123', '').error, 'empty text refused');
ok(send(m, o, 'sms', 'gsm', '123', 'a\x01b').error, 'control characters refused');
ok(send(m, o, 'sms', 'off', '123', 'x').error, 'disabled dongle refused');
ok(send(m, o, 'sms', 'smtp', '123', 'x').error, 'not a trunk');
ok(send(m, o, 'ussd', 'gsm', null, '*100# ; x').error, 'USSD code checked');
fs.unlink(`${tmp}/cli`);
ok(send(m, o, 'ussd', 'gsm', null, '*100#').ok, 'USSD queued');
is(trim(fs.readfile(`${tmp}/cli`)), 'dongle ussd gsm *100#', 'USSD command');
m.trunk[0]['.name'] = 'nosuch';
is(send(m, o, 'sms', 'nosuch', '123', 'x').error, 'Device nosuch not found', 'CLI error passed on');
m.trunk[0]['.name'] = 'gsm';

// --- receiving (sms-in) ----------------------------------------------------------------
let sconf = `${tmp}/yunapbx-sms.json`;
let rendered = json(render_sms_conf(m));
is(rendered.trunks, { gsm: { name: 'GSM', email: [ 'a@example.com' ] } }, 'sms-in settings: active dongles only');
rendered.log = log;
fs.writefile(sconf, sprintf('%J', rendered));
let mail = `${tmp}/msmtp`;
fs.writefile(mail, `#!/bin/sh\necho "$@" > '${tmp}/mail-args'\ncat > '${tmp}/mail'\n`);
fs.chmod(mail, 493);
let ro = { conf: sconf, msmtp: mail, msmtprc: '/x/msmtprc', now: 1700000100 };

r = receive(ro, 'gsm', 'sms', '+420777000333', b64enc('Ahoj, příteli'));
ok(r.logged && r.mailed, 'logged and mailed');
is(log_read(log, 1)[0], { time: 1700000100, trunk: 'gsm', dir: 'in', kind: 'sms', number: '+420777000333', text: 'Ahoj, příteli' }, 'received SMS logged');
let msg = fs.readfile(`${tmp}/mail`);
ok(index(msg, 'To: a@example.com\r\n') >= 0 && index(msg, 'From: pbx@example.com\r\n') >= 0, 'mail headers');
ok(index(msg, `Subject: =?UTF-8?B?${b64enc('SMS from +420777000333 (GSM)')}?=`) >= 0, 'encoded subject');
let body = b64dec(join('', slice(split(msg, '\r\n\r\n')[1] ? split(split(msg, '\r\n\r\n')[1], '\r\n') : [], 0)));
ok(index(body, 'Ahoj, příteli') >= 0 && index(body, 'Date: 2023-11-14 22:15:00 UTC') >= 0, 'mail body');
is(trim(fs.readfile(`${tmp}/mail-args`)), '-C /x/msmtprc -t', 'msmtp arguments');

fs.unlink(`${tmp}/mail`);
r = receive(ro, 'gsm', 'ussd', 'ussd', b64enc('Balance: 100 CZK'));
ok(r.logged && r.mailed == null && !fs.stat(`${tmp}/mail`), 'USSD reply logged, not mailed');
is(log_read(log, 1)[0].number, '', 'USSD has no sender');
is(receive(ro, 'gsm', 'sms', '1; rm', b64enc('x')).logged, true, 'odd sender still logged');
is(log_read(log, 1)[0].number, '', 'without the sender');
ok(receive(ro, 'nosuch', 'sms', '1', 'eA==').error, 'unknown trunk');
ok(receive(ro, 'gsm', 'mms', '1', 'eA==').error, 'unknown kind');
ok(receive({ conf: `${tmp}/missing` }, 'gsm', 'sms', '1', 'eA==').error, 'no settings');

is(length(log_read(log, 2)), 2, 'limit');
is(length(log_read(log, 100, 'other')), 0, 'filter by trunk');

system(`rm -rf '${tmp}'`);
done();
