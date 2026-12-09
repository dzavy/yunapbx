// SPDX-License-Identifier: GPL-2.0-or-later
//
// GSM USB modems through chan_dongle (package yunapbx-dongle).
//
// A dongle is a trunk with mode "dongle", found by its IMEI. Calls go out
// with Dial(Dongle/<trunk>/<number>) and come in at tr-<trunk>-in like any
// trunk. chan_dongle hands received SMS and USSD replies to the "sms" and
// "ussd" extensions of the same context; the dialplan passes them, base64
// encoded, to /usr/libexec/yunapbx/sms-in, which calls receive() below to
// log them and send them on by e-mail.
//
// The log is one JSON object per line in sms_dir(model)/sms.log:
//   { time, trunk, dir: "in"|"out", kind: "sms"|"ussd", number, text }
'use strict';

import * as fs from 'fs';
import { section, file } from 'yunapbx.conf';
import { by_name, enabled, media_dir } from 'yunapbx.model';
import { mail_enabled, MSMTPRC } from 'yunapbx.voicemail';
import { rx } from 'yunapbx.asterisk';
import { shell_quote, chown_names } from 'yunapbx.util';

export const SMS_CONF = 'yunapbx-sms.json';
const LOG_MAX = 262144;   // bytes; then keep the newest LOG_KEEP lines
const LOG_KEEP = 500;

// Enabled dongle trunks; none unless the package is installed.
export function dongles(m) {
	if (!m.modules?.dongle)
		return [];
	return filter(enabled(m.trunk), (t) => t.mode == 'dongle');
};

export function sms_dir(m) {
	return `${media_dir(m)}/sms`;
};

export function render_dongle(m) {
	if (!m.modules?.dongle)
		return null;
	let blocks = [
		section('general', [
			[ 'interval', 15 ],
			[ 'smsdb', '/var/lib/asterisk/smsdb' ],
			[ 'csmsttl', 600 ],
		]),
		section('defaults', [
			[ 'context', 'yuna-reject' ],
			[ 'group', 0 ],
			[ 'autodeletesms', 'yes' ],
			[ 'resetdongle', 'yes' ],
			[ 'u2diag', -1 ],
			[ 'usecallingpres', 'yes' ],
			[ 'callingpres', 'allowed_passed_screen' ],
			[ 'disablesms', 'no' ],
			[ 'language', 'en' ],
			[ 'callwaiting', 'auto' ],
			[ 'initstate', 'start' ],
			// Incoming calls go to the SIM's own number when the network
			// tells it, else to "s".
			[ 'exten', 's' ],
			[ 'dtmf', 'relax' ],
		]),
	];
	for (let t in dongles(m))
		push(blocks, section(t['.name'], [
			[ 'imei', t.imei ],
			[ 'context', `tr-${t['.name']}-in` ],
			[ 'rxgain', t.rxgain ],
			[ 'txgain', t.txgain ],
		]));
	return file(blocks);
};

// Settings for sms-in, which runs as the asterisk user and cannot read the
// UCI configuration.
export function render_sms_conf(m) {
	if (!m.modules?.dongle)
		return null;
	let trunks = {};
	for (let t in dongles(m))
		trunks[t['.name']] = { name: t.name, email: t.sms_email ?? [] };
	return sprintf('%.2J\n', {
		log: `${sms_dir(m)}/sms.log`,
		from: m.smtp.from ?? null,
		mail: mail_enabled(m),
		trunks: trunks,
	});
};

// ---------------------------------------------------------------------------
// The SMS log

function log_append(path, rec) {
	let st = fs.stat(path);
	if (st && st.size > LOG_MAX) {
		// Rewrite in place so the file keeps its owner (asterisk).
		let lines = filter(split(fs.readfile(path) ?? '', '\n'), length);
		let keep = slice(lines, -LOG_KEEP);
		let f = fs.open(path, 'w');
		if (f) {
			f.write(join('\n', keep) + '\n');
			f.close();
		}
	}
	let f = fs.open(path, 'a');
	if (!f)
		return false;
	f.write(sprintf('%J\n', rec));
	f.close();
	// Private (Asterisk runs System() with umask 0), and writable by
	// sms-in when rpcd (root) wrote the first line.
	if (!st) {
		fs.chmod(path, 416);  // 0640
		chown_names(path, 'asterisk:asterisk');
	}
	return true;
}

// Newest first. trunk: only this trunk's messages when set.
export function log_read(path, limit, trunk) {
	let out = [];
	let lines = split(fs.readfile(path) ?? '', '\n');
	for (let i = length(lines) - 1; i >= 0 && length(out) < (limit ?? 200); i--) {
		if (lines[i] == '')
			continue;
		let r = json(lines[i]);
		if (type(r) != 'object' || (trunk != null && r.trunk != trunk))
			continue;
		push(out, r);
	}
	return out;
};

// ---------------------------------------------------------------------------
// Receiving (sms-in)

function utc(t) {
	let g = gmtime(t);
	return sprintf('%04d-%02d-%02d %02d:%02d:%02d UTC', g.year, g.mon, g.mday, g.hour, g.min, g.sec);
}

function mail_header(v) {
	return `=?UTF-8?B?${b64enc(v)}?=`;
}

function send_mail(opts, conf, to, subject, body) {
	let cmd = `${opts.msmtp ?? '/usr/bin/msmtp'} -C ${shell_quote(opts.msmtprc ?? MSMTPRC)} -t`;
	let p = fs.popen(cmd, 'w');
	if (!p)
		return false;
	p.write(join('\r\n', [
		`From: ${conf.from}`,
		`To: ${join(', ', to)}`,
		`Subject: ${mail_header(subject)}`,
		'MIME-Version: 1.0',
		'Content-Type: text/plain; charset=UTF-8',
		'Content-Transfer-Encoding: base64',
		'',
		...map(match(b64enc(body), /.{1,76}/g) ?? [ [ '' ] ], (x) => x[0]),
		'',
	]));
	return p.close() == 0;
}

// kind: "sms" or "ussd"; from: the sender (digits); b64: the text.
// opts: { conf (path), msmtp, msmtprc, now } for tests.
export function receive(opts, trunk, kind, from, b64) {
	opts ??= {};
	let conf = json(fs.readfile(opts.conf ?? `/var/etc/yunapbx/${SMS_CONF}`) ?? 'null');
	if (type(conf) != 'object')
		return { error: 'no SMS configuration' };
	let t = conf.trunks?.[trunk];
	if (!t)
		return { error: 'unknown trunk' };
	if (!(kind in [ 'sms', 'ussd' ]))
		return { error: 'invalid kind' };
	from = (kind == 'ussd') ? '' : (match(from ?? '', /^\+?[0-9]{1,32}$/) ? from : '');
	let text = b64dec(b64 ?? '') ?? '';

	let rec = { time: opts.now ?? time(), trunk: trunk, dir: 'in', kind: kind, number: from, text: text };
	let res = { logged: log_append(conf.log, rec) };
	if (kind == 'sms' && conf.mail && conf.from && length(t.email)) {
		let who = length(from) ? from : 'unknown';
		res.mailed = send_mail(opts, conf, t.email, `SMS from ${who} (${t.name})`,
			`From: ${who}\nTo: ${t.name}\nDate: ${utc(rec.time)}\n\n${text}\n`);
	}
	return res;
};

// ---------------------------------------------------------------------------
// Sending and status (rpcd)

// "dongle show devices" prints fixed-width columns (cli.c FORMAT2).
const COLUMNS = [
	[ 'id', 12 ], [ 'group', 5 ], [ 'state', 10 ], [ 'rssi', 4 ], [ 'mode', 4 ],
	[ 'submode', 7 ], [ 'provider', 14 ], [ 'model', 10 ], [ 'firmware', 17 ],
	[ 'imei', 16 ], [ 'imsi', 16 ], [ 'number', 14 ],
];

// { "<device>": { state, rssi, dbm, provider, model, imei, imsi, number } }
export function parse_devices(out) {
	let res = {}, seen_header = false;
	for (let l in split(out ?? '', '\n')) {
		if (!seen_header) {
			seen_header = match(l, /^ID +Group +State/) != null;
			continue;
		}
		if (length(trim(l)) == 0)
			continue;
		let d = {}, pos = 0;
		for (let c in COLUMNS) {
			d[c[0]] = trim(substr(l, pos, c[1]));
			pos += c[1] + 1;
		}
		if (d.id == '')
			continue;
		let rssi = match(d.rssi, /^[0-9]+$/) ? int(d.rssi) : null;
		res[d.id] = {
			state: d.state,
			rssi: rssi,
			// 0..31 map to -113..-51 dBm; 99 = unknown.
			dbm: (rssi != null && rssi <= 31) ? -113 + 2 * rssi : null,
			provider: d.provider,
			model: d.model,
			imei: d.imei,
			imsi: d.imsi,
			number: d.number,
		};
	}
	return res;
};

export function devices(bin) {
	return parse_devices(rx(bin, 'dongle show devices').output);
};

function dongle_trunk(m, name) {
	let t = by_name(m.trunk, name);
	if (!t || t.mode != 'dongle')
		return null;
	return (t.enabled && m.modules?.dongle) ? t : null;
}

// Asterisk's CLI splits on spaces unless quoted; \ escapes the next char.
function cli_quote(v) {
	return '"' + replace(v, /(["\\])/g, '\\$1') + '"';
}

// Queue an SMS or a USSD request. opts: { bin, log } for tests.
// kind "sms": number + text; kind "ussd": text is the code (*100#).
export function send(m, opts, kind, trunk, number, text) {
	let t = dongle_trunk(m, trunk);
	if (!t)
		return { error: 'not an active dongle trunk' };
	let cmd;
	if (kind == 'sms') {
		if (!match(number ?? '', /^\+?[0-9]{2,20}$/))
			return { error: 'invalid number' };
		text = replace(text ?? '', /[\r\n\t]+/g, ' ');
		if (!length(trim(text)) || length(text) > 1000)
			return { error: 'the message must have 1 to 1000 characters' };
		for (let i = 0; i < length(text); i++)
			if (ord(text, i) < 32 || ord(text, i) == 127)
				return { error: 'invalid character in message' };
		cmd = `dongle sms ${t['.name']} ${number} ${cli_quote(text)}`;
	}
	else if (kind == 'ussd') {
		if (!match(text ?? '', /^[0-9*#]{2,30}$/))
			return { error: 'invalid USSD code' };
		number = '';
		cmd = `dongle ussd ${t['.name']} ${text}`;
	}
	else
		return { error: 'invalid kind' };

	let r = rx(opts?.bin ?? '/usr/sbin/asterisk', cmd);
	// The answer is the last line; the CLI may print warnings first.
	let lines = filter(split(trim(r.output ?? ''), '\n'), length);
	let out = trim(lines[length(lines) - 1] ?? '');
	if (r.code != 0 || !match(out, /queued/i))
		return { error: length(out) ? out : 'Asterisk did not accept the request' };
	log_append(opts?.log ?? `${sms_dir(m)}/sms.log`,
		{ time: opts?.now ?? time(), trunk: trunk, dir: 'out', kind: kind, number: number, text: text });
	return { ok: true, output: out };
};
