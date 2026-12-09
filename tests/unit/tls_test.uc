// SIP over TLS: validation, certificate files (tls.uc) and how apply
// treats them (file modes, redaction).
'use strict';

import * as fs from 'fs';
import * as tls from 'yunapbx.tls';
import { validate } from 'yunapbx.validate';
import { render, file_meta } from 'yunapbx.render';
import { generated_file } from 'yunapbx.apply';
import { ok, is, done, cfg, has } from 'lib';

let golden = `${getenv('YUNAPBX_ROOT')}/tests/golden/tls/root`;
let tmp = `/tmp/yunapbx-tls-${time()}`;
system(`mkdir -p '${tmp}/etc'`);

function sip(o) {
	let s = { sip_port: '5060', rtp_start: '10000', rtp_end: '10200' };
	for (let k, v in o)
		s[k] = v;
	return [ 'sip', 'sip', s ];
}
function phone(o) {
	let p = { number: '201', name: 'Alice', secret: 'Xk9pQ2mZ7vLwT4', voicemail: '0' };
	for (let k, v in o)
		p[k] = v;
	return [ 'alice', 'phone', p ];
}
const FILES = { sip_tls_port: '5061', tls_cert: '/etc/ssl/pbx.crt', tls_key: '/etc/ssl/pbx.key' };

// --- validation ---
let r = validate(cfg(sip({ sip_tls_port: '5061' })));
ok(has(r.errors, 'sip', 'tls_cert') && has(r.errors, 'sip', 'tls_key'), 'TLS port needs certificate and key');
r = validate(cfg(sip({ sip_tls_port: '10100', tls_cert: '/a', tls_key: '/b' })));
ok(has(r.errors, 'sip', 'sip_tls_port'), 'TLS port inside the RTP range');
r = validate(cfg(sip({ sip_tls_port: '5060', tls_cert: '/a', tls_key: '/b' })));
ok(has(r.errors, 'sip', 'sip_tls_port'), 'TLS port equal to the UDP port');
r = validate(cfg(sip({}), phone({ transport: 'tls' })));
ok(has(r.errors, 'alice', 'transport'), 'TLS phone without a TLS port');
r = validate(cfg(sip({}), phone({ srtp: '1' })));
ok(has(r.errors, 'alice', 'srtp'), 'SRTP needs TLS');
r = validate(cfg(sip(FILES), phone({ transport: 'tls', srtp: '1' })));
is(length(r.errors), 0, 'TLS phone with SRTP is valid');
let model = r.model;

// --- certificate files ---
is(tls.read_files(validate(cfg(sip({}))).model, golden), null, 'TLS off: no files');
let t = tls.read_files(model, golden);
ok(match(t.hash, /^[0-9a-f]{12}$/), 'hash of certificate and key');
is(t.cert_name, `tls-${t.hash}.crt`, 'certificate named after the hash');
is(t.cert, fs.readfile(`${golden}/etc/ssl/pbx.crt`), 'certificate content');
ok(index(tls.read_files(model, tmp).error, 'Unable to read the TLS certificate') == 0, 'missing certificate');
system(`mkdir -p '${tmp}/etc/ssl'; cp '${golden}/etc/ssl/pbx.key' '${tmp}/etc/ssl/pbx.crt'; cp '${golden}/etc/ssl/pbx.key' '${tmp}/etc/ssl/pbx.key'`);
ok(match(tls.read_files(model, tmp).error, /not a PEM certificate/), 'key given as certificate');
system(`cp '${golden}/etc/ssl/pbx.crt' '${tmp}/etc/ssl/pbx.crt'; echo renewed >> '${tmp}/etc/ssl/pbx.crt'`);
ok(tls.read_files(model, tmp).hash != t.hash, 'renewed certificate: new hash, new file names');

// --- rendering and apply ---
let out = render(model, { local_nets: [], tls: t });
is(out[t.key_name], t.key, 'key copied into the generated files');
ok(index(out['pjsip.conf'], `priv_key_file = /var/etc/yunapbx/${t.key_name}`) >= 0, 'pjsip.conf points at the copy');
ok(index(out['pjsip.conf'], 'media_encryption = sdes') >= 0, 'SRTP');
out = render(model, { local_nets: [] });
ok(index(out['pjsip.conf'], 'transport-tls') < 0, 'no usable files: no TLS transport');
is(file_meta(t.key_name).mode, 416, 'key is 0640');
is(file_meta(t.key_name).owner, 'root:asterisk', 'key readable by group asterisk');

system(`mkdir -p '${tmp}/live'; cp '${golden}/etc/ssl/pbx.key' '${tmp}/live/${t.key_name}'`);
let shown = generated_file({ live: `${tmp}/live` }, t.key_name);
ok(shown != null && index(shown, 'PRIVATE KEY') < 0, 'key not shown in LuCI');

fs.writefile(`${tmp}/live/manager.conf`, '[yunapbx-live]\nsecret = 0123456789abcdef\n');
is(generated_file({ live: `${tmp}/live` }, 'manager.conf'), '[yunapbx-live]\nsecret = ********\n', 'AMI secret not shown in LuCI');

system(`rm -rf '${tmp}'`);
done();
