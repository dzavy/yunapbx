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
