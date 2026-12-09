// Live status parsers and call history reader against captured output.
'use strict';

import * as fs from 'fs';
import { parse_contacts, parse_registrations, parse_channels, parse_features } from 'yunapbx.live';
import { parse_line, history } from 'yunapbx.cdr';
import { ok, is, done } from 'lib';

const FX = `${getenv('YUNAPBX_ROOT')}/tests/fixtures`;
const fx = (n) => fs.readfile(`${FX}/${n}`);

let c = parse_contacts(fx('pjsip-contacts.txt'));
is(c['201'], [ { uri: 'sip:201@192.168.1.50:5062;ob', status: 'Avail', rtt_ms: 12.345 } ], 'phone contact');
is(c['trunk-backup'][0].rtt_ms, null, 'nan RTT is null');
ok(!c['<Aor'], 'header line ignored');

is(parse_registrations(fx('pjsip-registrations.txt')),
	{ 'trunk-prov': { server: 'sip:127.0.0.1', status: 'Registered' } }, 'registrations');

let ch = parse_channels(fx('channels-concise.txt'));
is(length(ch), 2, 'two channels');
is([ ch[0].channel, ch[0].duration, ch[0].bridge ], [ 'PJSIP/201-00000001', 42, '1234-abcd' ], 'channel fields');

is(parse_features(fx('astdb.txt')), { '201': { cfu: '0601234567' }, '202': { dnd: '1' } }, 'forward/DND state, unknown keys ignored');

is(parse_line('"a","b ""c""","",d'), [ 'a', 'b "c"', '', 'd' ], 'CSV quoting');

let h = history({ file: `${FX}/Master.csv` });
is(h.total, 3, 'history: all rows');
is(map(h.rows, (r) => r.uniqueid), [ '1764590400.4', '1764586800.3', '1764583200.1' ], 'history: newest first');
is(h.rows[1].clid, '"Ext, "quoted"" <0601234567>', 'history: quoted caller ID');
is(h.rows[2].yuna_dir, 'int', 'history: internal call direction');
is(h.rows[0].billsec, 120, 'history: numbers converted');

h = history({ file: `${FX}/Master.csv`, direction: 'in' });
is(map(h.rows, (r) => r.yuna_did), [ '420222333444' ], 'history: filter by direction');
h = history({ file: `${FX}/Master.csv`, search: '0601' });
is(h.total, 2, 'history: search');
h = history({ file: `${FX}/Master.csv`, limit: 1, offset: 1 });
is([ h.total, h.rows[0].uniqueid ], [ 3, '1764586800.3' ], 'history: paging');
is(history({ file: `${FX}/missing.csv` }), { total: 0, rows: [] }, 'history: no file yet');
is(h.rows[0].yuna_in_trunk, '', 'history: lines from before yuna_in_trunk');

// A GSM call forwarded out through the SIP trunk: one line, both trunks.
let csv = `/tmp/yunapbx-cdr-${time()}.csv`;
fs.writefile(csv, '"2026-12-02 09:00:00","2026-12-02 09:00:02","2026-12-02 09:01:02","<0777000444>","0777000444","0601234567","route-national-dial","Dongle/gsm-0100000001","PJSIP/trunk-prov-00000007","ANSWERED","62","60","1764666000.7","out","prov","","","gsm"\n');
h = history({ file: csv });
is([ h.rows[0].yuna_trunk, h.rows[0].yuna_in_trunk ], [ 'prov', 'gsm' ], 'history: incoming and outgoing trunk');
is(history({ file: csv, search: 'gsm' }).total, 1, 'history: search finds the incoming trunk');
fs.unlink(csv);

done();
