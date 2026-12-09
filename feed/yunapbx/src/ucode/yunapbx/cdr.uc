// SPDX-License-Identifier: GPL-2.0-or-later
//
// Call history reader for the cdr_custom CSV written by render.uc.
'use strict';

import * as fs from 'fs';
import { CDR_COLUMNS } from 'yunapbx.render';

export const CSV_FILE = '/var/log/asterisk/cdr-custom/Master.csv';

// One CSV line as written by CSV_QUOTE(): "a","b ""c""",...
export function parse_line(line) {
	let out = [], i = 0, n = length(line);
	while (i <= n) {
		let v = '';
		if (substr(line, i, 1) == '"') {
			i++;
			while (i < n) {
				let c = substr(line, i, 1);
				if (c == '"') {
					if (substr(line, i + 1, 1) == '"') {
						v += '"';
						i += 2;
						continue;
					}
					i++;
					break;
				}
				v += c;
				i++;
			}
		}
		else {
			let j = index(substr(line, i), ',');
			j = (j < 0) ? n : i + j;
			v = substr(line, i, j - i);
			i = j;
		}
		push(out, v);
		if (substr(line, i, 1) != ',')
			break;
		i++;
	}
	return out;
};

function to_record(fields) {
	let r = {};
	for (let i = 0; i < length(CDR_COLUMNS); i++)
		r[CDR_COLUMNS[i]] = fields[i] ?? '';
	r.duration = int(r.duration);
	r.billsec = int(r.billsec);
	if (r.yuna_dir == '')
		r.yuna_dir = 'int';
	return r;
}

// Newest first. opts: { limit, offset, search, direction, file }.
// The search string matches source, destination, caller ID, trunk and DID.
export function history(opts) {
	opts ??= {};
	let limit = min(max(int(opts.limit ?? 100), 1), 1000);
	let offset = max(int(opts.offset ?? 0), 0);
	let search = lc(opts.search ?? '');
	let dir = opts.direction;

	let data = fs.readfile(opts.file ?? CSV_FILE);
	if (data == null)
		return { total: 0, rows: [] };

	let rows = [];
	let all = split(trim(data), '\n');
	for (let i = length(all) - 1; i >= 0; i--) {
		if (all[i] == '')
			continue;
		let r = to_record(parse_line(all[i]));
		if (dir && r.yuna_dir != dir)
			continue;
		if (search != '' &&
		    index(lc(join(' ', [ r.src, r.dst, r.clid, r.yuna_trunk, r.yuna_in_trunk, r.yuna_did ])), search) < 0)
			continue;
		push(rows, r);
	}
	return { total: length(rows), rows: slice(rows, offset, offset + limit) };
};
