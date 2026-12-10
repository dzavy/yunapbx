// SPDX-License-Identifier: GPL-2.0-or-later
//
// Asterisk Manager Interface protocol: framing, parsing and list actions.
// Pure functions, used by yunapbx-live (the socket and loop live there).
//
// A message is "Key: Value" lines ended by an empty line (CRLF). After
// connecting, Asterisk sends a single banner line first. A list action is
// answered with "Response: Success" + "EventList: start", events carrying
// the ActionID, and a final event with "EventList: Complete"; an empty list
// may instead be "Response: Error" (e.g. ConfbridgeListRooms).
'use strict';

export const PORT = 5038;
export const USER = 'yunapbx-live';

// Value for an action header: no line breaks, ever.
function clean(v) {
	return replace(`${v}`, /[\r\n]+/g, ' ');
}

export function action(name, id, fields) {
	let out = `Action: ${clean(name)}\r\nActionID: ${clean(id)}\r\n`;
	for (let k, v in (fields ?? {}))
		out += `${clean(k)}: ${clean(v)}\r\n`;
	return out + '\r\n';
};

export function parse_message(block) {
	let msg = {};
	for (let l in split(block, /\r?\n/)) {
		let i = index(l, ':');
		if (i <= 0)
			continue;
		let v = substr(l, i + 1);
		msg[substr(l, 0, i)] = (substr(v, 0, 1) == ' ') ? substr(v, 1) : v;
	}
	return msg;
};

// Returns feed(data) -> [ messages ] for one connection; keeps incomplete
// data between calls and drops the banner.
export function reader() {
	let buf = '', banner = true;
	return function(data) {
		buf += data;
		if (banner) {
			let nl = index(buf, '\n');
			if (nl < 0)
				return [];
			if (match(buf, /^Asterisk Call Manager/))
				buf = substr(buf, nl + 1);
			banner = false;
		}
		let out = [];
		while (true) {
			let m = match(buf, /\r?\n\r?\n/);
			if (!m)
				break;
			let end = index(buf, m[0]);
			let block = substr(buf, 0, end);
			buf = substr(buf, end + length(m[0]));
			if (length(trim(block)))
				push(out, parse_message(block));
		}
		return out;
	};
};

// Collects the answer to one list action. add(msg) returns true once the
// list is complete; items holds its events (without the final one).
export function collector() {
	let c = { items: [], done: false, error: null, response: null };
	c.add = function(msg) {
		if (msg.Response != null) {
			// The answer itself: all there is for single-response actions.
			c.response = msg;
			if (msg.Response == 'Error') {
				// "No active conferences." and the like: an empty list.
				c.error = msg.Message;
				c.done = true;
			}
			else if (lc(msg.EventList ?? '') != 'start')
				c.done = true;
		}
		else if (msg.Event != null) {
			if (lc(msg.EventList ?? '') == 'complete')
				c.done = true;
			else
				push(c.items, msg);
		}
		return c.done;
	};
	return c;
};

// "Secret" of our user in the generated manager.conf.
export function read_secret(manager_conf) {
	let in_user = false;
	for (let l in split(manager_conf ?? '', '\n')) {
		let s = match(l, /^\[([^\]]+)\]/);
		if (s) {
			in_user = (s[1] == USER);
			continue;
		}
		let m = in_user && match(l, /^secret *= *([^ ;]+)/);
		if (m)
			return m[1];
	}
	return null;
};
