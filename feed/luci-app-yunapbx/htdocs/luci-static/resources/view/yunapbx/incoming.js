// SPDX-License-Identifier: GPL-2.0-or-later
'use strict';
'require view';
'require form';
'require uci';
'require yunapbx.common as common';

var V = common.validators;

return view.extend({
	load: function() {
		return Promise.all([ common.callLastApply(), uci.load('yunapbx') ]);
	},

	render: function(data) {
		var report = data[0];
		var m, s, o;

		m = new form.Map('yunapbx', _('Incoming calls'),
			_('Calls from a trunk first pass the caller rules, then are routed by the dialled number (DID). Calls to numbers without a DID go to the trunk\'s destination.'));

		// --- Caller rules -------------------------------------------------------
		s = m.section(form.GridSection, 'caller_rule', _('Caller rules'),
			_('Checked from top to bottom; the first matching rule applies.'));
		s.addremove = true;
		s.anonymous = true;
		s.sortable = true;
		s.nodescriptions = true;

		o = s.option(form.Value, 'match', _('Caller number'));
		o.rmempty = false;
		o.validate = V.dialstr;

		o = s.option(form.Flag, 'exact', _('Exact'), _('Otherwise the number only has to start with it.'));

		o = common.refOption(s, null, form.ListValue, 'timeframe', _('Only during'), 'timeframe');
		o.value('', _('always'));
		o.optional = true;

		o = common.showLabels(s.option(form.ListValue, 'action', _('Action')));
		o.value('block', _('Reject'));
		o.value('dest', _('Send to'));

		o = s.option(form.ListValue, 'block', _('Reject with'));
		o.value('busy', _('Busy'));
		o.value('congestion', _('Congestion'));
		o.value('hangup', _('Hang up'));
		o.depends('action', 'block');
		o.modalonly = true;

		o = common.destOption(s, null, 'dest', _('Destination'));
		o.depends('action', 'dest');

		// --- DIDs ----------------------------------------------------------------
		s = m.section(form.GridSection, 'did', _('Dialled numbers (DIDs)'),
			_('A single number goes to a destination. A range maps to extensions: remove digits from the front and add the offset, e.g. 442071234200–299 with 9 digits removed rings extensions 200–299.'));
		s.addremove = true;
		s.anonymous = true;
		s.nodescriptions = true;

		o = s.option(form.Value, 'did', _('Number'), _('As the provider sends it, without +.'));
		o.rmempty = false;
		o.validate = V.dialstr;

		o = s.option(form.Value, 'did_end', _('Range end'), _('Leave empty for a single number.'));
		o.validate = V.dialstr;

		o = common.refOption(s, null, form.ListValue, 'trunk', _('Trunk'), 'trunk');
		o.value('', _('any'));
		o.optional = true;

		o = common.destOption(s, null, 'dest', _('Destination'));
		o.depends('did_end', '');

		o = s.option(form.Value, 'strip', _('Remove digits'));
		o.datatype = 'range(0,32)';
		o.placeholder = '0';
		o.modalonly = true;

		o = s.option(form.Value, 'add', _('Offset'));
		o.datatype = 'uinteger';
		o.placeholder = '0';
		o.modalonly = true;

		// --- Time switches ------------------------------------------------------------
		s = m.section(form.GridSection, 'timeswitch', _('Time switches'),
			_('Send calls to one destination inside a <a href="%s">timeframe</a> and to another outside it. Use them as destination "Time switch".')
				.format(L.url('admin/services/yunapbx/timeframes')));
		s.addremove = true;
		s.anonymous = true;  // section names are generated from the display name
		s.nodescriptions = true;
		s.addbtntitle = _('Add time switch');
		s.handleAdd = function(ev) {
			var sid = uci.add('yunapbx', 'timeswitch', common.nameFromLabel('switch', 'timeswitch'));
			uci.set('yunapbx', sid, 'name', _('Day/night'));
			return this.map.save(null, true).then(L.bind(function() {
				return this.renderMoreOptionsModal(sid);
			}, this));
		};

		o = s.option(form.Value, 'name', _('Name'));
		o.validate = V.label;

		o = common.refOption(s, null, form.ListValue, 'timeframe', _('Timeframe'), 'timeframe');
		o.rmempty = false;

		o = common.destOption(s, null, 'dest_in', _('Inside'));
		o.rmempty = false;

		o = common.destOption(s, null, 'dest_out', _('Outside'));
		o.rmempty = false;

		return m.render().then(function(node) {
			return E('div', {}, [ common.renderApplyBanner(report), node ]);
		});
	}
});
