// SPDX-License-Identifier: GPL-2.0-or-later
//
// Values for the graphs of luci-app-statistics (package yunapbx-statistics):
// collectd's exec plugin runs /usr/libexec/yunapbx/collectd-yunapbx, which
// samples the yunapbx-live snapshot (dashboard.uc) and prints the lines
// putval() returns. They land in collectd as plugin "yunapbx"; the plugin
// instance groups the graphs (calls, phones, trunk-<name>,
// ringgroup-<name>, conferences). gauge: a value now; percent: capacity
// in use; derive: a counter, graphed as a rate.
'use strict';

export const PLUGIN = 'yunapbx';

const BUSY = { inuse: true, busy: true, ringing: true, hold: true };

// collectd identifiers: no '/', '"' or spaces; UCI section names already
// fit.
function ident(s) {
	return replace(`${s}`, /[^A-Za-z0-9_.]/g, '_');
}

// snap: the yunapbx-live snapshot; host, interval: from collectd
// (COLLECTD_HOSTNAME, COLLECTD_INTERVAL). Nothing while yunapbx-live has no
// connection to Asterisk: a gap in the graphs, not zeros.
export function putval(host, interval, snap) {
	if (!snap?.connected)
		return [];
	let out = [];
	let put = (instance, type, name, value) => push(out,
		`PUTVAL "${host}/${PLUGIN}-${instance}/${type}-${name}" interval=${interval} N:${int(value ?? 0)}`);

	let totals = snap.totals ?? {};
	put('calls', 'gauge', 'active', length(snap.calls ?? []));
	put('calls', 'gauge', 'parked', length(snap.parked ?? []));
	for (let k in [ 'inbound', 'outbound', 'internal', 'answered', 'unanswered' ])
		put('calls', 'derive', k, totals[k]);

	let online = 0, busy = 0;
	for (let id, ph in (snap.phones ?? {})) {
		if (ph.state != 'offline')
			online++;
		if (BUSY[ph.state])
			busy++;
	}
	put('phones', 'gauge', 'online', online);
	put('phones', 'gauge', 'busy', busy);

	for (let name, t in (snap.trunks ?? {})) {
		let inst = `trunk-${ident(name)}`;
		let count = totals.trunk?.[name] ?? {};
		put(inst, 'gauge', 'calls', t.calls);
		put(inst, 'derive', 'inbound', count.inbound);
		put(inst, 'derive', 'outbound', count.outbound);
		if (t.mode == 'register')
			put(inst, 'gauge', 'registered', t.registration == 'Registered' ? 1 : 0);
		// With a capacity (max_calls, or a GSM modem's one call).
		if (t.usage != null)
			put(inst, 'percent', 'usage', t.usage);
		// GSM signal in dBm (negative; a gauge takes any value).
		if (t.gsm?.rssi != null)
			put(inst, 'gauge', 'rssi', t.gsm.dbm);
	}

	for (let name, q in (snap.queues ?? {})) {
		let inst = `ringgroup-${ident(name)}`;
		put(inst, 'gauge', 'waiting', q.waiting);
		put(inst, 'gauge', 'holdtime', q.holdtime);
		put(inst, 'derive', 'completed', q.completed);
		put(inst, 'derive', 'abandoned', q.abandoned);
	}

	let parties = 0;
	for (let name, c in (snap.conferences ?? {}))
		parties += c.members;
	put('conferences', 'gauge', 'participants', parties);

	return out;
};
