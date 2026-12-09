// SPDX-License-Identifier: GPL-2.0-or-later
//
// Talking to Asterisk via its CLI ("asterisk -rx"). AMI may replace this later
// (see spec section 12, question 2).
'use strict';

import { run, shell_quote } from 'yunapbx.util';

// Which CLI command reloads which generated file.
// Order matters: the dialplan is reloaded last, once everything it uses is.
export const RELOAD = [
	[ 'rtp.conf',        'module reload res_rtp_asterisk.so' ],
	[ 'pjsip.conf',      'module reload res_pjsip.so' ],
	[ 'manager.conf',    'manager reload' ],
	[ 'logger.conf',     'logger reload' ],
	[ 'voicemail.conf',  'module reload app_voicemail.so' ],
	[ 'cdr.conf',        'module reload cdr' ],
	[ 'cdr_custom.conf', 'module reload cdr_custom.so' ],
	[ 'musiconhold.conf', 'module reload res_musiconhold.so' ],
	[ 'queues.conf',     'module reload app_queue.so' ],
	[ 'confbridge.conf', 'module reload app_confbridge.so' ],
	[ 'res_parking.conf', 'module reload res_parking.so' ],
	// Waits for calls on the dongles to end.
	[ 'dongle.conf',     'dongle reload gracefully' ],
	[ 'extensions.conf', 'dialplan reload' ],
];

export function rx(bin, command) {
	return run(`${shell_quote(bin)} -rx ${shell_quote(command)}`);
};

// The CLI may print warnings before the answer (e.g. "No ethernet interface
// found for seeding global EID"), so look for the version line anywhere.
function version_line(output) {
	let m = match(output ?? '', /(^|\n)(Asterisk [0-9][^\n]*)/);
	return m ? m[2] : null;
}

export function running(bin) {
	let r = rx(bin, 'core show version');
	return r.code == 0 && version_line(r.output) != null;
};

// Heuristic: Asterisk's CLI exits 0 for most failures, so inspect the text.
function failed(r) {
	return r.code != 0 ||
		match(r.output, /(fail|error|unable|not found|no such)/i) != null;
}

// Reload the modules for the given file names, in RELOAD-table order, each
// command at most once. Returns a list of { file, command, ok, output }.
export function reload(bin, files) {
	let results = [];
	for (let e in RELOAD) {
		let name = e[0], cmd = e[1];
		if (!(name in files))
			continue;
		let r = rx(bin, cmd);
		push(results, {
			file: name,
			command: cmd,
			ok: !failed(r),
			output: trim(r.output),
		});
	}
	return results;
};

export function status(bin) {
	let out = { running: false };
	let v = rx(bin, 'core show version');
	let version = (v.code == 0) ? version_line(v.output) : null;
	if (!version)
		return out;

	out.running = true;
	out.version = version;

	let up = rx(bin, 'core show uptime seconds');
	let m = match(up.output, /System uptime: ([0-9]+)/);
	out.uptime = m ? int(m[1]) : null;
	m = match(up.output, /Last reload: ([0-9]+)/);
	out.last_reload = m ? int(m[1]) : null;

	let ch = rx(bin, 'core show channels count');
	m = match(ch.output, /([0-9]+) active channels?/);
	out.channels = m ? int(m[1]) : null;
	m = match(ch.output, /([0-9]+) active calls?/);
	out.calls = m ? int(m[1]) : null;

	return out;
};
