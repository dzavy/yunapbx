// SPDX-License-Identifier: GPL-2.0-or-later
//
// SIP over TLS with a certificate that is already on the router (from acme,
// uploaded, ...). Getting and renewing the certificate is not our job.
//
// Asterisk runs as the asterisk user and usually cannot read the key (acme
// keeps it root-only), so apply copies certificate and key into the
// generated files (0640 root:asterisk). Their names carry a hash of the
// content: a renewed certificate changes the paths in pjsip.conf, and the
// reload then rebuilds the TLS transport (allow_reload). Running
// "yunapbx-gen apply" after a renewal is enough.
'use strict';

import * as fs from 'fs';
import { run, shell_quote } from 'yunapbx.util';

export const LIVE_DIR = '/var/etc/yunapbx';

export function enabled(m) {
	return m.sip.sip_tls_port != null;
};

function looks_like(content, what) {
	return index(content, `-----BEGIN ${what}`) >= 0 ||
		(what == 'PRIVATE KEY' && match(content, /-----BEGIN [A-Z ]*PRIVATE KEY-----/) != null);
}

// Reads the certificate and key the configuration names (paths under
// root, for tests). Returns null when TLS is off, { error } when the files
// are unusable, else { hash, cert, key, cert_name, key_name }.
export function read_files(m, root) {
	if (!enabled(m))
		return null;
	let cp = (root ?? '') + m.sip.tls_cert, kp = (root ?? '') + m.sip.tls_key;
	let cert = fs.readfile(cp), key = fs.readfile(kp);
	if (cert == null)
		return { error: `Unable to read the TLS certificate ${m.sip.tls_cert}` };
	if (key == null)
		return { error: `Unable to read the TLS key ${m.sip.tls_key}` };
	if (!looks_like(cert, 'CERTIFICATE'))
		return { error: `${m.sip.tls_cert} is not a PEM certificate` };
	if (!looks_like(key, 'PRIVATE KEY'))
		return { error: `${m.sip.tls_key} is not a PEM private key` };
	let h = run(`cat ${shell_quote(cp)} ${shell_quote(kp)} | sha256sum`);
	let hash = substr(trim(h.output ?? ''), 0, 12);
	if (h.code != 0 || !match(hash, /^[0-9a-f]{12}$/))
		return { error: 'Unable to hash the TLS files' };
	return {
		hash: hash, cert: cert, key: key,
		cert_name: `tls-${hash}.crt`, key_name: `tls-${hash}.key`,
	};
};
