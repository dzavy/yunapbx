// Softphone account details and QR code (softphone.uc), with a fake qrencode.
'use strict';

import * as fs from 'fs';
import { credentials, qr_text } from 'yunapbx.softphone';
import { validate } from 'yunapbx.validate';
import { ok, is, done, cfg } from 'lib';

let tmp = `/tmp/yunapbx-qr-${time()}`;
fs.mkdir(tmp);
let qr = `${tmp}/qrencode`;
fs.writefile(qr, `#!/bin/sh\necho "$@" > '${tmp}/args'; cat > '${tmp}/in'; echo '<svg>qr</svg>'\n`);
fs.chmod(qr, 493);

let m = validate(cfg(
	[ 'alice', 'phone', { number: '201', name: 'Alice', secret: 'Xk9pQ2mZ7vLw', vm_pin: '4711' } ],
	[ 'sip', 'sip', { sip_port: '5070' } ]
)).model;

// Names are validated (no & or <); the XML is escaped all the same.
m.phone[0].name = 'Alice & <Co>';
let c = credentials(m, 'alice', '192.168.1.1', 'wave', qr);
is([ c.server, c.port, c.username, c.password, trim(c.qr_svg) ], [ '192.168.1.1', 5070, '201', 'Xk9pQ2mZ7vLw', '<svg>qr</svg>' ], 'account details');
let x = fs.readfile(`${tmp}/in`);
ok(index(x, '<RegisterServer>192.168.1.1:5070</RegisterServer>') >= 0 && index(x, '<AuthPass>Xk9pQ2mZ7vLw</AuthPass>') >= 0, 'Wave XML account');
ok(index(x, '<DisplayName>Alice &amp; &lt;Co&gt;</DisplayName>') >= 0, 'XML escaped');
ok(index(fs.readfile(`${tmp}/args`), 'Xk9pQ2mZ7vLw') < 0, 'password not on the command line');

credentials(m, 'alice', 'fe80::1', 'uri', qr);
is(fs.readfile(`${tmp}/in`), 'sip:201:Xk9pQ2mZ7vLw@[fe80::1]:5070', 'SIP URI, IPv6 in brackets');
is(credentials(m, 'alice', 'pbx.lan', 'bogus', qr).format, 'wave', 'unknown format falls back to Wave');

ok(credentials(m, 'bob', 'pbx.lan', 'uri', qr).error, 'unknown phone');
ok(credentials(m, 'alice', 'x; reboot', 'uri', qr).error, 'host checked');
ok(credentials(m, 'alice', "a'b", 'uri', qr).error, 'quote in host refused');
ok(credentials(null, 'alice', 'pbx.lan', 'uri', qr).error, 'invalid configuration');
is(credentials(m, 'alice', 'pbx.lan', 'uri', `${tmp}/missing`).qr_svg, null, 'no QR without qrencode');
is(qr_text({ server: 'h', port: 5060, username: '1', password: 'p', name: 'n' }, 'uri'), 'sip:1:p@h:5060', 'qr_text');
is(qr_text({ server: 'h', port: 5061, transport: 'tls', username: '1', password: 'p', name: 'n' }, 'uri'), 'sip:1:p@h:5061;transport=tls', 'qr_text over TLS');

system(`rm -rf '${tmp}'`);
done();
