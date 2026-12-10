// SPDX-License-Identifier: GPL-2.0-or-later
//
// Apply pipeline (spec section 2.2 / 2.3):
//   load UCI -> validate -> render to staging -> swap staging/live -> reload
//   Asterisk -> on reload failure roll back -> write last_apply.json report.
//
// The live config is never touched when validation or rendering fails.
'use strict';

import * as fs from 'fs';
import { cursor } from 'uci';
import { validate } from 'yunapbx.validate';
import { render, file_meta } from 'yunapbx.render';
import { gather as gather_netinfo } from 'yunapbx.netinfo';
import * as tls from 'yunapbx.tls';
import * as ami from 'yunapbx.ami';
import * as asterisk from 'yunapbx.asterisk';
import { sound_dir, moh_dir, moh_classes, recording } from 'yunapbx.model';
import { dongles, sms_dir } from 'yunapbx.dongle';
import { restore_sip_channel } from 'yunapbx.diag';
import { read_file, write_file, chown_names, is_dir, mkdir_p, rm_rf, list_files, run, shell_quote } from 'yunapbx.util';

export const DEFAULTS = {
	confdir:  '/etc/config',
	// Deliberately NOT /tmp/.uci: only committed configuration is applied,
	// never changes staged with "uci set" but not yet committed.
	savedir:  '/var/run/yunapbx/no-uci-delta',
	live:     '/var/etc/yunapbx',
	statedir: '/var/run/yunapbx',
	asterisk: '/usr/sbin/asterisk',
	reload:   true,
	ifdump:   null,   // file with "ubus call network.interface dump" output (tests)
	root:     '',     // prefix for runtime paths (tests)
	modules:  null,   // optional packages: "recording,dongle"; null = detect
};

// Optional packages (yunapbx-recording, yunapbx-dongle) install a marker
// file named after the module here.
const MODULES_DIR = '/usr/share/yunapbx/modules';

// Runtime directories kept on persistent storage (spec 3.3, settings.storage).
// [ runtime path, name in storage, kind ]. OpenWrt's asterisk.conf sets
// astdbdir to /var/lib/asterisk, so the database is a single file there.
const STORAGE_LINKS = [
	[ '/var/spool/asterisk/voicemail',     'voicemail',      'directory' ],
	// In a directory of its own: SQLite creates its journal next to the
	// database, and the storage directory itself may belong to root.
	[ '/var/lib/asterisk/astdb.sqlite3',   'db/astdb.sqlite3', 'file' ],
	[ '/var/log/asterisk/cdr-custom',      'cdr-custom',     'directory' ],
];

function opts_with_defaults(opts) {
	let o = {};
	for (let k, v in DEFAULTS)
		o[k] = v;
	for (let k, v in (opts ?? {}))
		if (v != null)
			o[k] = v;
	return o;
}

// A missing config is an empty one; a config uci cannot parse is an error,
// never an empty PBX (applying that would drop every phone).
export function load(o) {
	let c = cursor(o.confdir, o.savedir);
	let all = c.get_all('yunapbx');
	if (all == null && match(c.error() ?? '', /parse/i))
		die(`syntax error in ${o.confdir}/yunapbx (${c.error()})`);
	return all;
};

function issue(message) {
	return { section: null, option: null, message: message };
}

// The AMI secret of yunapbx-live: the one in the live manager.conf, so an
// apply does not change it, else a new random one. yunapbx-live reads it
// from there too.
function ami_secret(o) {
	let old = ami.read_secret(read_file(`${o.live}/manager.conf`));
	if (old)
		return old;
	let rnd = fs.readfile('/dev/urandom', 16);
	if (rnd == null || length(rnd) != 16)
		die('Unable to read /dev/urandom');
	return join('', map(split(rnd, ''), (c) => sprintf('%02x', ord(c))));
}

// Router facts plus warnings about them, given the validated model.
function netinfo(o, model, warnings) {
	let net = gather_netinfo(o);
	for (let w in net.warnings)
		push(warnings, issue(w));
	if (net.wan_private && !model.sip.external_address)
		push(warnings, { section: 'sip', option: 'external_address',
			message: 'The WAN address of this router is private, so it is behind another NAT device. Set the public address if phones or SIP providers outside your network must reach the PBX.' });
	net.ami_secret = ami_secret(o);
	let t = tls.read_files(model, o.root);
	if (t?.error)
		push(warnings, { section: 'sip', option: 'tls_cert',
			message: `${t.error}; SIP over TLS is disabled` });
	else
		net.tls = t;
	return net;
}

// rename() does not work across file systems (tmpfs -> USB disk).
function move(from, to) {
	if (fs.rename(from, to))
		return true;
	return run(`cp -a ${shell_quote(from)} ${shell_quote(to)} && rm -rf ${shell_quote(from)}`).code == 0;
}

// Point Asterisk's runtime directories into settings.storage with symlinks.
// /var is a tmpfs, so this runs on every apply (and therefore at boot,
// before Asterisk starts). Returns true if a link changed.
// Directories Asterisk writes to but does not create itself. Without
// storage they live in RAM.
function ensure_runtime_dirs(o) {
	for (let d in [ '/var/log/asterisk', '/var/log/asterisk/cdr-custom' ]) {
		if (fs.lstat(o.root + d) != null)
			continue;
		mkdir_p(o.root + d, 488);  // 0750
		chown_names(o.root + d, 'asterisk:asterisk');
	}
}

// Directories for uploaded and recorded sounds and music on hold. Asterisk
// writes recordings (*55) itself, so it owns them. Nothing is created on a
// storage path whose disk is not mounted.
function ensure_media_dirs(o, model) {
	let storage = model.settings.storage;
	if (storage != null && !is_dir(o.root + storage))
		return;
	let dirs = [ sound_dir(model) ];
	for (let c in moh_classes(model))
		push(dirs, moh_dir(model, c['.name']));
	if (recording(model))
		push(dirs, recording(model).dir);
	if (length(dongles(model)))
		push(dirs, sms_dir(model));
	for (let d in dirs) {
		if (is_dir(o.root + d))
			continue;
		mkdir_p(o.root + d, 493);  // 0755
		chown_names(o.root + d, 'asterisk:asterisk');
	}
}

// Sounds the dialplan plays but nobody has uploaded or recorded yet: the
// call goes on, the caller just hears nothing. Warn, don't fail.
function check_sounds(o, model, warnings) {
	let dir = o.root + sound_dir(model);
	if (!is_dir(dir))
		return;
	let have = {};
	for (let f in list_files(dir))
		have[replace(f, /\.[^.]*$/, '')] = true;
	let uses = [];
	for (let ivr in (model.ivr ?? []))
		push(uses, [ ivr['.name'], 'sound_invalid', ivr.sound_invalid ]);
	for (let a in (model.ivr_action ?? []))
		push(uses, [ a['.name'], 'sound', a.sound ]);
	for (let u in uses)
		if (u[2] != null && substr(u[2], 0, 7) != 'system:' && !have[u[2]])
			push(warnings, { section: u[0], option: u[1],
				message: `Sound "${u[2]}" has not been uploaded or recorded yet` });
}

function setup_storage(o, model, warnings) {
	let storage = model.settings.storage;
	if (storage == null) {
		ensure_runtime_dirs(o);
		return false;
	}
	if (!is_dir(o.root + storage)) {
		push(warnings, { section: 'settings', option: 'storage',
			message: `Storage directory ${storage} does not exist (is the disk mounted?); voicemail and call history are kept in RAM` });
		ensure_runtime_dirs(o);
		return false;
	}
	let warn = (msg) => push(warnings, { section: 'settings', option: 'storage', message: msg });

	let changed = false;
	for (let l in STORAGE_LINKS) {
		let path = o.root + l[0], target = `${storage}/${l[1]}`, real = o.root + target;
		if (l[2] == 'directory') {
			mkdir_p(real, 488);  // 0750
			chown_names(real, 'asterisk:asterisk');
		}
		else if (!is_dir(fs.dirname(real))) {
			mkdir_p(fs.dirname(real), 488);
			chown_names(fs.dirname(real), 'asterisk:asterisk');
		}
		// Earlier versions kept the database directly in the storage.
		let legacy = `${o.root}${storage}/${fs.basename(l[1])}`;
		if (legacy != real && fs.lstat(legacy)?.type == 'file' && fs.lstat(real) == null)
			move(legacy, real);
		if (fs.readlink(path) == target)
			continue;

		// This runs before the asterisk init script, which only creates and
		// chowns its runtime directories when they do not exist yet.
		let parent = fs.dirname(path);
		if (!is_dir(parent)) {
			mkdir_p(parent, 488);
			chown_names(parent, 'asterisk:asterisk');
		}

		// Keep what was recorded before the storage was available; never
		// delete anything that could not be moved.
		let st = fs.lstat(path);
		if (st?.type == 'directory') {
			for (let f in (fs.lsdir(path) ?? []))
				if (fs.lstat(`${real}/${f}`) == null)
					move(`${path}/${f}`, `${real}/${f}`);
			if (length(fs.lsdir(path) ?? [])) {
				fs.rename(path, `${path}.old-${time()}`);
				warn(`Files in ${l[0]} that already exist in the storage were kept in ${l[0]}.old-*`);
			}
			else
				fs.rmdir(path);
		}
		else if (st?.type == 'file') {
			if (fs.lstat(real) != null || !move(path, real)) {
				fs.rename(path, `${path}.old-${time()}`);
				warn(`${l[0]} already exists in the storage; the old copy was kept as ${l[0]}.old-*`);
			}
		}
		else if (st != null)
			fs.unlink(path);

		if (!fs.symlink(target, path))
			warn(`Unable to link ${l[0]} to ${target}: ${fs.error()}`);
		else
			changed = true;
	}
	return changed;
}

export function modules(o) {
	let out = {};
	let names = (o.modules != null)
		? split(o.modules, ',')
		: list_files(o.root + MODULES_DIR);
	for (let n in names)
		if (match(n, /^[a-z]+$/))
			out[n] = true;
	return out;
};

function validated(o) {
	return validate(load(o), { modules: modules(o) });
}

// The validated model of the committed configuration (null if invalid).
export function model(opts) {
	let v = validated(opts_with_defaults(opts));
	return length(v.errors) ? null : v.model;
};

// Validate only. Returns { errors, warnings }.
export function check(opts) {
	let o = opts_with_defaults(opts);
	let v = validated(o);
	return { errors: v.errors, warnings: v.warnings };
};

// Render into an arbitrary directory without swapping or reloading (tests).
export function render_to(opts, dir) {
	let o = opts_with_defaults(opts);
	let v = validated(o);
	if (length(v.errors))
		return { errors: v.errors, warnings: v.warnings };
	mkdir_p(dir);
	let net = netinfo(o, v.model, v.warnings);
	// Deterministic output (golden tests); apply generates the real one.
	net.ami_secret = 'set-by-apply';
	let files = render(v.model, net);
	for (let name in sort(keys(files)))
		write_file(`${dir}/${name}`, files[name], 420);  // 0644
	return { errors: [], warnings: v.warnings, files: sort(keys(files)) };
};

function save_report(o, report) {
	mkdir_p(o.statedir, 448);  // 0700
	write_file(`${o.statedir}/last_apply.json`, sprintf("%J\n", report), 384);  // 0600
	return report;
}

export function read_report(opts) {
	let o = opts_with_defaults(opts);
	let data = read_file(`${o.statedir}/last_apply.json`);
	if (data == null)
		return null;
	try {
		return json(data);
	}
	catch (e) {
		return null;
	}
};

// Names of files that differ between two directories (added, removed, changed).
function changed_files(a, b) {
	let names = {};
	for (let n in list_files(a)) names[n] = true;
	for (let n in list_files(b)) names[n] = true;
	let out = [];
	for (let n in sort(keys(names)))
		if (read_file(`${a}/${n}`) !== read_file(`${b}/${n}`))
			push(out, n);
	return out;
}

function new_report(action) {
	return {
		action: action,
		time: time(),
		status: 'ok',
		errors: [],
		warnings: [],
		changed: [],
		reload: [],
	};
}

// files: names that differ between the old and the new generated set.
function tls_replaced(o, files) {
	for (let n in files)
		if (match(n, /^tls-[0-9a-f]+\.crt$/) && !fs.access(`${o.live}/${n}`))
			return true;
	return false;
}

function do_reload(o, report, files) {
	if (!o.reload || !length(files))
		return true;
	if (!asterisk.running(o.asterisk)) {
		push(report.warnings, {
			section: null, option: null,
			message: 'Asterisk is not running; the configuration will be used when it starts',
		});
		return true;
	}
	let results = asterisk.reload(o.asterisk, files);
	for (let r in results)
		push(report.reload, r);
	if ('logger.conf' in files)
		restore_sip_channel({ asterisk: o.asterisk });
	// A replaced (renewed) or removed TLS certificate: the reload rebuilt the
	// transport, but connections phones opened before stay up and Asterisk
	// can no longer send on them. A restart closes them and phones connect
	// again; it waits for calls in progress to end.
	if (tls_replaced(o, files)) {
		let r = asterisk.rx(o.asterisk, 'core restart when convenient');
		push(report.reload, { file: 'tls', command: 'core restart when convenient',
			ok: r.code == 0, output: trim(r.output ?? '') });
		push(report.warnings, { section: 'sip', option: 'tls_cert',
			message: 'Asterisk restarts as soon as no calls are active, to use the new TLS certificate' });
	}
	return length(filter(results, (r) => !r.ok)) == 0;
}

export function apply(opts) {
	let o = opts_with_defaults(opts);
	let report = new_report('apply');
	let staging = `${o.live}.staging`, prev = `${o.live}.prev`;

	let v;
	try {
		v = validated(o);
	}
	catch (e) {
		report.status = 'error';
		push(report.errors, { section: null, option: null, message: `Unable to read configuration: ${e.message}` });
		return save_report(o, report);
	}

	report.warnings = v.warnings;
	if (length(v.errors)) {
		report.status = 'error';
		report.errors = v.errors;
		return save_report(o, report);
	}

	let files;
	try {
		files = render(v.model, netinfo(o, v.model, report.warnings));
		rm_rf(staging);
		mkdir_p(staging);
		for (let name in sort(keys(files))) {
			let meta = file_meta(name);
			write_file(`${staging}/${name}`, files[name], meta.mode);
			chown_names(`${staging}/${name}`, meta.owner);
		}
	}
	catch (e) {
		rm_rf(staging);
		report.status = 'error';
		push(report.errors, { section: null, option: null, message: `Generating configuration failed: ${e.message}` });
		return save_report(o, report);
	}

	let storage_changed = setup_storage(o, v.model, report.warnings);
	ensure_media_dirs(o, v.model);
	check_sounds(o, v.model, report.warnings);
	if (storage_changed && o.reload && asterisk.running(o.asterisk))
		push(report.warnings, { section: 'settings', option: 'storage',
			message: 'Storage location changed; restart Asterisk to move its database there' });

	report.changed = changed_files(o.live, staging);
	if (is_dir(o.live) && !length(report.changed)) {
		rm_rf(staging);
		report.status = 'unchanged';
		return save_report(o, report);
	}

	// Swap: live -> prev, staging -> live.
	mkdir_p(fs.dirname(o.live));
	rm_rf(prev);
	if (is_dir(o.live))
		fs.rename(o.live, prev);
	if (!fs.rename(staging, o.live)) {
		let msg = fs.error();
		if (is_dir(prev))
			fs.rename(prev, o.live);
		report.status = 'error';
		push(report.errors, { section: null, option: null, message: `Unable to activate configuration: ${msg}` });
		return save_report(o, report);
	}

	if (!do_reload(o, report, report.changed)) {
		report.status = 'error';
		if (is_dir(prev)) {
			rm_rf(o.live);
			fs.rename(prev, o.live);
			do_reload(o, { warnings: [], reload: [] }, report.changed);
			push(report.errors, { section: null, option: null,
				message: 'Asterisk failed to reload the new configuration; the previous configuration was restored' });
		}
		else {
			push(report.errors, { section: null, option: null,
				message: 'Asterisk failed to reload the new configuration and there is no previous configuration to restore' });
		}
	}

	return save_report(o, report);
};

// Swap the previous generated set back in. Does not change UCI.
export function revert(opts) {
	let o = opts_with_defaults(opts);
	let report = new_report('revert');
	let prev = `${o.live}.prev`, tmp = `${o.live}.swap`;

	if (!is_dir(prev)) {
		report.status = 'error';
		push(report.errors, { section: null, option: null, message: 'There is no previous configuration to revert to' });
		return save_report(o, report);
	}

	report.changed = changed_files(o.live, prev);
	rm_rf(tmp);
	if (is_dir(o.live))
		fs.rename(o.live, tmp);
	fs.rename(prev, o.live);
	if (is_dir(tmp))
		fs.rename(tmp, prev);

	if (!do_reload(o, report, report.changed)) {
		report.status = 'error';
		push(report.errors, { section: null, option: null, message: 'Asterisk failed to reload the reverted configuration' });
	}
	return save_report(o, report);
};

export function generated_files(opts) {
	return list_files(opts_with_defaults(opts).live);
};

// Generated files are shown in LuCI, also to read-only users: never
// include passwords or voicemail PINs.
function redact(name, content) {
	content = replace(content, /(^|\n)((password|secret) *= *)[^\n]*/g, '$1$2********');
	if (name == 'msmtprc')
		content = replace(content, /(^|\n)password [^\n]*/g, '$1password ********');
	if (match(name, /\.key$/))
		return '(private key not shown)\n';
	if (name == 'voicemail.conf')
		content = replace(content, /(^|\n)([0-9]+ => )[0-9]+,/g, '$1$2****,');
	return content;
}

// Content of one generated file, with secrets removed.
export function generated_file(opts, name) {
	let o = opts_with_defaults(opts);
	if (!(name in list_files(o.live)))
		return null;
	let content = read_file(`${o.live}/${name}`);
	return (content == null) ? null : redact(name, content);
};
