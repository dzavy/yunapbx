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

import { check, uint, oneof, re } from 'yunapbx.checks';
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
			// SIP over TLS when set; certificate and key are files already
			// on the router (tls.uc).
			sip_tls_port:     { check: C.port, type: 'int' },
			tls_cert:         { check: C.path },
			tls_key:          { check: C.path },
			rtp_start:        { check: C.rtp_port, type: 'int', default: '10000' },
			rtp_end:          { check: C.rtp_port, type: 'int', default: '10200' },
			// Only needed when the router itself is behind another NAT.
			external_address: { check: C.host },
		},
	},

	// Call recording (yunapbx-recording, spec 2): files are kept in
	// <storage>/recordings/YYYY/MM/DD and deleted after keep_days (0 = never).
	recording: {
		singleton: true,
		options: {
			keep_days: { check: uint(0, 3650), type: 'int', default: '90' },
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
			// May record sounds with *55<n>.
			allow_record:  { check: C.bool, type: 'bool', default: '0' },
			// Call recording (yunapbx-recording): calls to the phone (in),
			// from it (out) or both; '0' or empty = off.
			record:        { check: oneof('0', 'in', 'out', 'both') },
			transport:     { check: oneof('udp', 'tls'), default: 'udp' },
			// Encrypted audio (SRTP, keys in the SDP: needs TLS).
			srtp:          { check: C.bool, type: 'bool', default: '0' },
		},
	},

	trunk: {
		named: true,
		options: {
			enabled:        { check: C.bool, type: 'bool', default: '1' },
			name:           { check: C.label, required: true },
			// dongle: a GSM USB modem (yunapbx-dongle), found by its IMEI.
			mode:           { check: oneof('register', 'ip', 'dongle'), default: 'register' },
			// Required for register and ip (semantic.uc).
			host:           { check: C.host },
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
			// Simultaneous calls (both directions) the trunk carries; a full
			// trunk is skipped for outgoing calls. Unset: no limit.
			max_calls:      { check: uint(1, 999), type: 'int' },
			cid_normalize:  { check: C.bool, type: 'bool', default: '1' },
			transport:      { check: oneof('udp', 'tls'), default: 'udp' },
			srtp:           { check: C.bool, type: 'bool', default: '0' },
			inbound:        { check: oneof('did', 'dest'), default: 'did' },
			inbound_dest:   { check: C.dest },
			// mode dongle
			imei:           { check: re(/^[0-9]{15}$/, 'must be 15 digits') },
			rxgain:         { check: re(/^-?([0-9]|1[0-9]|20)$/, 'must be between -20 and 20'), type: 'int', default: '0' },
			txgain:         { check: re(/^-?([0-9]|1[0-9]|20)$/, 'must be between -20 and 20'), type: 'int', default: '0' },
			// Received SMS are e-mailed here.
			sms_email:      { check: C.email, list: true },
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

	// Asterisk Queue() with static members (spec 3.9).
	ringgroup: {
		named: true,
		options: {
			number:            { check: C.extension, required: true },
			name:              { check: C.label, required: true },
			strategy:          { check: oneof('ringall', 'rrmemory', 'leastrecent', 'fewestcalls', 'random', 'linear'), default: 'ringall' },
			member:            { check: C.ref, list: true, required: true },
			member_timeout:    { check: uint(5, 300), type: 'int', default: '20' },
			// Seconds before giving up; 0 = no limit.
			timeout:           { check: uint(0, 3600), type: 'int', default: '60' },
			// Music on hold class while waiting; empty = ringing.
			moh:               { check: C.ref },
			announce_position: { check: C.bool, type: 'bool', default: '0' },
			dest_timeout:      { check: C.dest },
			dest_empty:        { check: C.dest },
		},
	},

	// ConfBridge room (spec 3.11).
	conference: {
		named: true,
		options: {
			number:                { check: C.extension, required: true },
			name:                  { check: C.label, required: true },
			pin:                   { check: C.pin },
			admin_pin:             { check: C.pin },
			max_members:           { check: uint(2, 100), type: 'int', default: '20' },
			moh_when_alone:        { check: C.bool, type: 'bool', default: '1' },
			announce_join:         { check: C.bool, type: 'bool', default: '0' },
			wait_for_admin:        { check: C.bool, type: 'bool', default: '0' },
			end_when_admin_leaves: { check: C.bool, type: 'bool', default: '0' },
			admin_only_talk:       { check: C.bool, type: 'bool', default: '0' },
		},
	},

	// IVR menu (spec 3.10); its actions and options are ivr_action and
	// ivr_option sections referring to it, in config order.
	ivr: {
		named: true,
		options: {
			number:        { check: C.extension },
			name:          { check: C.label, required: true },
			dial_ext:      { check: C.bool, type: 'bool', default: '0' },
			timeout:       { check: uint(1, 60), type: 'int', default: '5' },
			retries:       { check: uint(1, 10), type: 'int', default: '3' },
			sound_invalid: { check: C.sound },
			dest_timeout:  { check: C.dest },
			dest_fail:     { check: C.dest },
		},
	},

	// Which options apply depends on the type (IVR_ACTIONS in semantic.uc).
	ivr_action: {
		options: {
			ivr:           { check: C.ref, required: true },
			type:          { check: oneof('play', 'wait', 'say_digits', 'say_number', 'set_var', 'set_cid', 'read_digits', 'if', 'if_time', 'pin', 'goto', 'hangup'), required: true },
			sound:         { check: C.sound },
			interruptible: { check: C.bool, type: 'bool', default: '1' },
			seconds:       { check: uint(1, 60), type: 'int' },
			value:         { check: C.ivr_value },
			name:          { check: C.varname },
			var:           { check: C.varname },
			part:          { check: oneof('name', 'number') },
			mode:          { check: oneof('set', 'prepend', 'append'), default: 'set' },
			max:           { check: uint(1, 20), type: 'int', default: '1' },
			beep:          { check: C.bool, type: 'bool', default: '0' },
			op:            { check: oneof('=', '!=', '<', '>'), default: '=' },
			timeframe:     { check: C.ref },
			pin:           { check: C.pin },
			dest:          { check: C.dest },
			dest_fail:     { check: C.dest },
			cause:         { check: oneof('normal', 'busy', 'congestion'), default: 'normal' },
		},
	},

	ivr_option: {
		options: {
			ivr:  { check: C.ref, required: true },
			key:  { check: C.dtmf_key, required: true },
			dest: { check: C.dest, required: true },
		},
	},

	// Music on hold class; files are in <media>/moh/<name> (spec 3.13).
	// "default" always exists, with or without a section.
	moh: {
		named: true,
		options: {
			name:   { check: C.label },
			random: { check: C.bool, type: 'bool', default: '0' },
		},
	},

	// Call parking (res_parking): calls transferred to "number" are parked
	// in the slots first..last and can be picked up by dialling the slot.
	parking: {
		singleton: true,
		options: {
			enabled: { check: C.bool, type: 'bool', default: '0' },
			number:  { check: C.extension, default: '70' },
			first:   { check: C.extension, default: '71' },
			last:    { check: C.extension, default: '78' },
			timeout: { check: uint(10, 3600), type: 'int', default: '45' },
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

