// SPDX-License-Identifier: GPL-2.0-or-later
//
// rpcd ucode plugin: ubus object "yunapbx" used by luci-app-yunapbx.
// Installed as /usr/share/rpcd/ucode/yunapbx. Access is controlled by
// /usr/share/rpcd/acl.d/luci-app-yunapbx.json.
'use strict';

import * as fs from 'fs';
import { cursor } from 'uci';
import * as gen from 'yunapbx.apply';
import * as asterisk from 'yunapbx.asterisk';
import { gather as gather_netinfo } from 'yunapbx.netinfo';
import * as live from 'yunapbx.live';
import { history } from 'yunapbx.cdr';
import * as media from 'yunapbx.media';
import * as diag from 'yunapbx.diag';
import { credentials } from 'yunapbx.softphone';
import * as dongle from 'yunapbx.dongle';
import { run, shell_quote, is_dir } from 'yunapbx.util';

const ALNUM = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789';

// Uniform random string from /dev/urandom using rejection sampling.
function random_string(alphabet, len) {
	let n = length(alphabet);
	let limit = 256 - (256 % n);
	let f = fs.open('/dev/urandom', 'r');
	if (!f)
		return null;
	let out = '';
	while (length(out) < len) {
		let buf = f.read(64);
		for (let i = 0; i < length(buf) && length(out) < len; i++) {
			let b = ord(buf, i);
			if (b < limit)
				out += substr(alphabet, b % n, 1);
		}
	}
	f.close();
	return out;
}

function storage_status() {
	let path = cursor().get('yunapbx', 'settings', 'storage');
	let st = { path: path ?? null, available: false };
	if (!path || !is_dir(path))
		return st;
	st.available = true;
	// POSIX df output: Filesystem 1024-blocks Used Available Capacity Mounted
	let r = run(`df -Pk ${shell_quote(path)}`);
	let lines = split(trim(r.output), '\n');
	let m = match(lines[length(lines) - 1] ?? '', /^[^ ]+ +([0-9]+) +([0-9]+) +([0-9]+) /);
	if (m) {
		st.total_kb = int(m[1]);
		st.used_kb  = int(m[2]);
		st.free_kb  = int(m[3]);
	}
	return st;
}

const methods = {
	status: {
		call: function() {
			return {
				asterisk: asterisk.status(gen.DEFAULTS.asterisk),
				// Optional packages installed: { recording: true, ... }
				modules: gen.modules(gen.DEFAULTS),
				storage: storage_status(),
				// Detected from Network -> Interfaces / Firewall.
				network: gather_netinfo(),
			};
		}
	},

	last_apply: {
		call: function() {
			return gen.read_report() ?? { status: 'never' };
		}
	},

	generated_files: {
		call: function() {
			return { files: gen.generated_files() };
		}
	},

	generated_file: {
		args: { name: 'name' },
		call: function(req) {
			// generated_file() only serves names that exist in the live dir.
			let content = gen.generated_file(null, req.args?.name);
			if (content == null)
				return { error: 'No such file' };
			return { name: req.args.name, content: content };
		}
	},

	revert: {
		call: function() {
			return gen.revert();
		}
	},

	// Registrations, contacts, active channels, forward/DND state.
	live_status: {
		call: function() {
			let bin = gen.DEFAULTS.asterisk;
			let m = gen.model();
			if (!m)
				return { error: 'The configuration is invalid; apply it first' };
			if (!asterisk.running(bin))
				return { running: false };
			return { running: true, ...live.status(bin, m) };
		}
	},

	clear_feature: {
		args: { number: 'number', key: 'key' },
		call: function(req) {
			return live.clear_feature(gen.DEFAULTS.asterisk, req.args?.number, req.args?.key);
		}
	},

	call_history: {
		args: { limit: 100, offset: 0, search: 'search', direction: 'direction' },
		call: function(req) {
			let a = req.args ?? {};
			let h = history({ limit: a.limit, offset: a.offset, search: a.search, direction: a.direction });
			// Mark rows whose recording file still exists.
			let have = media.existing_recordings(null, filter(map(h.rows, (r) => r.yuna_rec), (x) => x));
			for (let r in h.rows)
				r.recording = !!have[r.yuna_rec];
			return h;
		}
	},

	// --- sounds and music on hold (spec 3.13) ---------------------------------
	// Imports read the file LuCI uploaded to media.UPLOAD; "format" is the
	// uploaded file's extension.
	sounds: {
		call: function() {
			return media.sounds();
		}
	},

	system_sounds: {
		call: function() {
			return media.system_sounds();
		}
	},

	sound_import: {
		args: { name: 'name', format: 'format' },
		call: function(req) {
			return media.sound_import(null, req.args?.name, req.args?.format);
		}
	},

	sound_delete: {
		args: { name: 'name' },
		call: function(req) {
			return media.sound_delete(null, req.args?.name);
		}
	},

	// Copy a sound, music on hold file or recording to where LuCI may
	// download it (media.fetch explains why).
	media_fetch: {
		args: { kind: 'kind', name: 'name' },
		call: function(req) {
			return media.fetch(null, req.args?.kind, req.args?.name);
		}
	},

	moh_list: {
		call: function() {
			return media.moh_list();
		}
	},

	moh_import: {
		args: { class: 'class', filename: 'filename', format: 'format' },
		call: function(req) {
			let a = req.args ?? {};
			return media.moh_import(null, a.class, a.filename, a.format);
		}
	},

	moh_delete: {
		args: { class: 'class', file: 'file' },
		call: function(req) {
			return media.moh_delete(null, req.args?.class, req.args?.file);
		}
	},

	// --- diagnostics ---------------------------------------------------------------
	// log: "messages" or "sip" (the SIP trace, with the logging state).
	log_tail: {
		args: { log: 'log', lines: 200 },
		call: function(req) {
			return diag.log_tail(null, req.args?.log, req.args?.lines);
		}
	},

	test_call: {
		args: { number: 'number' },
		call: function(req) {
			return diag.test_call(null, gen.model(), req.args?.number);
		}
	},

	// enabled: true/false switches SIP message logging; omitted, reports it.
	sip_debug: {
		args: { enabled: true },
		call: function(req) {
			let e = req.args?.enabled;
			return diag.sip_debug(null, e == null ? null : (e === true || e === 1 || e === '1'));
		}
	},

	test_email: {
		args: { to: 'to' },
		call: function(req) {
			return diag.test_email(null, gen.model(), req.args?.to);
		}
	},

	// Account details and QR code for a softphone. host: the router's
	// address as the admin's browser reaches it.
	phone_credentials: {
		args: { name: 'name', host: 'host', format: 'format' },
		call: function(req) {
			let a = req.args ?? {};
			return credentials(gen.model(), a.name, a.host, a.format);
		}
	},

	// --- GSM dongles (yunapbx-dongle) -----------------------------------------
	// Received and sent SMS / USSD, newest first.
	sms_list: {
		args: { trunk: 'trunk', limit: 200 },
		call: function(req) {
			let m = gen.model();
			if (!m)
				return { error: 'The configuration is invalid; apply it first' };
			let a = req.args ?? {};
			let limit = (type(a.limit) == 'int' && a.limit > 0 && a.limit <= 1000) ? a.limit : 200;
			return { messages: dongle.log_read(`${dongle.sms_dir(m)}/sms.log`, limit, a.trunk) };
		}
	},

	// kind "sms": number + text; kind "ussd": text is the code.
	sms_send: {
		args: { trunk: 'trunk', kind: 'kind', number: 'number', text: 'text' },
		call: function(req) {
			let m = gen.model();
			if (!m)
				return { error: 'The configuration is invalid; apply it first' };
			let a = req.args ?? {};
			return dongle.send(m, { bin: gen.DEFAULTS.asterisk }, a.kind, a.trunk, a.number, a.text);
		}
	},

	gen_secret: {
		args: { kind: 'kind' },
		call: function(req) {
			switch (req.args?.kind) {
			case 'pin':
				return { value: random_string('0123456789', 6) };
			case 'secret':
			default:
				return { value: random_string(ALNUM, 24) };
			}
		}
	},
};

return { yunapbx: methods };
