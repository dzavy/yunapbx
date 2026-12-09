// SPDX-License-Identifier: GPL-2.0-or-later
'use strict';
'require view';
'require form';
'require uci';
'require yunapbx.common as common';

var V = common.validators;

var ACTION_TYPES = [
	[ 'play',        _('Play a sound') ],
	[ 'wait',        _('Wait for a key') ],
	[ 'read_digits', _('Read digits into a variable') ],
	[ 'say_digits',  _('Say digits') ],
	[ 'say_number',  _('Say a number') ],
	[ 'set_var',     _('Set a variable') ],
	[ 'set_cid',     _('Change the caller ID') ],
	[ 'if',          _('If a variable…, go to') ],
	[ 'if_time',     _('If inside a timeframe, go to') ],
	[ 'pin',         _('Ask for a PIN') ],
	[ 'goto',        _('Go to') ],
	[ 'hangup',      _('Hang up') ]
];

function menuUrl(name) {
	return L.url('admin/services/yunapbx/ivr') + (name ? '?menu=' + encodeURIComponent(name) : '');
}

// One-line description of an action for the grid.
function describe(sid) {
	var g = function(k) { return uci.get('yunapbx', sid, k) || ''; };
	switch (g('type')) {
	case 'play':        return g('sound') + (g('interruptible') == '0' ? ' ' + _('(no keys)') : '');
	case 'wait':        return _('%s s').format(g('seconds'));
	case 'read_digits': return '%s ← %s'.format(g('var'), _('up to %s digits').format(g('max') || '1'));
	case 'say_digits':
	case 'say_number':  return g('value');
	case 'set_var':     return '%s = %s'.format(g('name'), g('value'));
	case 'set_cid':     return '%s %s %s'.format(g('part') == 'name' ? _('name') : _('number'), g('mode') || 'set', g('value'));
	case 'if':          return '%s %s %s → %s'.format(g('var'), g('op') || '=', g('value'), g('dest'));
	case 'if_time':     return '%s → %s'.format(g('timeframe'), g('dest'));
	case 'pin':         return g('dest_fail') ? _('wrong: %s').format(g('dest_fail')) : '';
	case 'goto':        return g('dest');
	case 'hangup':      return g('cause') || 'normal';
	}
	return '';
}

// Grid of the selected menu's ivr_action or ivr_option sections.
function childGrid(m, stype, menu, title, description, defaults) {
	var s = m.section(form.GridSection, stype, title, description);
	s.addremove = true;
	s.anonymous = true;
	s.nodescriptions = true;
	s.filter = function(section_id) {
		return uci.get('yunapbx', section_id, 'ivr') == menu;
	};
	s.handleAdd = function(ev) {
		var sid = uci.add('yunapbx', stype);
		uci.set('yunapbx', sid, 'ivr', menu);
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
		return Promise.all([
			common.callLastApply(),
			uci.load('yunapbx'),
			common.callSounds().catch(function() { return {}; }),
			common.callSystemSounds().catch(function() { return []; })
		]);
	},

	render: function(data) {
		var report = data[0], sounds = data[2], prompts = data[3];
		var menu = new URLSearchParams(window.location.search).get('menu');
		var m, s, o;

		if (menu && uci.get('yunapbx', menu, '.type') != 'ivr')
			menu = null;

		m = new form.Map('yunapbx', _('IVR menus'),
			_('A menu runs its steps from top to bottom, then waits for a key. Keys go to their destinations; a wrong or missing key repeats the menu. Use menus as destination "IVR".'));

		// --- Menus ------------------------------------------------------------------
		s = m.section(form.GridSection, 'ivr', _('Menus'));
		s.addremove = true;
		s.anonymous = true;  // section names are generated from the display name
		s.nodescriptions = true;
		s.addbtntitle = _('Add menu');
		s.handleAdd = function(ev) {
			var sid = uci.add('yunapbx', 'ivr', common.nameFromLabel('main', 'ivr'));
			uci.set('yunapbx', sid, 'name', _('Main menu'));
			return this.map.save(null, true).then(L.bind(function() {
				return this.renderMoreOptionsModal(sid);
			}, this));
		};
		// Removing a menu removes its steps and keys.
		s.handleRemove = function(section_id, ev) {
			[ 'ivr_action', 'ivr_option' ].forEach(function(t) {
				uci.sections('yunapbx', t, function(x) {
					if (x.ivr == section_id)
						uci.remove('yunapbx', x['.name']);
				});
			});
			return form.GridSection.prototype.handleRemove.apply(this, [ section_id, ev ]);
		};
		s.renderRowActions = function(section_id) {
			var tdEl = form.GridSection.prototype.renderRowActions.apply(this, [ section_id ]);
			tdEl.lastChild.insertBefore(E('button', {
				'class': 'cbi-button cbi-button-action',
				'title': _('Edit the steps and keys of this menu'),
				'click': function(ev) {
					ev.preventDefault();
					window.location.href = menuUrl(section_id);
				}
			}, _('Steps')), tdEl.lastChild.firstChild);
			return tdEl;
		};

		s.tab('general', _('General'));
		s.tab('fail', _('Wrong or no key'));

		o = s.taboption('general', form.Value, 'name', _('Name'));
		o.rmempty = false;
		o.validate = V.label;

		o = s.taboption('general', form.Value, 'number', _('Number'), _('Optional: dial this to reach the menu from a phone.'));
		o.validate = V.extension;

		o = s.taboption('general', form.Flag, 'dial_ext', _('Callers may dial extensions'), _('Any internal number can be dialled while the menu waits.'));

		o = s.taboption('general', form.Value, 'timeout', _('Wait for a key'), _('Seconds.'));
		o.datatype = 'range(1,60)';
		o.placeholder = '5';
		o.modalonly = true;

		o = s.taboption('fail', form.Value, 'retries', _('Attempts'), _('How often the menu is repeated after a wrong or no key.'));
		o.datatype = 'range(1,10)';
		o.placeholder = '3';
		o.modalonly = true;

		o = common.soundOption(s, 'fail', 'sound_invalid', _('Wrong key sound'), sounds, prompts);
		o.modalonly = true;

		o = common.destOption(s, 'fail', 'dest_timeout', _('After the last attempt without a key'), _('Leave empty to hang up.'));
		o.modalonly = true;

		o = common.destOption(s, 'fail', 'dest_fail', _('After the last wrong key'), _('Leave empty to use the destination above.'));
		o.modalonly = true;

		if (!menu) {
			return m.render().then(function(node) {
				return E('div', {}, [ common.renderApplyBanner(report), node,
					E('p', {}, E('em', {}, _('Choose "Steps" on a menu to edit what it plays and which keys it accepts.'))) ]);
			});
		}

		var title = uci.get('yunapbx', menu, 'name') || menu;

		// --- Steps --------------------------------------------------------------------
		s = childGrid(m, 'ivr_action', menu, _('Steps of "%s"').format(title),
			_('Run from top to bottom; drag to reorder.'), { type: 'play' });
		s.sortable = true;
		s.addbtntitle = _('Add step');

		o = common.showLabels(s.option(form.ListValue, 'type', _('Step')));
		ACTION_TYPES.forEach(function(t) { o.value(t[0], t[1]); });

		o = s.option(form.DummyValue, '_summary', _('Details'));
		o.modalonly = false;
		o.textvalue = function(section_id) { return describe(section_id); };

		o = common.soundOption(s, null, 'sound', _('Sound'), sounds, prompts);
		o.depends('type', 'play');
		o.modalonly = true;

		o = s.option(form.Flag, 'interruptible', _('Keys interrupt'), _('A key pressed during the sound is taken as the menu choice.'));
		o.default = '1';
		o.depends('type', 'play');
		o.modalonly = true;

		o = s.option(form.Value, 'seconds', _('Seconds'));
		o.datatype = 'range(1,60)';
		o.depends('type', 'wait');
		o.modalonly = true;

		o = s.option(form.Value, 'var', _('Variable'));
		o.validate = V.varname;
		o.depends('type', 'read_digits');
		o.depends('type', 'if');
		o.modalonly = true;

		o = s.option(form.Value, 'max', _('Max. digits'));
		o.datatype = 'range(1,20)';
		o.placeholder = '1';
		o.depends('type', 'read_digits');
		o.modalonly = true;

		o = s.option(form.Flag, 'beep', _('Beep first'));
		o.depends('type', 'read_digits');
		o.modalonly = true;

		o = s.option(form.Value, 'name', _('Variable'));
		o.validate = V.varname;
		o.depends('type', 'set_var');
		o.modalonly = true;

		o = s.option(form.ListValue, 'part', _('Part'));
		o.value('number', _('Number'));
		o.value('name', _('Name'));
		o.depends('type', 'set_cid');
		o.modalonly = true;

		o = s.option(form.ListValue, 'mode', _('How'));
		o.value('set', _('replace'));
		o.value('prepend', _('add in front'));
		o.value('append', _('add at the end'));
		o.depends('type', 'set_cid');
		o.modalonly = true;

		o = s.option(form.ListValue, 'op', _('Comparison'));
		[ '=', '!=', '<', '>' ].forEach(function(x) { o.value(x); });
		o.depends('type', 'if');
		o.modalonly = true;

		o = s.option(form.Value, 'value', _('Value'), _('Text, or <code>${NAME}</code> for a variable.'));
		o.validate = V.ivrValue;
		[ 'say_digits', 'say_number', 'set_var', 'set_cid', 'if' ].forEach(function(t) { o.depends('type', t); });
		o.modalonly = true;

		o = common.refOption(s, null, form.ListValue, 'timeframe', _('Timeframe'), 'timeframe');
		o.depends('type', 'if_time');
		o.modalonly = true;

		o = s.option(form.Value, 'pin', _('PIN'));
		o.validate = V.pin;
		o.password = true;
		o.depends('type', 'pin');
		o.modalonly = true;

		o = common.destOption(s, null, 'dest', _('Go to'));
		[ 'if', 'if_time', 'goto' ].forEach(function(t) { o.depends('type', t); });
		o.modalonly = true;

		o = common.destOption(s, null, 'dest_fail', _('After three wrong PINs'), _('Leave empty to hang up.'));
		o.depends('type', 'pin');
		o.modalonly = true;

		o = s.option(form.ListValue, 'cause', _('Signal'));
		o.value('normal', _('normal hang-up'));
		o.value('busy', _('busy'));
		o.value('congestion', _('congestion'));
		o.depends('type', 'hangup');
		o.modalonly = true;

		// --- Keys -----------------------------------------------------------------------
		s = childGrid(m, 'ivr_option', menu, _('Keys of "%s"').format(title),
			_('What happens when the caller presses a key while the menu plays or waits.'), {});
		s.addbtntitle = _('Add key');

		o = s.option(form.ListValue, 'key', _('Key'));
		[ '1', '2', '3', '4', '5', '6', '7', '8', '9', '0', '*', '#' ].forEach(function(k) { o.value(k); });
		o.rmempty = false;

		o = common.destOption(s, null, 'dest', _('Destination'));
		o.rmempty = false;

		return m.render().then(function(node) {
			return E('div', {}, [
				common.renderApplyBanner(report),
				E('p', {}, E('a', { 'href': menuUrl(null) }, '← ' + _('All menus'))),
				node
			]);
		});
	}
});
