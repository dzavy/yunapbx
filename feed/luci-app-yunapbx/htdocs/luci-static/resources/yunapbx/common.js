// SPDX-License-Identifier: GPL-2.0-or-later
'use strict';
'require baseclass';
'require rpc';
'require uci';
'require form';
'require fs';
'require ui';

var callLastApply = rpc.declare({
	object: 'yunapbx',
	method: 'last_apply'
});

var callStatus = rpc.declare({
	object: 'yunapbx',
	method: 'status'
});

var callLiveStatus = rpc.declare({
	object: 'yunapbx',
	method: 'live_status'
});

var callGenSecret = rpc.declare({
	object: 'yunapbx',
	method: 'gen_secret',
	params: [ 'kind' ],
	expect: { value: '' }
});

var callClearFeature = rpc.declare({
	object: 'yunapbx',
	method: 'clear_feature',
	params: [ 'number', 'key' ]
});

var callCallHistory = rpc.declare({
	object: 'yunapbx',
	method: 'call_history',
	params: [ 'limit', 'offset', 'search', 'direction' ]
});

var callMediaFetch = rpc.declare({
	object: 'yunapbx',
	method: 'media_fetch',
	params: [ 'kind', 'name' ]
});

// Play a sound, music on hold file ("<class>/<file>") or call recording
// ("YYYY/MM/DD/<file>.wav") in a dialog, with a download link.
function playMedia(kind, name, title) {
	return callMediaFetch(kind, name).then(function(res) {
		if (res.error)
			throw new Error(res.error);
		return fs.read_direct(res.path, 'blob');
	}).then(function(blob) {
		var url = URL.createObjectURL(new Blob([ blob ], { type: 'audio/wav' }));
		var file = name.replace(/^.*\//, '');
		ui.showModal(title || file, [
			E('audio', { 'controls': '', 'autoplay': '', 'src': url, 'style': 'width:100%' }),
			E('div', { 'class': 'right' }, [
				E('a', { 'class': 'btn', 'href': url, 'download': /\.wav$/.test(file) ? file : file + '.wav' }, _('Download')), ' ',
				E('button', { 'class': 'btn', 'click': function() {
					ui.hideModal();
					URL.revokeObjectURL(url);
				} }, _('Close'))
			])
		]);
	}).catch(function(err) {
		ui.addNotification(null, E('p', {}, err.message), 'error');
	});
}

var callSounds = rpc.declare({
	object: 'yunapbx',
	method: 'sounds'
});

var callSystemSounds = rpc.declare({
	object: 'yunapbx',
	method: 'system_sounds',
	expect: { sounds: [] }
});

// Client-side checks mirror yunapbx/checks.uc, which stays authoritative.
function re(regex, msg) {
	return function(section_id, value) {
		if (value == null || value === '')
			return true;
		var values = Array.isArray(value) ? value : [ value ];
		for (var i = 0; i < values.length; i++)
			if (values[i] !== '' && !regex.test(values[i]))
				return msg;
		return true;
	};
}

var validators = {
	re: re,
	label: re(/^([A-Za-z0-9 ._'-]|[^\x00-\x7f]){1,64}$/, _('Letters, digits, spaces and . _ \' - only')),
	extension: re(/^[0-9]{2,6}$/, _('Expecting 2 to 6 digits')),
	secret: re(/^[A-Za-z0-9._~+-]{12,64}$/, _('Expecting 12 to 64 letters, digits or . _ ~ + -')),
	password: re(/^[!#-&(-:<-\[\]-~]{1,128}$/, _('Printable characters without spaces, quotes, ; or \\')),
	pin: re(/^[0-9]{4,12}$/, _('Expecting 4 to 12 digits')),
	dialstr: re(/^[0-9*#+]{1,32}$/, _('Digits, *, # and + only')),
	dialprefix: re(/^[0-9*#+]{0,16}$/, _('Digits, *, # and + only')),
	username: re(/^[A-Za-z0-9._@+-]{1,64}$/, _('Letters, digits and . _ @ + - only')),
	email: re(/^[A-Za-z0-9._%+-]{1,64}@[A-Za-z0-9.-]{1,253}$/, _('Expecting an e-mail address')),
	sectionName: re(/^[a-z0-9_]{1,24}$/, _('Lower-case letters, digits and _ only (max. 24)')),
	sound: re(/^([a-z0-9_-]{1,32}|system:[a-z0-9_-]{1,32}(\/[a-z0-9_-]{1,32})?)$/, _('A sound name (a-z, 0-9, _ -) or system:<prompt>')),
	varname: re(/^[A-Za-z][A-Za-z0-9_]{0,23}$/, _('Letters, digits and _, starting with a letter (max. 24)')),
	ivrValue: re(/^(\$\{[A-Za-z][A-Za-z0-9_]{0,23}\}|[A-Za-z0-9 _.+*#-]{1,64})$/, _('${NAME} or up to 64 letters, digits, spaces or _ . + * # -')),
	interval: re(/^((\*|[a-z]{3}(-[a-z]{3})?)( [0-9]{2}:[0-9]{2}-[0-9]{2}:[0-9]{2})?|([0-9]{4}-)?[0-9]{2}-[0-9]{2}(\.\.([0-9]{4}-)?[0-9]{2}-[0-9]{2})?)$/,
		_('e.g. "mon-fri 09:00-17:00", "sat", "12-25" or "2026-12-24..2027-01-02"'))
};

function sectionLabel(s, fallbackOpt) {
	return '%s (%s)'.format(s.name || s['.name'], fallbackOpt ? s[fallbackOpt] : s['.name']);
}

// Add a destination option (spec 3.2) to a form section. Offers every
// phone, mailbox, time switch and hangup kind; "external:<number>" can be
// typed in. uci must be loaded (form.Map does that).
// tab: tab name, or null for sections without tabs.
function addOption(s, tab, cls, name, title, description) {
	return tab ? s.taboption(tab, cls, name, title, description) : s.option(cls, name, title, description);
}

// Show an option's choice label instead of its raw value in grids.
function showLabels(o) {
	o.textvalue = function(section_id) {
		var v = this.cfgvalue(section_id);
		var i = this.keylist ? this.keylist.indexOf(v) : -1;
		return (i >= 0) ? this.vallist[i] : (v || '-');
	};
	return o;
}

function destOption(s, tab, name, title, description) {
	var o = addOption(s, tab, form.Value, name, title,
		description || _('Where the call goes. Type <code>external:&lt;number&gt;</code> to send it out through the outgoing routes.'));

	uci.sections('yunapbx', 'phone', function(ph) {
		o.value('phone:' + ph['.name'], _('Phone: %s').format(sectionLabel(ph, 'number')));
	});
	uci.sections('yunapbx', 'phone', function(ph) {
		if (ph.voicemail == '0')
			return;
		o.value('voicemail:' + ph['.name'], _('Voicemail: %s').format(sectionLabel(ph, 'number')));
		o.value('voicemail:' + ph['.name'] + ':busy', _('Voicemail (busy greeting): %s').format(sectionLabel(ph, 'number')));
	});
	uci.sections('yunapbx', 'ringgroup', function(x) {
		o.value('ringgroup:' + x['.name'], _('Ring group: %s').format(sectionLabel(x, 'number')));
	});
	uci.sections('yunapbx', 'ivr', function(x) {
		o.value('ivr:' + x['.name'], _('IVR: %s').format(x.name || x['.name']));
	});
	uci.sections('yunapbx', 'conference', function(x) {
		o.value('conference:' + x['.name'], _('Conference: %s').format(sectionLabel(x, 'number')));
	});
	uci.sections('yunapbx', 'timeswitch', function(ts) {
		o.value('timeswitch:' + ts['.name'], _('Time switch: %s').format(ts.name || ts['.name']));
	});
	o.value('hangup:busy', _('Hang up: busy'));
	o.value('hangup:congestion', _('Hang up: congestion'));
	o.value('hangup:hangup', _('Hang up'));

	o.validate = re(/^(phone|voicemail|timeswitch|ringgroup|ivr|conference|hangup|external):[A-Za-z0-9_*#+]+(:busy|:unavail)?$/,
		_('Choose a destination or enter external:<number>'));
	return showLabels(o);
}

// Sound picker (spec 4.2): uploaded sounds first, then Asterisk's own
// prompts as system:<name>. sounds: result of callSounds(); prompts: of
// callSystemSounds().
function soundOption(s, tab, name, title, sounds, prompts, description) {
	var o = addOption(s, tab, form.Value, name, title,
		description || _('Upload sounds on the <a href="%s">Sounds</a> page.').format(L.url('admin/services/yunapbx/sounds')));
	((sounds && sounds.sounds) || []).forEach(function(x) {
		o.value(x.name, x.missing ? _('%s (not uploaded yet)').format(x.name) : x.name);
	});
	(prompts || []).forEach(function(p) {
		o.value('system:' + p, _('Asterisk: %s').format(p));
	});
	o.validate = validators.sound;
	return o;
}

// Multi-value option listing the named sections of a type.
function refOption(s, tab, cls, name, title, stype, description) {
	var o = addOption(s, tab, cls, name, title, description);
	uci.sections('yunapbx', stype, function(x) {
		o.value(x['.name'], x.name || x['.name']);
	});
	return o;
}

function issueText(e) {
	var where = [ e.section, e.option ].filter(function(x) { return x != null; }).join('.');
	return where ? '%s: %s'.format(where, e.message) : e.message;
}

return baseclass.extend({
	callLastApply: callLastApply,
	callStatus: callStatus,
	callLiveStatus: callLiveStatus,
	callGenSecret: callGenSecret,
	callClearFeature: callClearFeature,
	callCallHistory: callCallHistory,
	callSounds: callSounds,
	callSystemSounds: callSystemSounds,
	soundOption: soundOption,
	playMedia: playMedia,
	validators: validators,
	destOption: destOption,
	showLabels: showLabels,
	refOption: refOption,

	// Section names are referenced by other sections; derive one from the
	// display name when a section is added.
	nameFromLabel: function(label, stype) {
		var base = String(label || stype).toLowerCase().replace(/[^a-z0-9]+/g, '_').replace(/^_+|_+$/g, '').substring(0, 20) || stype;
		var name = base, i = 1;
		while (uci.get('yunapbx', name))
			name = base + '_' + (i++);
		return name;
	},

	formatTime: function(epoch) {
		return epoch ? new Date(epoch * 1000).toLocaleString() : '-';
	},

	formatDuration: function(secs) {
		if (secs == null)
			return '-';
		var d = Math.floor(secs / 86400),
		    h = Math.floor(secs / 3600) % 24,
		    m = Math.floor(secs / 60) % 60;
		return d ? '%dd %dh %dm'.format(d, h, m) : '%dh %dm'.format(h, m);
	},

	issueText: issueText,

	// Banner shown on every YunaPBX page when the last apply failed.
	renderApplyBanner: function(report) {
		if (!report || report.status != 'error')
			return E('div');

		return E('div', { 'class': 'alert-message warning' }, [
			E('h4', {}, _('The last PBX configuration change was not applied')),
			E('p', {}, _('Asterisk is still running with the previous configuration. Fix the problems below and save again.')),
			E('ul', {}, (report.errors || []).map(function(e) {
				return E('li', {}, issueText(e));
			}))
		]);
	}
});
