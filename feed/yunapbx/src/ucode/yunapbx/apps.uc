// SPDX-License-Identifier: GPL-2.0-or-later
//
// Config files for Asterisk applications: ring groups (queues.conf),
// conferences (confbridge.conf), call parking (res_parking.conf) and music
// on hold (musiconhold.conf). Their dialplan is in dialplan.uc.
'use strict';

import { section, file, yesno } from 'yunapbx.conf';
import { by_name, moh_classes, moh_dir } from 'yunapbx.model';

// Queue statuses that send the caller to the ring group's dest_empty.
export const RG_EMPTY = [ 'JOINEMPTY', 'LEAVEEMPTY', 'JOINUNAVAIL', 'LEAVEUNAVAIL', 'FULL' ];

// Members are called through yuna-rg-member so that DND applies; the
// device state of the phone tells the queue whether a member is free.
export function render_queues(m) {
	let blocks = [
		section('general', [
			[ 'persistentmembers', 'no' ],
			[ 'autofill', 'yes' ],
		]),
	];
	for (let rg in m.ringgroup) {
		let lines = [
			`; ${rg.name}`,
			[ 'strategy', rg.strategy ],
			[ 'timeout', rg.member_timeout ],
			[ 'retry', 2 ],
			[ 'wrapuptime', 0 ],
			[ 'ringinuse', 'no' ],
			[ 'announce-position', yesno(rg.announce_position) ],
			[ 'announce-frequency', rg.announce_position ? 30 : 0 ],
			// No free member: leave for dest_empty instead of waiting.
			[ 'joinempty', 'unavailable,invalid,unknown' ],
			[ 'leavewhenempty', 'unavailable,invalid,unknown' ],
			[ 'musicclass', rg.moh ],
		];
		for (let name in rg.member) {
			let ph = by_name(m.phone, name);
			if (!ph?.enabled)
				continue;
			push(lines, `member => Local/${ph.number}@yuna-rg-member/n,0,${ph.name},PJSIP/${ph.number}`);
		}
		push(blocks, section(`rg-${rg['.name']}`, lines));
	}
	return file(blocks);
};

// Each room has a bridge profile and user profiles for members and admins.
export function render_confbridge(m) {
	let blocks = [ section('general', []) ];
	for (let c in m.conference) {
		let n = c['.name'];
		let user = [
			[ 'type', 'user' ],
			[ 'music_on_hold_when_empty', yesno(c.moh_when_alone) ],
			[ 'announce_user_count', 'no' ],
			[ 'announce_join_leave', yesno(c.announce_join) ],
			[ 'wait_marked', c.wait_for_admin ? 'yes' : null ],
			[ 'end_marked', c.end_when_admin_leaves ? 'yes' : null ],
			[ 'startmuted', c.admin_only_talk ? 'yes' : null ],
		];
		push(blocks,
			section(`yuna-bridge-${n}`, [
				`; ${c.name}`,
				[ 'type', 'bridge' ],
				[ 'max_members', c.max_members ],
			]),
			section(`yuna-user-${n}`, user),
			section(`yuna-admin-${n}`, [
				[ 'type', 'user' ],
				[ 'admin', 'yes' ],
				[ 'marked', 'yes' ],
				[ 'music_on_hold_when_empty', yesno(c.moh_when_alone) ],
				[ 'announce_join_leave', yesno(c.announce_join) ],
			]));
	}
	return file(blocks);
};

// Calls transferred to the parking number wait in the first free slot;
// dialling the slot picks them up. Unanswered calls go back to the phone
// that parked them.
export function render_parking(m) {
	let p = m.parking;
	let blocks = [ section('general', [ [ 'parkeddynamic', 'no' ] ]) ];
	if (p.enabled)
		push(blocks, section('default', [
			[ 'parkext', p.number ],
			[ 'parkpos', `${p.first}-${p.last}` ],
			[ 'context', 'yuna-park' ],
			[ 'parkingtime', p.timeout ],
			[ 'comebacktoorigin', 'yes' ],
			[ 'findslot', 'next' ],
			[ 'parkinghints', 'yes' ],
			[ 'parkedmusicclass', 'default' ],
		]));
	return file(blocks);
};

export function render_moh(m) {
	let blocks = [];
	for (let c in moh_classes(m))
		push(blocks, section(c['.name'], [
			c.name ? `; ${c.name}` : null,
			[ 'mode', 'files' ],
			[ 'directory', moh_dir(m, c['.name']) ],
			[ 'sort', c.random ? 'random' : 'alpha' ],
		]));
	return file(blocks);
};
