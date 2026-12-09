// Diagnostics (diag.uc) against the fake Asterisk and a fake msmtp.
'use strict';

import * as fs from 'fs';
import * as diag from 'yunapbx.diag';
import { validate } from 'yunapbx.validate';
import { ok, is, done, cfg } from 'lib';

let tmp = `/tmp/yunapbx-diag-${time()}`;
system(`mkdir -p '${tmp}/log'`);
let calls = `${tmp}/calls`;
let ast = `${tmp}/asterisk`;
fs.writefile(ast, `#!/bin/sh\nFAKE_AST_LOG='${calls}' exec '${getenv('YUNAPBX_ROOT')}/tests/fake-asterisk.sh' "$@"\n`);
fs.chmod(ast, 493);
let down = `${tmp}/asterisk-down`;
fs.writefile(down, `#!/bin/sh\nFAKE_AST_DOWN=1 exec '${getenv('YUNAPBX_ROOT')}/tests/fake-asterisk.sh' "$@"\n`);
fs.chmod(down, 493);
// Fake msmtp: keeps its arguments, config and message; fails for "fail@".
let msmtp = `${tmp}/msmtp`;
fs.writefile(msmtp, `#!/bin/sh\necho "$@" > '${tmp}/msmtp.args'; cp "$2" '${tmp}/msmtp.rc'; cat > '${tmp}/msmtp.msg'\n` +
	`grep -q 'To: <fail@' '${tmp}/msmtp.msg' && { echo 'msmtp: authentication failed (method PLAIN)' >&2; exit 77; }\nexit 0\n`);
fs.chmod(msmtp, 493);

let o = { asterisk: ast, logdir: `${tmp}/log`, statedir: `${tmp}/state`, msmtp: msmtp, sip_debug_secs: 1 };
function commands() {
	let c = split(trim(fs.readfile(calls) ?? ''), '\n');
	fs.unlink(calls);
	return filter(c, (l) => l != 'core show version');
}

let m = validate(cfg(
	[ 'alice', 'phone', { number: '201', name: 'Alice', secret: 'Xk9pQ2mZ7vLw', vm_pin: '4711' } ],
	[ 'bob', 'phone', { number: '202', name: 'Bob', secret: 'Xk9pQ2mZ7vLx', vm_pin: '4712', enabled: '0' } ],
	[ 'smtp', 'smtp', { host: 'mail.example.com', user: 'pbx', password: 'Mail-Pa55word', from: 'pbx@example.com' } ]
)).model;

// --- log tail ------------------------------------------------------------------
// A fake logread: prints its arguments, then three log lines.
fs.writefile(`${tmp}/logread`, `#!/bin/sh\necho "$@" > '${tmp}/logread-args'\nprintf 'one\\ntwo\\nthree\\n'\n`);
fs.chmod(`${tmp}/logread`, 493);
let lo = { ...o, logread: `${tmp}/logread` };
is(diag.log_tail(lo, 'messages', 2), { log: 'messages', text: 'two\nthree\n' }, 'last lines of the system log');
is(replace(fs.readfile(`${tmp}/logread-args`), /\n$/, ''), '-e ^asterisk[:[]', 'only Asterisk lines');
is(diag.log_tail(lo, 'messages', 'x; reboot').text, 'one\ntwo\nthree\n', 'bad line count falls back to the default');
is(diag.log_tail(o, 'sip'), { log: 'sip', text: '', enabled: false }, 'no SIP trace while off');

// --- test call -----------------------------------------------------------------------
ok(diag.test_call(o, m, '201; core stop now').error, 'number checked');
ok(index(diag.test_call(o, m, '202').error, 'No enabled phone') == 0, 'disabled phone refused');
ok(diag.test_call(o, null, '201').error, 'invalid configuration');
ok(index(diag.test_call({ ...o, asterisk: down }, m, '201').error, 'not running') > 0, 'Asterisk down');
commands();
is(diag.test_call(o, m, '201').phone, '201', 'test call started');
is(commands(), [ 'channel originate PJSIP/201 application Playback demo-congrats' ], 'originate command');

// --- SIP debug -------------------------------------------------------------------------
is(diag.sip_debug(o), { enabled: false }, 'SIP logging off initially');
fs.writefile(`${tmp}/log/yunapbx-sip.log`, 'old trace');
let st = diag.sip_debug(o, true);
ok(st.enabled && st.until == st.since + 1, 'SIP logging on, with an end time');
ok(!fs.access(`${tmp}/log/yunapbx-sip.log`), 'old trace removed');
is(slice(commands(), 0, 3), [ 'logger remove channel yunapbx-sip.log', 'logger add channel yunapbx-sip.log notice,warning,error,verbose', 'pjsip set logger on' ], 'logger channel and pjsip logger');
ok(diag.sip_debug(o).enabled, 'state reported');
ok(diag.log_tail(o, 'sip').enabled, 'log tail reports SIP logging');
// The background job switches it off again.
system('sleep 2.5');
ok(!diag.sip_debug(o).enabled, 'switched off after the time limit');
is(commands(), [ 'pjsip set logger off', 'logger remove channel yunapbx-sip.log' ], 'switched off in Asterisk too');
diag.sip_debug(o, true);
is(diag.sip_debug(o, false), { enabled: false }, 'switched off by hand');
ok(diag.sip_debug({ ...o, asterisk: down }, true).error, 'cannot enable while Asterisk is down');

// --- test e-mail ------------------------------------------------------------------------
ok(diag.test_email(o, m, 'x@y; rm -rf /').error, 'address checked');
ok(index(diag.test_email(o, validate(cfg()).model, 'a@example.com').error, 'No SMTP') == 0, 'no SMTP server');
is(diag.test_email(o, m, 'admin@example.com'), { sent: 'admin@example.com' }, 'test message sent');
let msg = fs.readfile(`${tmp}/msmtp.msg`);
ok(index(msg, 'To: <admin@example.com>\r\n') >= 0 && index(msg, 'From: YunaPBX <pbx@example.com>') >= 0, 'message headers');
ok(index(fs.readfile(`${tmp}/msmtp.rc`), 'password Mail-Pa55word') >= 0, 'mailer config used');
is(filter(fs.lsdir(`${tmp}/state`), (f) => f != 'sip_debug'), [], 'temporary files removed');
is(diag.test_email(o, m, 'fail@example.com'), { error: 'msmtp: authentication failed (method PLAIN)' }, 'msmtp error reported');

system(`sleep 1.5; rm -rf '${tmp}'`);
done();
