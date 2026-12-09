// Unit tests for yunapbx.netinfo. Run via tests/run.sh (needs YUNAPBX_ROOT).
'use strict';

import { network_cidr, is_private, gather } from 'yunapbx.netinfo';

let count = 0, failures = 0;
function ok(cond, name) {
	count++;
	if (!cond) failures++;
	print(`${cond ? 'ok' : 'not ok'} ${count} - ${name}\n`);
}

let root = getenv('YUNAPBX_ROOT');

ok(network_cidr('192.168.1.1', 24) == '192.168.1.0/24', 'host address masked to network');
ok(network_cidr('10.8.3.1', 16) == '10.8.0.0/16', '/16 masking');
ok(network_cidr('203.0.113.77', 32) == '203.0.113.77/32', '/32 kept');
ok(network_cidr('1.2.3.4', 0) == '0.0.0.0/0', '/0');
ok(network_cidr('300.1.1.1', 24) == null, 'invalid address rejected');
ok(network_cidr('1.2.3', 24) == null, 'short address rejected');

ok(is_private('192.168.0.50'), '192.168/16 is private');
ok(is_private('172.31.255.1'), '172.16/12 is private');
ok(!is_private('172.32.0.1'), '172.32 is public');
ok(is_private('100.64.1.1'), 'CGNAT is private');
ok(!is_private('203.0.113.10'), 'documentation range treated as public');

let n = gather({ confdir: `${root}/tests/golden/minimal/config`, ifdump: `${root}/tests/golden/minimal/ifdump.json` });
ok(length(n.local_nets) == 1 && n.local_nets[0] == '192.168.1.0/24', 'minimal: only lan zone counted, loopback ignored');
ok(n.wan_private === false, 'minimal: public WAN detected');

n = gather({ confdir: `${root}/tests/golden/nat/config`, ifdump: `${root}/tests/golden/nat/ifdump.json` });
ok(join(',', n.local_nets) == '10.8.0.0/16,192.168.1.0/24', 'nat: lan+guest zones, down/unzoned interfaces ignored');
ok(n.wan_private === true, 'nat: private WAN detected');

n = gather({ confdir: `${root}/tests/golden/nat/config`, ifdump: '/nonexistent' });
ok(length(n.local_nets) == 0 && length(n.warnings) == 1, 'missing interface data warns');

print(`1..${count}\n`);
exit(failures ? 1 : 0);
