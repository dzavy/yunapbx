// SPDX-License-Identifier: GPL-2.0-or-later
//
// yunapbx-gen - generate Asterisk configuration from /etc/config/yunapbx.
//
// Installed as /usr/share/yunapbx/yunapbx-gen.uc and started by the
// /usr/sbin/yunapbx-gen shell wrapper (see there for why).
//
// Usage: yunapbx-gen <command> [options]
//
// Commands:
//   check            validate the configuration, print JSON {errors, warnings}
//   render DIR       render files into DIR (no swap, no reload)
//   apply            validate, render, activate, reload Asterisk
//   revert           swap the previous generated configuration back in
//   report           print the last apply report
//   cleanup          delete call recordings older than recording.keep_days
//
// Options:
//   --config-dir DIR   UCI config directory      (default /etc/config)
//   --live DIR         generated config dir      (default /var/etc/yunapbx)
//   --state-dir DIR    report directory          (default /var/run/yunapbx)
//   --asterisk BIN     asterisk binary           (default /usr/sbin/asterisk)
//   --no-reload        never reload Asterisk
//   --ifdump FILE      use FILE instead of "ubus call network.interface dump"
//   --root DIR         prefix for runtime paths such as /var/spool (tests)
//   --modules LIST     optional packages to assume, e.g. "recording,dongle"
//                      (default: the installed ones)
//
// Exit status: 0 on success (incl. "unchanged"), 1 on errors, 2 on bad usage.
'use strict';

import * as gen from 'yunapbx.apply';
import { cleanup } from 'yunapbx.media';

function usage() {
	warn('Usage: yunapbx-gen check|render DIR|apply|revert|report|cleanup [--config-dir DIR] [--live DIR] [--state-dir DIR] [--asterisk BIN] [--no-reload] [--ifdump FILE] [--root DIR] [--modules LIST]\n');
	exit(2);
}

let opts = {}, args = [];
// The wrapper passes "--" so older ucode stops option parsing; newer ucode
// versions may hand it through.
let argv = (ARGV[0] == '--') ? slice(ARGV, 1) : ARGV;
for (let i = 0; i < length(argv); i++) {
	let a = argv[i];
	switch (a) {
	case '--config-dir': opts.confdir  = argv[++i]; break;
	case '--live':       opts.live     = argv[++i]; break;
	case '--state-dir':  opts.statedir = argv[++i]; break;
	case '--asterisk':   opts.asterisk = argv[++i]; break;
	case '--no-reload':  opts.reload   = false;     break;
	case '--ifdump':     opts.ifdump   = argv[++i]; break;
	case '--root':       opts.root     = argv[++i]; break;
	case '--modules':    opts.modules  = argv[++i]; break;
	case '-h':
	case '--help':       usage();
	default:
		if (substr(a, 0, 2) == '--')
			usage();
		push(args, a);
	}
}

function out(obj) {
	print(sprintf('%.J\n', obj));
}

let result;
switch (args[0]) {
case 'check':
	result = gen.check(opts);
	out(result);
	exit(length(result.errors) ? 1 : 0);

case 'render':
	if (args[1] == null)
		usage();
	result = gen.render_to(opts, args[1]);
	out(result);
	exit(length(result.errors) ? 1 : 0);

case 'cleanup':
	result = cleanup({ confdir: opts.confdir, root: opts.root });
	out(result);
	exit(result.error ? 1 : 0);

case 'apply':
	result = gen.apply(opts);
	out(result);
	exit(result.status == 'error' ? 1 : 0);

case 'revert':
	result = gen.revert(opts);
	out(result);
	exit(result.status == 'error' ? 1 : 0);

case 'report':
	out(gen.read_report(opts));
	exit(0);

default:
	usage();
}
