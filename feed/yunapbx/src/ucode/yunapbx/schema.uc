// SPDX-License-Identifier: GPL-2.0-or-later
//
// UCI schema for /etc/config/yunapbx (spec section 3).
//
// Section kinds:
//   singleton: true   exactly one section, named after its type
//   named: true       collection; sections must be named (referenced by name)
//   (neither)         collection; anonymous sections allowed (order matters)
//
// Option fields: check, type ('int'|'bool'|string), list, default, required.
'use strict';

import { check, uint, oneof } from 'yunapbx.checks';
import { check_interval } from 'yunapbx.timeframe';

const C = check;

export const SCHEMA = {
	settings: {
		singleton: true,
		options: {
			country_code:   { check: C.digits3 },
			intl_prefix:    { check: C.prefix, default: '00' },
			natl_prefix:    { check: C.prefix, default: '0' },
			timezone:       { check: C.timezone },
			sound_language: { check: C.language, default: 'en' },
			storage:        { check: C.path },
			ext_min_len:    { check: uint(2, 6), type: 'int', default: '3' },
			ext_max_len:    { check: uint(2, 6), type: 'int', default: '4' },
			sip_message:    { check: C.bool, type: 'bool', default: '1' },
		},
	},

	// PBX-specific network settings only. Interfaces, local networks and
	// firewall rules come from the router's own configuration (netinfo.uc).
	sip: {
		singleton: true,
		options: {
			sip_port:         { check: C.port, type: 'int', default: '5060' },
			sip_tls_port:     { check: C.port, type: 'int' },
			rtp_start:        { check: C.rtp_port, type: 'int', default: '10000' },
			rtp_end:          { check: C.rtp_port, type: 'int', default: '10200' },
			// Only needed when the router itself is behind another NAT.
			external_address: { check: C.host },
		},
	},

	smtp: {
		singleton: true,
		options: {
			host:     { check: C.host },
			port:     { check: C.port, type: 'int', default: '587' },
			tls:      { check: C.bool, type: 'bool', default: '1' },
			user:     { check: C.username },
			password: { check: C.password },
			from:     { check: C.email },
		},
	},

	voicemail: {
		singleton: true,
		options: {
			max_msg_secs:       { check: uint(10, 3600), type: 'int', default: '180' },
			attach:             { check: C.bool, type: 'bool', default: '1' },
			delete_after_email: { check: C.bool, type: 'bool', default: '0' },
			email_subject:      { check: C.text },
			email_body:         { check: C.text, multiline: true },
		},
	},

	// Values LuCI pre-fills for new phones. Not used by the generator.
	phone_defaults: {
		singleton: true,
		options: {
			codec:        { check: C.codec, list: true },
			dtmf_mode:    { check: C.dtmf },
			nat:          { check: C.bool },
			route:        { check: C.ref, list: true },
			voicemail:    { check: C.bool },
			ring_timeout: { check: uint(5, 300) },
		},
	},

	phone: {
		named: true,
		options: {
			enabled:       { check: C.bool, type: 'bool', default: '1' },
			number:        { check: C.extension, required: true },
			name:          { check: C.label, required: true },
			secret:        { check: C.secret, required: true },
			codec:         { check: C.codec, list: true, default: [ 'g722', 'alaw', 'ulaw' ] },
			dtmf_mode:     { check: C.dtmf, default: 'rfc4733' },
			nat:           { check: C.bool, type: 'bool', default: '1' },
			max_contacts:  { check: uint(1, 10), type: 'int', default: '1' },
			cid_name:      { check: C.label },
			outbound_cid:  { check: C.dialstr },
			route:         { check: C.ref, list: true },
			pickup_group:  { check: C.ref, list: true },
			ring_timeout:  { check: uint(5, 300), type: 'int', default: '25' },
			voicemail:     { check: C.bool, type: 'bool', default: '1' },
			vm_pin:        { check: C.pin },
			vm_email:      { check: C.email },
			allow_forward: { check: C.bool, type: 'bool', default: '1' },
			allow_dnd:     { check: C.bool, type: 'bool', default: '1' },
		},
	},

	trunk: {
		named: true,
		options: {
			enabled:        { check: C.bool, type: 'bool', default: '1' },
			name:           { check: C.label, required: true },
			mode:           { check: oneof('register', 'ip'), default: 'register' },
			host:           { check: C.host, required: true },
			port:           { check: C.port, type: 'int', default: '5060' },
			outbound_proxy: { check: C.host },
			username:       { check: C.username },
			auth_user:      { check: C.username },
			secret:         { check: C.password },
			expiry:         { check: uint(60, 3600), type: 'int', default: '300' },
			match:          { check: C.cidr, list: true },
			codec:          { check: C.codec, list: true, default: [ 'alaw', 'ulaw' ] },
			dtmf_mode:      { check: C.dtmf, default: 'rfc4733' },
			cid_number:     { check: C.dialstr },
			cid_name:       { check: C.label },
			cid_method:     { check: oneof('from', 'pai', 'rpid'), default: 'from' },
			trust_rpid:     { check: C.bool, type: 'bool', default: '0' },
			from_user:      { check: C.username },
			from_domain:    { check: C.host },
			user_eq_phone:  { check: C.bool, type: 'bool', default: '0' },
			qualify:        { check: uint(0, 3600), type: 'int', default: '60' },
			cid_normalize:  { check: C.bool, type: 'bool', default: '1' },
			inbound:        { check: oneof('did', 'dest'), default: 'did' },
			inbound_dest:   { check: C.dest },
		},
	},

	emergency: {
		options: {
			number: { check: C.dialstr, required: true },
			trunk:  { check: C.ref },
		},
	},

	route: {
		named: true,
		options: {
			name:       { check: C.label, required: true },
			prefix:     { check: C.dialprefix, default: '' },
			min_len:    { check: uint(0, 20), type: 'int', required: true },
			max_len:    { check: uint(0, 20), type: 'int', required: true },
			strip:      { check: uint(0, 20), type: 'int', default: '0' },
			prepend:    { check: C.dialstr },
			trunk:      { check: C.ref, list: true, required: true },
			cid_number: { check: C.dialstr },
			pin:        { check: C.pin },
		},
	},

	// Outbound caller ID per extension range: prefix + (extension + add).
	cid_map: {
		options: {
			first:  { check: C.extension, required: true },
			last:   { check: C.extension, required: true },
			prefix: { check: C.dialprefix, default: '' },
			add:    { check: uint(0, 99999999), type: 'int', default: '0' },
		},
	},

	caller_rule: {
		options: {
			match:     { check: C.dialstr, required: true },
			exact:     { check: C.bool, type: 'bool', default: '0' },
			timeframe: { check: C.ref },
			action:    { check: oneof('block', 'dest'), default: 'block' },
			block:     { check: oneof('busy', 'congestion', 'hangup'), default: 'busy' },
			dest:      { check: C.dest },
		},
	},

	did: {
		options: {
			trunk:   { check: C.ref },
			did:     { check: C.dialstr, required: true },
			did_end: { check: C.dialstr },
			strip:   { check: uint(0, 32), type: 'int', default: '0' },
			add:     { check: uint(0, 99999999), type: 'int', default: '0' },
			dest:    { check: C.dest },
		},
	},

	timeframe: {
		named: true,
		options: {
			name:     { check: C.label },
			interval: { check: check_interval, list: true },
			exclude:  { check: check_interval, list: true },
		},
	},

	timeswitch: {
		named: true,
		options: {
			name:      { check: C.label },
			timeframe: { check: C.ref, required: true },
			dest_in:   { check: C.dest, required: true },
			dest_out:  { check: C.dest, required: true },
		},
	},
};

