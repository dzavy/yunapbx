// SPDX-License-Identifier: GPL-2.0-or-later
// Small filesystem and process helpers shared by the generator and rpcd plugin.
'use strict';

import * as fs from 'fs';

export function read_file(path) {
	let f = fs.open(path, 'r');
	if (!f)
		return null;
	let data = f.read('all');
	f.close();
	return data;
};

export function write_file(path, data, mode) {
	let f = fs.open(path, 'w');
	if (!f)
		die(`Unable to write ${path}: ${fs.error()}`);
	// Restrict permissions before any (possibly secret) data is written.
	if (mode != null)
		fs.chmod(path, mode);
	f.write(data);
	f.close();
};

// chown with "user:group" names; quietly ignored when the user or group
// does not exist (e.g. on a build host).
export function chown_names(path, owner) {
	if (owner == null)
		return true;
	let p = split(owner, ':');
	return fs.chown(path, p[0], p[1] ?? p[0]) != null;
};

export function is_dir(path) {
	let st = fs.stat(path);
	return st != null && st.type == 'directory';
};

export function mkdir_p(path, mode) {
	if (is_dir(path))
		return true;
	let parent = fs.dirname(path);
	if (parent && parent != path && !is_dir(parent))
		mkdir_p(parent, mode);
	// Modes are decimal: 493 = 0755.
	if (!fs.mkdir(path, mode ?? 493) && !is_dir(path))
		die(`Unable to create directory ${path}: ${fs.error()}`);
	return true;
};

export function rm_rf(path) {
	let st = fs.lstat(path);
	if (!st)
		return;
	if (st.type == 'directory') {
		for (let name in (fs.lsdir(path) ?? []))
			rm_rf(`${path}/${name}`);
		fs.rmdir(path);
	}
	else {
		fs.unlink(path);
	}
};

// Sorted list of regular files in a directory (non-recursive).
export function list_files(path) {
	let out = [];
	for (let name in (fs.lsdir(path) ?? [])) {
		let st = fs.stat(`${path}/${name}`);
		if (st && st.type == 'file')
			push(out, name);
	}
	return sort(out);
};

export function shell_quote(s) {
	return "'" + replace(`${s}`, "'", "'\\''") + "'";
};

// Run a shell command, return { code, output } (stdout + stderr).
export function run(cmd) {
	let p = fs.popen(`${cmd} 2>&1`, 'r');
	if (!p)
		return { code: -1, output: `popen failed: ${fs.error()}` };
	let output = p.read('all') ?? '';
	let code = p.close();
	return { code: code, output: output };
};
