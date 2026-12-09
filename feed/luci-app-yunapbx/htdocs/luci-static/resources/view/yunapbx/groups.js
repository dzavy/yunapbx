// SPDX-License-Identifier: GPL-2.0-or-later
'use strict';
'require view';
'require form';
'require uci';
'require yunapbx.common as common';

var V = common.validators;

// Grid section of named sections whose name is derived from the label.
function namedGrid(m, stype, title, description, addTitle, defaults) {
	var s = m.section(form.GridSection, stype, title, description);
	s.addremove = true;
	s.anonymous = true;  // section names are generated from the display name
	s.nodescriptions = true;
	s.addbtntitle = addTitle;
	s.handleAdd = function(ev) {
		var sid = uci.add('yunapbx', stype, common.nameFromLabel(defaults.name, stype));
		for (var k in defaults)
			uci.set('yunapbx', sid, k, defaults[k]);
		return this.map.save(null, true).then(L.bind(function() {
			return this.renderMoreOptionsModal(sid);
		}, this));
	};
	return s;
}

return view.extend({
	load: function() {
		return Promise.all([ common.callLastApply(), uci.load('yunapbx') ]);
	},

	render: function(data) {
		var report = data[0];
		var m, s, o;

		m = new form.Map('yunapbx', _('Groups & conferences'));

		// --- Ring groups ---------------------------------------------------------
		s = namedGrid(m, 'ringgroup', _('Ring groups'),
			_('Calls to a ring group\'s number ring its member phones. Use them as destination "Ring group".'),
			_('Add ring group'), { name: _('Sales') });

		s.tab('general', _('General'));
		s.tab('overflow', _('When nobody answers'));

		o = s.taboption('general', form.Value, 'number', _('Number'));
		o.rmempty = false;
		o.validate = V.extension;

		o = s.taboption('general', form.Value, 'name', _('Name'));
		o.rmempty = false;
		o.validate = V.label;

		o = common.refOption(s, 'general', form.MultiValue, 'member', _('Members'), 'phone');
		o.rmempty = false;
		o.textvalue = function(section_id) {
			var v = L.toArray(this.cfgvalue(section_id));
			return v.length ? v.join(', ') : '-';
		};

		o = common.showLabels(s.taboption('general', form.ListValue, 'strategy', _('Ring')));
		o.value('ringall', _('all at once'));
		o.value('linear', _('in order'));
		o.value('rrmemory', _('round robin'));
		o.value('leastrecent', _('least recently called first'));
		o.value('fewestcalls', _('fewest calls first'));
		o.value('random', _('at random'));

		o = s.taboption('general', form.Value, 'member_timeout', _('Ring each phone for'), _('Seconds, before trying the next phone (not when ringing all at once).'));
		o.datatype = 'range(5,300)';
		o.placeholder = '20';
		o.modalonly = true;

		o = common.refOption(s, 'general', form.ListValue, 'moh', _('Caller hears'), 'moh');
		o.value('', _('ringing'));
		if (!uci.get('yunapbx', 'default'))
			o.value('default', _('Music on hold: %s').format('default'));
		o.optional = true;
		o.modalonly = true;

		o = s.taboption('general', form.Flag, 'announce_position', _('Announce position'), _('Tell waiting callers their place in the queue.'));
		o.modalonly = true;

		o = s.taboption('overflow', form.Value, 'timeout', _('Give up after'), _('Seconds; 0 waits for ever.'));
		o.datatype = 'range(0,3600)';
		o.placeholder = '60';
		o.modalonly = true;

		o = common.destOption(s, 'overflow', 'dest_timeout', _('Then go to'), _('Leave empty to hang up.'));
		o.modalonly = true;

		o = common.destOption(s, 'overflow', 'dest_empty', _('If no member can take calls'),
			_('All members unregistered, busy or on do-not-disturb. Leave empty to use the destination above.'));
		o.modalonly = true;

		// --- Conferences -----------------------------------------------------------
		s = namedGrid(m, 'conference', _('Conferences'),
			_('Conference rooms callers join by dialling the room number. Use them as destination "Conference".'),
			_('Add conference'), { name: _('Meeting room') });

		o = s.option(form.Value, 'number', _('Number'));
		o.rmempty = false;
		o.validate = V.extension;

		o = s.option(form.Value, 'name', _('Name'));
		o.rmempty = false;
		o.validate = V.label;

		o = s.option(form.Value, 'pin', _('PIN'), _('Leave empty for an open room.'));
		o.validate = V.pin;
		o.password = true;
		o.textvalue = function(section_id) {
			return this.cfgvalue(section_id) ? _('yes') : _('no');
		};

		o = s.option(form.Value, 'admin_pin', _('Admin PIN'), _('Callers entering this PIN join as administrator.'));
		o.validate = V.pin;
		o.password = true;
		o.modalonly = true;

		o = s.option(form.Value, 'max_members', _('Max. participants'));
		o.datatype = 'range(2,100)';
		o.placeholder = '20';

		o = s.option(form.Flag, 'moh_when_alone', _('Music while alone'));
		o.default = '1';
		o.modalonly = true;

		o = s.option(form.Flag, 'announce_join', _('Announce participants'), _('Callers record their name, which is played when they join and leave.'));
		o.modalonly = true;

		o = s.option(form.Flag, 'wait_for_admin', _('Wait for an administrator'), _('Participants hear music until an administrator joins.'));
		o.depends({ admin_pin: '', '!reverse': true });
		o.modalonly = true;

		o = s.option(form.Flag, 'end_when_admin_leaves', _('End when the administrator leaves'));
		o.depends({ admin_pin: '', '!reverse': true });
		o.modalonly = true;

		o = s.option(form.Flag, 'admin_only_talk', _('Only administrators talk'), _('Other participants are muted.'));
		o.depends({ admin_pin: '', '!reverse': true });
		o.modalonly = true;

		// --- Parking -------------------------------------------------------------------
		// The package's default configuration has this section.
		s = m.section(form.NamedSection, 'parking', 'parking', _('Call parking'),
			_('Transfer a call to the parking number to park it; the caller hears music and the slot number is announced. Dial the slot number from any phone to pick the call up.'));
		s.addremove = !uci.get('yunapbx', 'parking');

		o = s.option(form.Flag, 'enabled', _('Enabled'));

		o = s.option(form.Value, 'number', _('Parking number'));
		o.validate = V.extension;
		o.placeholder = '70';
		o.depends('enabled', '1');

		o = s.option(form.Value, 'first', _('First slot'));
		o.validate = V.extension;
		o.placeholder = '71';
		o.depends('enabled', '1');

		o = s.option(form.Value, 'last', _('Last slot'));
		o.validate = V.extension;
		o.placeholder = '78';
		o.depends('enabled', '1');

		o = s.option(form.Value, 'timeout', _('Ring back after'), _('Seconds; then the call rings the phone that parked it.'));
		o.datatype = 'range(10,3600)';
		o.placeholder = '45';
		o.depends('enabled', '1');

		return m.render().then(function(node) {
			return E('div', {}, [ common.renderApplyBanner(report), node ]);
		});
	}
});
