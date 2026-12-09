// SPDX-License-Identifier: GPL-2.0-or-later
//
// Lookups on the validated model shared by the renderers.
'use strict';

export function by_name(list, name) {
	for (let s in list)
		if (s['.name'] == name)
			return s;
	return null;
};

export function enabled(list) {
	return filter(list, (s) => s.enabled);
};

// Outbound caller ID number for a phone: its own setting, else the first
// matching cid_map range (prefix + extension + add), else null.
export function outbound_cid(m, ph) {
	if (ph.outbound_cid != null)
		return ph.outbound_cid;
	for (let c in m.cid_map) {
		if (length(ph.number) != length(c.first))
			continue;
		if (ph.number >= c.first && ph.number <= c.last)
			return c.prefix + (int(ph.number) + c.add);
	}
	return null;
};

// Enabled trunks in config order, the named one first.
export function trunks_preferring(m, name) {
	let all = enabled(m.trunk);
	let first = filter(all, (t) => t['.name'] == name);
	return [ ...first, ...filter(all, (t) => t['.name'] != name) ];
};

// Uploaded and recorded media: on the storage device when there is one,
// else in /etc/yunapbx (kept by sysupgrade, but uses flash).
export function media_dir(m) {
	return m.settings.storage ?? '/etc/yunapbx';
};

export function sound_dir(m) {
	return `${media_dir(m)}/sounds`;
};

export function moh_dir(m, cls) {
	return `${media_dir(m)}/moh/${cls}`;
};

// What Playback()/Background() get for a sound reference: an absolute path
// without extension for uploaded sounds, the prompt name for system:<x>.
export function sound_path(m, ref) {
	if (substr(ref, 0, 7) == 'system:')
		return substr(ref, 7);
	return `${sound_dir(m)}/${ref}`;
};

function records(ph, dir) {
	return ph.record == dir || ph.record == 'both';
}

// Call recording, when the yunapbx-recording package is installed, storage
// is set (recordings never go to RAM or flash) and a phone records:
// { dir, in: [ numbers ], out: [ numbers ] }; else null.
export function recording(m) {
	if (!m.modules?.recording || m.settings.storage == null)
		return null;
	let phones = enabled(m.phone);
	let r = {
		dir: `${m.settings.storage}/recordings`,
		in:  map(filter(phones, (p) => records(p, 'in')), (p) => p.number),
		out: map(filter(phones, (p) => records(p, 'out')), (p) => p.number),
	};
	return (length(r.in) || length(r.out)) ? r : null;
};

// Music on hold classes: "default" always, plus every moh section.
export function moh_classes(m) {
	let out = [ { '.name': 'default', random: false } ];
	for (let c in m.moh) {
		if (c['.name'] == 'default')
			out[0] = c;
		else
			push(out, c);
	}
	return out;
};

// Every internal number: [ number, kind, section name ].
export function internal_numbers(m) {
	let out = [];
	for (let ph in m.phone)
		push(out, [ ph.number, 'phone', ph['.name'] ]);
	for (let rg in m.ringgroup)
		push(out, [ rg.number, 'ring group', rg['.name'] ]);
	for (let c in m.conference)
		push(out, [ c.number, 'conference', c['.name'] ]);
	for (let ivr in m.ivr)
		if (ivr.number != null)
			push(out, [ ivr.number, 'IVR', ivr['.name'] ]);
	return out;
};

// Parking slot numbers first..last as strings of the same length.
export function parking_slots(m) {
	let p = m.parking, out = [];
	let w = length(p.first);
	for (let n = int(p.first); n <= int(p.last); n++) {
		let s = `${n}`;
		while (length(s) < w)
			s = '0' + s;
		push(out, s);
	}
	return out;
};
