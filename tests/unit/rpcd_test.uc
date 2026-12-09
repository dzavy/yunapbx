// Loads the rpcd plugin like rpcd does and calls the side-effect-free methods.
'use strict';

import * as fs from 'fs';
import * as gen from 'yunapbx.apply';

let count = 0, failures = 0;
function ok(cond, name) {
	count++;
	if (!cond) failures++;
	print(`${cond ? 'ok' : 'not ok'} ${count} - ${name}\n`);
}

let plugin = loadfile(`${getenv('YUNAPBX_ROOT')}/feed/yunapbx/src/rpcd/yunapbx.uc`)();
let m = plugin?.yunapbx;
ok(type(m) == 'object', 'plugin returns the yunapbx ubus object');

for (let name in [ 'status', 'last_apply', 'generated_files', 'generated_file', 'revert', 'gen_secret', 'live_status', 'clear_feature', 'call_history', 'sounds', 'system_sounds', 'sound_import', 'sound_delete', 'moh_list', 'moh_import', 'moh_delete', 'log_tail', 'test_call', 'sip_debug', 'test_email', 'media_fetch', 'phone_credentials', 'sms_list', 'sms_send' ])
	ok(type(m?.[name]?.call) == 'function', `method ${name} is callable`);

let pin = m.gen_secret.call({ args: { kind: 'pin' } }).value;
ok(match(pin, /^[0-9]{6}$/) != null, 'gen_secret pin is 6 digits');

let s1 = m.gen_secret.call({ args: { kind: 'secret' } }).value;
let s2 = m.gen_secret.call({ args: {} }).value;
ok(match(s1, /^[A-Za-z0-9]{24}$/) != null, 'gen_secret secret is 24 alphanumerics');
ok(s1 != s2, 'secrets differ between calls');

// On the build host there is no Asterisk, ubus or /etc/config/yunapbx.
let st = m.status.call({});
ok(st.asterisk?.running === false, 'status: asterisk not running is reported');
ok(type(st.network?.local_nets) == 'array', 'status: network facts present');

ok(m.generated_file.call({ args: { name: '../../etc/shadow' } }).error != null, 'generated_file refuses names outside the generated set');

ok(m.clear_feature.call({ args: { number: '201 ; core stop now' } }).error != null, 'clear_feature rejects non-numeric extensions');
ok(m.clear_feature.call({ args: { number: '201', key: 'x/y' } }).error != null, 'clear_feature rejects unknown keys');

// Secrets are redacted from generated files shown in LuCI.
let live = `/tmp/rpcd-live-${time()}`;
fs.mkdir(live);
fs.writefile(`${live}/pjsip.conf`, '[201]\ntype = auth\npassword = Xk9pQ2mZ7vLwT4\n');
fs.writefile(`${live}/msmtprc`, 'user a\npassword Mail-Pa55word\n');
fs.writefile(`${live}/voicemail.conf`, '[default]\n201 => 4711,Alice,,,\n');
let shown = join('', map([ 'pjsip.conf', 'msmtprc', 'voicemail.conf' ], (n) => gen.generated_file({ live: live }, n)));
ok(index(shown, 'Xk9pQ2mZ7vLwT4') < 0 && index(shown, 'Mail-Pa55word') < 0 && index(shown, '4711') < 0, 'secrets redacted from generated files');
ok(index(shown, '201 => ****,Alice') >= 0, 'redacted file keeps its structure');
system(`rm -rf '${live}'`);

print(`1..${count}\n`);
exit(failures ? 1 : 0);
