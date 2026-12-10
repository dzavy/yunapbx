// SPDX-License-Identifier: GPL-2.0-or-later
//
// Diagnostics (spec 4.1 item 14): Asterisk log tail, test call to a phone,
// SIP message logging and a test e-mail. Used by the rpcd plugin.
'use strict';

import * as fs from 'fs';
import { rx, running } from 'yunapbx.asterisk';
import { enabled } from 'yunapbx.model';
import { render_msmtprc, mail_enabled } from 'yunapbx.voicemail';
import { run, shell_quote, write_file, read_file } from 'yunapbx.util';

const DEFAULTS = {
	asterisk: '/usr/sbin/asterisk',
	logdir:   '/var/log/asterisk',
	statedir: '/var/run/yunapbx',
	msmtp:    '/usr/bin/msmtp',
	logread:  '/sbin/logread',
	// SIP logging writes every message to RAM (/var/log): switch it off
	// again after this many seconds.
	sip_debug_secs: 900,
};

// Temporary logger channel holding the SIP trace (relative to astlogdir;
// gone on "logger reload" or restart).
const SIP_LOG = 'yunapbx-sip.log';

// Asterisk's lines in the system log, tagged "asterisk[pid]:" or
// "asterisk:". logread is logd's, or a wrapper from another syslog daemon
// (syslog-ng's runs grep -E on /var/log/messages), so its -e pattern must
// work as a basic and an extended regular expression, against "tag: text"
// (logd) and whole lines (wrapper): it only narrows the output, and
// LOG_LINE picks Asterisk's lines from what is printed.
const LOG_FILTER = 'asterisk[:[]';
const LOG_LINE = /(^| )asterisk(\[[0-9]+\])?: /;

function options(opts) {
	let o = { ...DEFAULTS };
	for (let k, v in (opts ?? {}))
		if (v != null)
			o[k] = v;
	return o;
}

function sip_flag(o) {
	return `${o.statedir}/sip_debug`;
}

function sip_debug_state(o) {
	let since = int(trim(read_file(sip_flag(o)) ?? '0'));
	if (!since)
		return { enabled: false };
	return { enabled: true, since: since, until: since + o.sip_debug_secs };
}

function tail(path, lines) {
	if (!fs.access(path, 'r'))
		return null;
	return run(`tail -n ${lines} ${shell_quote(path)}`).output;
}

// log: "messages" (Asterisk notices, warnings, errors and security events,
// from the system log; see render_logger) or "sip" (the SIP trace while SIP
// logging is on).
export function log_tail(opts, log, lines) {
	let o = options(opts);
	lines = int(lines ?? 200);
	if (!(lines >= 1 && lines <= 2000))
		lines = 200;
	if (log == 'sip') {
		let text = tail(`${o.logdir}/${SIP_LOG}`, lines);
		return { log: 'sip', text: text ?? '', ...sip_debug_state(o) };
	}
	let out = run(`${shell_quote(o.logread)} -e ${shell_quote(LOG_FILTER)}`).output ?? '';
	let keep = filter(split(out, '\n'), (l) => match(l, LOG_LINE));
	keep = slice(keep, -lines);
	return { log: 'messages', text: length(keep) ? join('\n', keep) + '\n' : '' };
};

function phone_by_number(m, number) {
	for (let ph in enabled(m.phone))
		if (ph.number == number)
			return ph;
	return null;
}

// Ring a phone and play a prompt when it is answered.
export function test_call(opts, m, number) {
	let o = options(opts);
	if (type(number) != 'string' || !match(number, /^[0-9]{2,8}$/))
		return { error: 'Invalid phone number' };
	if (!m)
		return { error: 'The configuration is invalid; apply it first' };
	let ph = phone_by_number(m, number);
	if (!ph)
		return { error: `No enabled phone with number ${number}` };
	if (!running(o.asterisk))
		return { error: 'Asterisk is not running' };
	let r = rx(o.asterisk, `channel originate PJSIP/${number} application Playback demo-congrats`);
	let out = trim(r.output);
	if (r.code != 0 || match(out, /(fail|error|unable|not found|no such|unknown)/i))
		return { error: out || 'The call could not be started' };
	return { phone: number, name: ph.name, output: out };
};

// SIP message logging on or off; with on == null, only report the state.
// While on, the trace goes to a temporary log file (log_tail "sip"); a
// background job turns it off again after sip_debug_secs, unless it was
// switched off and on again in the meantime.
export function sip_debug(opts, on) {
	let o = options(opts);
	if (on == null)
		return sip_debug_state(o);
	if (!running(o.asterisk))
		return { error: 'Asterisk is not running' };
	let bin = shell_quote(o.asterisk);
	if (!on) {
		rx(o.asterisk, 'pjsip set logger off');
		rx(o.asterisk, `logger remove channel ${SIP_LOG}`);
		fs.unlink(sip_flag(o));
		return { enabled: false };
	}
	let now = time();
	fs.mkdir(o.statedir, 448);   // 0700
	write_file(sip_flag(o), `${now}\n`, 384);
	// Start each session with an empty trace.
	rx(o.asterisk, `logger remove channel ${SIP_LOG}`);
	fs.unlink(`${o.logdir}/${SIP_LOG}`);
	rx(o.asterisk, `logger add channel ${SIP_LOG} notice,warning,error,verbose`);
	let r = rx(o.asterisk, 'pjsip set logger on');
	if (r.code != 0 || !match(r.output, /enabled/i)) {
		rx(o.asterisk, `logger remove channel ${SIP_LOG}`);
		fs.unlink(sip_flag(o));
		return { error: trim(r.output) || 'Unable to enable SIP logging' };
	}
	let flag = shell_quote(sip_flag(o));
	run(`( sleep ${o.sip_debug_secs}; ` +
		`[ "$(cat ${flag} 2>/dev/null)" = "${now}" ] || exit 0; ` +
		`${bin} -rx 'pjsip set logger off'; ${bin} -rx ${shell_quote('logger remove channel ' + SIP_LOG)}; rm -f ${flag} ` +
		`) </dev/null >/dev/null 2>&1 &`);
	return sip_debug_state(o);
};

// "logger reload" drops the temporary SIP trace channel; add it back while
// SIP logging is on (called by apply after reloading logger.conf).
export function restore_sip_channel(opts) {
	let o = options(opts);
	if (!sip_debug_state(o).enabled)
		return false;
	rx(o.asterisk, `logger add channel ${SIP_LOG} notice,warning,error,verbose`);
	return true;
};

// Send a test message through the configured SMTP server. Uses a private
// copy of the mailer configuration: the generated one belongs to the
// asterisk user, and msmtp only reads its own files.
export function test_email(opts, m, to) {
	let o = options(opts);
	if (type(to) != 'string' || !match(to, /^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$/))
		return { error: 'Invalid e-mail address' };
	if (!m)
		return { error: 'The configuration is invalid; apply it first' };
	if (!mail_enabled(m))
		return { error: 'No SMTP server is configured' };
	fs.mkdir(o.statedir, 448);
	let rc = `${o.statedir}/msmtprc-test`;
	write_file(rc, render_msmtprc(m), 384);   // 0600
	let msg = `${o.statedir}/test-mail`;
	let from = m.smtp.from ?? 'asterisk@localhost';
	write_file(msg, join('\r\n', [
		`From: YunaPBX <${from}>`,
		`To: <${to}>`,
		'Subject: YunaPBX test message',
		`Date: ${trim(run('date -R').output)}`,
		'',
		'This is a test message from YunaPBX. Voicemail notifications use the',
		'same mail settings.',
		'',
	]), 384);
	let r = run(`${shell_quote(o.msmtp)} -C ${shell_quote(rc)} -t < ${shell_quote(msg)}`);
	fs.unlink(rc);
	fs.unlink(msg);
	if (r.code != 0)
		return { error: trim(r.output) || 'Sending failed' };
	return { sent: to };
};
