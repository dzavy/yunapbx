'use strict';

import { parse_interval, interval_lines } from 'yunapbx.timeframe';
import { parse as parse_dest } from 'yunapbx.dest';
import { ok, is, done } from 'lib';

is(parse_interval('mon-fri 09:00-17:30'), { kind: 'week', days: 'mon-fri', time: '09:00-17:30' }, 'weekday range');
is(parse_interval('sat'), { kind: 'week', days: 'sat', time: '*' }, 'whole day');
is(parse_interval('* 22:00-24:00').time, '22:00-23:59', '24:00 becomes 23:59');
ok(parse_interval('*').error, '"*" alone rejected');
ok(parse_interval('mon-fry').error, 'unknown weekday');
ok(parse_interval('mon 25:00-26:00').error, 'bad time');
is(parse_interval('12-24..01-02'), { kind: 'date', year: false, start: 1224, end: 102 }, 'recurring date range');
is(parse_interval('2026-12-24..2027-01-02'), { kind: 'date', year: true, start: 20261224, end: 20270102 }, 'dated range');
ok(parse_interval('2027-01-02..2026-12-24').error, 'backwards dated range');
ok(parse_interval('2027-01-02..12-24').error, 'mixed year range');
ok(parse_interval('13-01').error, 'bad month');

is(interval_lines(parse_interval('mon-fri 09:00-17:00'), 'Europe/Prague', 'yes'),
	[ 'GotoIfTime(09:00-17:00,mon-fri,*,*,Europe/Prague?yes)' ], 'week item compiles to GotoIfTime');
is(interval_lines(parse_interval('12-24..01-02'), null, 'yes'),
	[ 'GotoIf($[${md} >= 1224 | ${md} <= 102]?yes)' ], 'year-wrapping date range');

is(parse_dest('phone:alice'), { kind: 'phone', target: 'alice', option: null }, 'phone destination');
ok(parse_dest('phone:alice:x').error, 'phone takes no option');
ok(parse_dest('hangup:maybe').error, 'bad hangup kind');
ok(parse_dest('external:00420123').kind == 'external', 'external destination');
ok(parse_dest('external:12a').error, 'external must be digits');
is(parse_dest('ringgroup:sales'), { kind: 'ringgroup', target: 'sales', option: null }, 'ring group destination');
ok(parse_dest('conference:board:x').error, 'conference takes no option');
ok(parse_dest('nope').error, 'missing target');

done();
