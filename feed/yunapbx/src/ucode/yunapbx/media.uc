// SPDX-License-Identifier: GPL-2.0-or-later
//
// Custom sounds and music on hold files (spec 3.13): listing, importing
// uploads (converted with sox) and deleting. Used by the rpcd plugin.
//
// Sounds:        <media>/sounds/<name>.wav   (8 kHz) and <name>.wav16 (16 kHz)
// Music on hold: <media>/moh/<class>/<file>.wav (8 kHz)
// <media> is settings.storage when set, else /etc/yunapbx (model.uc).
'use strict';

import * as fs from 'fs';
import { cursor } from 'uci';
import { run, shell_quote, is_dir, mkdir_p, chown_names, list_files } from 'yunapbx.util';

// LuCI uploads here (fs.upload / cgi-upload); the ACL grants write to this
// path only.
export const UPLOAD = '/tmp/yunapbx-upload';

// Formats sox is asked to read; the browser's file name gives the type.
export const INPUT_TYPES = [ 'wav', 'mp3', 'ogg', 'flac', 'gsm', 'aiff', 'aif', 'au', 'ul', 'al', 'sln' ];

const MAX_UPLOAD = 64 * 1024 * 1024;
const NAME_RE = /^[a-z0-9_-]{1,32}$/;
// Options that hold a sound reference, by section type.
const SOUND_OPTIONS = { ivr: [ 'sound_invalid' ], ivr_action: [ 'sound' ] };

const DEFAULTS = {
	confdir:     '/etc/config',
	savedir:     '/var/run/yunapbx/no-uci-delta',
	root:        '',
	upload:      UPLOAD,
	// OpenWrt 25.12 packages sox as sox_ng, with the binary renamed.
	sox:         null,
	asterisk:    '/usr/sbin/asterisk',
	prompts:     '/usr/share/asterisk/sounds',
	live:        '/var/etc/yunapbx',
	owner:       'asterisk:asterisk',
};

function options(opts) {
	let o = { ...DEFAULTS };
	for (let k, v in (opts ?? {}))
		if (v != null)
			o[k] = v;
	if (o.sox == null)
		o.sox = fs.access('/usr/bin/sox_ng', 'x') ? '/usr/bin/sox_ng' : 'sox';
	return o;
}

function config(o) {
	return cursor(o.confdir, o.savedir).get_all('yunapbx') ?? {};
}

function settings(cfg) {
	for (let n, s in cfg)
		if (s['.type'] == 'settings')
			return s;
	return {};
}

// The media directory, or { error } while the storage disk is not mounted.
function media(o, cfg) {
	let storage = settings(cfg).storage;
	if (storage != null && storage != '' && !is_dir(o.root + storage))
		return { error: `Storage directory ${storage} is not available (is the disk mounted?)` };
	return { dir: o.root + ((storage != null && storage != '') ? storage : '/etc/yunapbx') };
}

function moh_class_names(cfg) {
	let out = [ 'default' ];
	for (let n, s in cfg)
		if (s['.type'] == 'moh' && n != 'default')
			push(out, n);
	return out;
}

function file_size(path) {
	return fs.stat(path)?.size;
}

// Seconds of 16 bit mono PCM in a WAV file of the given rate (header ~44 bytes).
function wav_seconds(path, rate) {
	let size = file_size(path);
	return size == null ? null : int(max(0, size - 44) / (2 * rate) + 0.5);
}

// Where each sound is used: [ { name, used_by: [ section, ... ] } ].
function references(cfg) {
	let refs = {};
	for (let n, s in cfg) {
		for (let opt in (SOUND_OPTIONS[s['.type']] ?? [])) {
			let v = s[opt];
			if (type(v) != 'string')
				continue;
			refs[v] ??= [];
			// Actions are anonymous; name their IVR instead.
			let where = s['.type'] == 'ivr_action' ? `ivr:${s.ivr}` : `ivr:${n}`;
			if (!(where in refs[v]))
				push(refs[v], where);
		}
	}
	return refs;
}

function check_upload(o, format) {
	if (!(format in INPUT_TYPES))
		return `Unsupported file type "${format}"; use one of: ${join(', ', INPUT_TYPES)}`;
	let st = fs.lstat(o.upload);
	if (!st || st.type != 'file')
		return 'No uploaded file';
	if (st.size == 0)
		return 'The uploaded file is empty';
	if (st.size > MAX_UPLOAD)
		return 'The uploaded file is too large';
	return null;
}

// Convert the upload into each [ path, rate ] target. Writes to temporary
// names first so a failed conversion leaves existing files alone.
function convert(o, format, targets) {
	let tmps = [];
	for (let t in targets) {
		let tmp = `${fs.dirname(t[0])}/.import-${fs.basename(t[0])}`;
		push(tmps, tmp);
		let r = run(`${o.sox} -t ${format} ${shell_quote(o.upload)} -t wav -e signed-integer -b 16 -c 1 -r ${t[1]} ${shell_quote(tmp)}`);
		if (r.code != 0 || !file_size(tmp)) {
			for (let x in tmps)
				fs.unlink(x);
			let msg = trim(r.output);
			return `Conversion failed${msg ? ': ' + msg : ''}`;
		}
	}
	for (let i, t in targets) {
		fs.chmod(tmps[i], 420);   // 0644
		chown_names(tmps[i], o.owner);
		fs.rename(tmps[i], t[0]);
	}
	return null;
}

function ensure_dir(o, dir) {
	if (!is_dir(dir)) {
		mkdir_p(dir, 493);   // 0755
		chown_names(dir, o.owner);
	}
}

// Asterisk drops a class whose directory has no files, and "moh reload"
// skips an unchanged musiconhold.conf: touch it so the class comes back.
function moh_reload(o) {
	if (!fs.access(o.asterisk, 'x'))
		return;
	run(`touch -c ${shell_quote(o.live + '/musiconhold.conf')}`);
	run(`${shell_quote(o.asterisk)} -rx 'moh reload' >/dev/null`);
}

// --- sounds ------------------------------------------------------------------

export function sounds(opts) {
	let o = options(opts);
	let cfg = config(o);
	let m = media(o, cfg);
	if (m.error)
		return { error: m.error, sounds: [] };
	let dir = `${m.dir}/sounds`;
	let refs = references(cfg);
	let by_name = {};
	for (let f in list_files(dir)) {
		let p = match(f, /^([a-z0-9_-]{1,32})\.([a-z0-9]+)$/);
		if (!p)
			continue;
		by_name[p[1]] ??= { name: p[1], formats: [], used_by: refs[p[1]] ?? [] };
		push(by_name[p[1]].formats, p[2]);
		if (p[2] == 'wav') {
			by_name[p[1]].seconds = wav_seconds(`${dir}/${f}`, 8000);
			by_name[p[1]].mtime = fs.stat(`${dir}/${f}`).mtime;
		}
	}
	let list = map(sort(keys(by_name)), (k) => by_name[k]);
	// Referenced but missing: shown so they can be uploaded.
	for (let name, where in refs)
		if (!by_name[name] && match(name, NAME_RE))
			push(list, { name: name, formats: [], used_by: where, missing: true });
	return { dir: dir, sounds: list };
};

export function sound_import(opts, name, format) {
	let o = options(opts);
	if (type(name) != 'string' || !match(name, NAME_RE)) {
		fs.unlink(o.upload);
		return { error: 'The name must be 1-32 characters: a-z, 0-9, _ and -' };
	}
	format = lc(format ?? '');
	let err = check_upload(o, format);
	if (err) {
		fs.unlink(o.upload);
		return { error: err };
	}
	let m = media(o, config(o));
	if (m.error) {
		fs.unlink(o.upload);
		return { error: m.error };
	}
	let dir = `${m.dir}/sounds`;
	ensure_dir(o, dir);
	err = convert(o, format, [ [ `${dir}/${name}.wav`, 8000 ], [ `${dir}/${name}.wav16`, 16000 ] ]);
	fs.unlink(o.upload);
	if (err)
		return { error: err };
	// Other formats of the same name (an older recording, say) would be
	// preferred by Asterisk over the new file: remove them.
	for (let f in list_files(dir))
		if (index(f, `${name}.`) == 0 && !(f in [ `${name}.wav`, `${name}.wav16` ]))
			fs.unlink(`${dir}/${f}`);
	return { name: name, seconds: wav_seconds(`${dir}/${name}.wav`, 8000) };
};

export function sound_delete(opts, name) {
	let o = options(opts);
	if (type(name) != 'string' || !match(name, NAME_RE))
		return { error: 'Invalid sound name' };
	let cfg = config(o);
	let used = references(cfg)[name];
	if (used)
		return { error: `The sound is used by ${join(', ', used)}`, used_by: used };
	let m = media(o, cfg);
	if (m.error)
		return { error: m.error };
	let dir = `${m.dir}/sounds`;
	let n = 0;
	for (let f in list_files(dir))
		if (index(f, `${name}.`) == 0 && fs.unlink(`${dir}/${f}`))
			n++;
	return n ? { deleted: name } : { error: 'No such sound' };
};

function scan_prompts(dir, prefix, seen) {
	for (let f in (fs.lsdir(dir) ?? [])) {
		let st = fs.stat(`${dir}/${f}`);
		// Language directories (en, de, pt_BR) are not prompt groups.
		if (st?.type == 'directory' && prefix == '' && match(f, /^[a-z0-9_-]{1,32}$/) &&
		    !match(f, /^[a-z]{2}(_[A-Za-z]{2})?$/))
			scan_prompts(`${dir}/${f}`, `${f}/`, seen);
		else if (st?.type == 'file') {
			let p = match(f, /^([a-z0-9_-]{1,32})\.[a-z0-9]+$/);
			if (p)
				seen[prefix + p[1]] = true;
		}
	}
}

// Prompts shipped with Asterisk for the configured language, for the sound
// picker: [ "vm-intro", "digits/1", ... ] (one directory level deep).
export function system_sounds(opts) {
	let o = options(opts);
	let lang = settings(config(o)).sound_language ?? 'en';
	if (!match(lang, /^[a-z]{2}(_[A-Za-z]{2})?$/))
		lang = 'en';
	// Asterisk looks in sounds/<lang>/ first, then sounds/ itself (where
	// OpenWrt's asterisk-sounds package installs the English prompts).
	let seen = {};
	scan_prompts(`${o.root}${o.prompts}/${lang}`, '', seen);
	scan_prompts(`${o.root}${o.prompts}`, '', seen);
	return { language: lang, sounds: sort(keys(seen)) };
};

// --- music on hold -----------------------------------------------------------------

export function moh_list(opts) {
	let o = options(opts);
	let cfg = config(o);
	let m = media(o, cfg);
	let classes = [];
	for (let cls in moh_class_names(cfg)) {
		let files = [];
		if (!m.error) {
			let dir = `${m.dir}/moh/${cls}`;
			for (let f in list_files(dir))
				push(files, { name: f, size: file_size(`${dir}/${f}`),
					seconds: match(f, /\.wav$/) ? wav_seconds(`${dir}/${f}`, 8000) : null });
		}
		push(classes, { name: cls, title: cfg[cls]?.name ?? cls, files: files });
	}
	return m.error ? { error: m.error, classes: classes } : { classes: classes };
};

export function moh_import(opts, cls, filename, format) {
	let o = options(opts);
	let cfg = config(o);
	let fail = (msg) => { fs.unlink(o.upload); return { error: msg }; };
	if (!(cls in moh_class_names(cfg)))
		return fail('No such music on hold class (save and apply it first)');
	// File name from the uploaded file's name, reduced to safe characters.
	let base = lc(replace(`${filename ?? ''}`, /\.[^.]*$/, ''));
	base = substr(replace(replace(base, /[^a-z0-9_-]+/g, '_'), /^[_-]+|_+$/g, ''), 0, 48);
	if (base == '')
		base = `track-${time()}`;
	format = lc(format ?? '');
	let err = check_upload(o, format);
	if (err)
		return fail(err);
	let m = media(o, cfg);
	if (m.error)
		return fail(m.error);
	let dir = `${m.dir}/moh/${cls}`;
	ensure_dir(o, dir);
	err = convert(o, format, [ [ `${dir}/${base}.wav`, 8000 ] ]);
	fs.unlink(o.upload);
	if (err)
		return { error: err };
	moh_reload(o);
	return { class: cls, name: `${base}.wav` };
};

export function moh_delete(opts, cls, file) {
	let o = options(opts);
	let cfg = config(o);
	if (!(cls in moh_class_names(cfg)))
		return { error: 'No such music on hold class' };
	if (type(file) != 'string' || !match(file, /^[A-Za-z0-9_.-]{1,64}$/) || substr(file, 0, 1) == '.')
		return { error: 'Invalid file name' };
	let m = media(o, cfg);
	if (m.error)
		return { error: m.error };
	if (!fs.unlink(`${m.dir}/moh/${cls}/${file}`))
		return { error: 'No such file' };
	moh_reload(o);
	return { deleted: file };
};

// --- playback in the browser ---------------------------------------------------------
//
// LuCI downloads files with cgi-download, which follows symbolic links. The
// media folders belong to the asterisk user, so they are never readable
// through the ACL: fetch() checks the file and copies it into a folder only
// root can write, and the ACL allows reading that folder alone.

export const DOWNLOAD_DIR = '/tmp/yunapbx-download';
const MAX_FETCH = 64 * 1024 * 1024;
const RECORDING_RE = /^[0-9]{4}\/[0-9]{2}\/[0-9]{2}\/[0-9A-Za-z*#+._-]{1,128}\.wav$/;

function recordings_dir(o, cfg) {
	let storage = settings(cfg).storage;
	if (storage == null || storage == '')
		return { error: 'Call recording needs storage' };
	if (!is_dir(o.root + storage))
		return { error: `Storage directory ${storage} is not available (is the disk mounted?)` };
	return { dir: `${o.root}${storage}/recordings` };
}

// kind "sound" (name: sound name), "moh" (name: "<class>/<file>") or
// "recording" (name: "YYYY/MM/DD/<file>.wav", as in the call history).
// Returns { path } of a copy LuCI may read, or { error }.
export function fetch(opts, kind, name) {
	let o = options(opts);
	let cfg = config(o);
	let base, rel;
	if (type(name) != 'string')
		return { error: 'Invalid name' };
	switch (kind) {
	case 'sound': {
		if (!match(name, NAME_RE))
			return { error: 'Invalid sound name' };
		let m = media(o, cfg);
		if (m.error)
			return m;
		base = `${m.dir}/sounds`;
		rel = `${name}.wav`;
		break;
	}
	case 'moh': {
		let p = match(name, /^([a-z0-9_]{1,24})\/([A-Za-z0-9_-][A-Za-z0-9_.-]{0,63})$/);
		if (!p || !(p[1] in moh_class_names(cfg)))
			return { error: 'Invalid file name' };
		let m = media(o, cfg);
		if (m.error)
			return m;
		base = `${m.dir}/moh/${p[1]}`;
		rel = p[2];
		break;
	}
	case 'recording': {
		if (!match(name, RECORDING_RE) || index(name, '..') >= 0)
			return { error: 'Invalid recording name' };
		let r = recordings_dir(o, cfg);
		if (r.error)
			return r;
		base = r.dir;
		rel = name;
		break;
	}
	default:
		return { error: 'Invalid kind' };
	}

	// The real path must be a regular file inside the real base folder.
	let real_base = fs.realpath(base);
	let real = fs.realpath(`${base}/${rel}`);
	let st = real ? fs.lstat(real) : null;
	if (!real_base || !real || index(real, real_base + '/') != 0 || st?.type != 'file')
		return { error: 'No such file' };
	if (st.size > MAX_FETCH)
		return { error: 'The file is too large to play here' };

	let dl = o.root + DOWNLOAD_DIR;
	if (!is_dir(dl))
		mkdir_p(dl, 448);   // 0700, root
	// One file at a time: this is RAM.
	for (let f in (fs.lsdir(dl) ?? []))
		fs.unlink(`${dl}/${f}`);
	let out = `${dl}/${kind}.wav`;
	let src = fs.open(real, 'r');
	let dst = fs.open(out, 'w');
	if (!src || !dst)
		return { error: 'Unable to read the file' };
	fs.chmod(out, 384);   // 0600
	let chunk;
	while ((chunk = src.read(65536)) != null && length(chunk))
		dst.write(chunk);
	src.close();
	dst.close();
	return { path: `${DOWNLOAD_DIR}/${kind}.wav`, size: st.size };
};

// --- recordings ------------------------------------------------------------------------

// Delete recordings older than recording.keep_days (0 = keep) and the
// day folders that become empty. Run daily from cron by yunapbx-recording.
export function cleanup(opts) {
	let o = options(opts);
	let cfg = config(o);
	let days = 90;
	for (let n, s in cfg)
		if (s['.type'] == 'recording' && s.keep_days != null && match(s.keep_days, /^[0-9]+$/))
			days = int(s.keep_days);
	let r = recordings_dir(o, cfg);
	if (r.error)
		return { deleted: 0, error: r.error };
	if (days == 0 || !is_dir(r.dir))
		return { deleted: 0 };
	let limit = (o.now ?? time()) - days * 86400;
	let deleted = 0;
	// YYYY/MM/DD folders, as written by the dialplan (yuna-rec).
	for (let y in (fs.lsdir(r.dir) ?? [])) {
		if (!match(y, /^[0-9]{4}$/)) continue;
		for (let mo in (fs.lsdir(`${r.dir}/${y}`) ?? [])) {
			if (!match(mo, /^[0-9]{2}$/)) continue;
			for (let d in (fs.lsdir(`${r.dir}/${y}/${mo}`) ?? [])) {
				let dir = `${r.dir}/${y}/${mo}/${d}`;
				if (!match(d, /^[0-9]{2}$/) || !is_dir(dir)) continue;
				for (let f in (fs.lsdir(dir) ?? [])) {
					let st = fs.lstat(`${dir}/${f}`);
					if (st && st.type != 'directory' && st.mtime < limit && fs.unlink(`${dir}/${f}`))
						deleted++;
				}
				fs.rmdir(dir);   // only succeeds when empty
			}
			fs.rmdir(`${r.dir}/${y}/${mo}`);
		}
		fs.rmdir(`${r.dir}/${y}`);
	}
	return { deleted: deleted, keep_days: days };
};

// Recording file names (relative to the recordings folder) that exist.
export function existing_recordings(opts, names) {
	let o = options(opts);
	let r = recordings_dir(o, config(o));
	let out = {};
	if (r.error)
		return out;
	for (let n in names)
		if (match(n, RECORDING_RE) && fs.stat(`${r.dir}/${n}`)?.type == 'file')
			out[n] = true;
	return out;
};
