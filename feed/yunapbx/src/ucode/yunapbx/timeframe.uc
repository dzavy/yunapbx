// SPDX-License-Identifier: GPL-2.0-or-later
//
// Timeframe interval syntax (spec 3.12), one interval per UCI list item:
//
//   mon-fri 09:00-17:30     weekday range with time range
//   sat                     whole day
//   * 08:00-18:00           every day, time range (may wrap midnight)
//   12-25                   recurring date
//   12-24..12-26            recurring date range (may wrap the year end)
//   2027-01-01              one date
//   2026-12-24..2027-01-02  date range
//
// Weekday/time items compile to GotoIfTime(); date items compile to STRFTIME
// comparisons because GotoIfTime() has no year field.
'use strict';

const DAYS = [ 'mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun' ];

function parse_time(t) {
	let m = match(t, /^([0-9]{2}):([0-9]{2})$/);
	if (!m)
		return null;
	let h = int(m[1]), mi = int(m[2]);
	if (h > 24 || mi > 59 || (h == 24 && mi != 0))
		return null;
	return t;
}

function parse_date(d) {
	let m = match(d, /^(([0-9]{4})-)?([0-9]{2})-([0-9]{2})$/);
	if (!m)
		return null;
	let mo = int(m[3]), day = int(m[4]);
	if (mo < 1 || mo > 12 || day < 1 || day > 31)
		return null;
	if (m[2] != null)
		return { year: true, value: int(m[2]) * 10000 + mo * 100 + day };
	return { year: false, value: mo * 100 + day };
}

// Returns { kind: 'week', days, time } | { kind: 'date', year, start, end }
// or { error }.
export function parse_interval(v) {
	let m = match(v, /^(\*|[a-z]{3}(-[a-z]{3})?)( ([0-9:]{5})-([0-9:]{5}))?$/);
	if (m) {
		let days = m[1];
		if (days != '*')
			for (let d in split(days, '-'))
				if (!(d in DAYS))
					return { error: `unknown weekday "${d}" (use mon, tue, wed, thu, fri, sat, sun)` };
		let time = '*';
		if (m[3] != null) {
			let a = parse_time(m[4]), b = parse_time(m[5]);
			if (!a || !b)
				return { error: 'times must be HH:MM between 00:00 and 24:00' };
			// Asterisk's GotoIfTime() does not accept 24:00.
			time = `${a}-${b == '24:00' ? '23:59' : b}`;
		}
		if (days == '*' && time == '*')
			return { error: 'an interval of "*" alone matches always; use a time range' };
		return { kind: 'week', days: days, time: time };
	}

	let parts = split(v, '..');
	if (length(parts) > 2)
		return { error: 'invalid date range' };
	let a = parse_date(parts[0]), b = (length(parts) == 2) ? parse_date(parts[1]) : a;
	if (!a || !b)
		return { error: 'must be like "mon-fri 09:00-17:00", "sat", "12-25" or "2026-12-24..2027-01-02"' };
	if (a.year != b.year)
		return { error: 'both ends of a date range need a year, or neither' };
	if (a.year && a.value > b.value)
		return { error: 'date range ends before it starts' };
	return { kind: 'date', year: a.year, start: a.value, end: b.value };
};

export function check_interval(v) {
	return parse_interval(v).error ?? null;
};

// Dialplan condition lines for one interval, jumping to `label` on match.
// tz is an IANA name or null.
export function interval_lines(iv, tz, label) {
	if (iv.kind == 'week') {
		let spec = `${iv.time},${iv.days},*,*${tz ? ',' + tz : ''}`;
		return [ `GotoIfTime(${spec}?${label})` ];
	}

	let v = iv.year ? '${ymd}' : '${md}';
	if (iv.start <= iv.end)
		return [ `GotoIf($[${v} >= ${iv.start} & ${v} <= ${iv.end}]?${label})` ];
	// Recurring range across the year end, e.g. 12-24..01-02.
	return [ `GotoIf($[${v} >= ${iv.start} | ${v} <= ${iv.end}]?${label})` ];
};
