// SPDX-License-Identifier: GPL-2.0-or-later
//
// Network facts derived from the router's own configuration, so the PBX never
// duplicates what is configured under Network -> Interfaces / Firewall.
//
//   local_nets   IPv4 subnets of interfaces in firewall zones without
//                masquerading (LAN, guest, VPN, ...). Asterisk treats these
//                as "no NAT needed" (pjsip local_net).
//   wan_private  true if every IPv4 address on masquerading (WAN) zones is a
//                private/CGNAT address, i.e. this router is itself behind NAT.
'use strict';

import { cursor } from 'uci';
import { run, read_file } from 'yunapbx.util';

function ip4_to_int(a) {
	let p = split(a ?? '', '.');
	if (length(p) != 4)
		return null;
	let n = 0;
	for (let x in p) {
		if (!match(x, /^[0-9]{1,3}$/) || int(x) > 255)
			return null;
		n = n * 256 + int(x);
	}
	return n;
}

function int_to_ip4(n) {
	return sprintf('%d.%d.%d.%d', (n >> 24) & 255, (n >> 16) & 255, (n >> 8) & 255, n & 255);
}

export function network_cidr(address, bits) {
	let n = ip4_to_int(address);
	bits = int(bits);
	if (n == null || bits < 0 || bits > 32)
		return null;
	let mask = bits == 0 ? 0 : ((0xffffffff << (32 - bits)) & 0xffffffff);
	return `${int_to_ip4(n & mask)}/${bits}`;
};

const PRIVATE = [
	[ '10.0.0.0', 8 ], [ '172.16.0.0', 12 ], [ '192.168.0.0', 16 ],
	[ '100.64.0.0', 10 ],  // carrier-grade NAT
	[ '169.254.0.0', 16 ],
];

export function is_private(address) {
	for (let p in PRIVATE)
		if (network_cidr(address, p[1]) == `${p[0]}/${p[1]}`)
			return true;
	return false;
};

// "network" in a firewall zone is a list, or a space-separated string in
// older configs.
function zone_networks(z) {
	let n = z.network ?? [];
	if (type(n) == 'string')
		n = split(trim(n), /[ \t]+/);
	return filter(n, (x) => x != '');
}

// opts: { confdir, savedir, ifdump }. ifdump is a file with the output of
// "ubus call network.interface dump" (tests); otherwise ubus is called.
export function gather(opts) {
	let out = { local_nets: [], wan_private: null, warnings: [] };

	let dump;
	if (opts?.ifdump) {
		let data = read_file(opts.ifdump);
		dump = data ? json(data) : null;
	}
	else {
		let r = run('ubus call network.interface dump');
		if (r.code == 0) {
			try { dump = json(r.output); } catch (e) { dump = null; }
		}
	}
	if (!dump || type(dump.interface) != 'array') {
		push(out.warnings, 'Unable to read network interfaces; local networks are not configured');
		return out;
	}

	let fw = cursor(opts?.confdir, opts?.savedir).get_all('firewall') ?? {};
	let lan_ifaces = {}, wan_ifaces = {};
	for (let name in keys(fw)) {
		let z = fw[name];
		if (z['.type'] != 'zone')
			continue;
		let target = (z.masq == '1') ? wan_ifaces : lan_ifaces;
		for (let n in zone_networks(z))
			target[n] = true;
	}

	let nets = {}, wan_addrs = [];
	for (let i in dump.interface) {
		if (!i.up)
			continue;
		for (let a in (i['ipv4-address'] ?? [])) {
			if (lan_ifaces[i.interface] && !wan_ifaces[i.interface]) {
				let c = network_cidr(a.address, a.mask);
				if (c)
					nets[c] = true;
			}
			else if (wan_ifaces[i.interface]) {
				push(wan_addrs, a.address);
			}
		}
	}

	out.local_nets = sort(keys(nets));
	if (length(wan_addrs))
		out.wan_private = length(filter(wan_addrs, (a) => !is_private(a))) == 0;
	return out;
};
