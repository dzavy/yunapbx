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

		m = new form.Map('yunapbx', _('Timeframes'),
			_('Times used by time switches and caller rules, in 24-hour format and the timezone from the settings. Examples: <code>mon-fri 09:00-17:30</code>, <code>sat</code>, <code>* 22:00-06:00</code>, <code>12-25</code> (every year), <code>2026-12-24..2027-01-02</code>.'));

		s = m.section(form.GridSection, 'timeframe');
		s.addremove = true;
		s.anonymous = true;  // section names are generated from the display name
		s.nodescriptions = true;
		s.addbtntitle = _('Add timeframe');
		s.handleAdd = function(ev) {
			var sid = uci.add('yunapbx', 'timeframe', common.nameFromLabel('office_hours', 'timeframe'));
			uci.set('yunapbx', sid, 'name', _('Office hours'));
			uci.set('yunapbx', sid, 'interval', [ 'mon-fri 09:00-17:00' ]);
			return this.map.save(null, true).then(L.bind(function() {
				return this.renderMoreOptionsModal(sid);
			}, this));
		};

		o = s.option(form.Value, 'name', _('Name'));
		o.validate = V.label;

		o = s.option(form.DynamicList, 'interval', _('Times'), _('The timeframe matches when any of these matches…'));
		o.rmempty = false;
		o.validate = V.interval;

		o = s.option(form.DynamicList, 'exclude', _('Except'), _('…and none of these, e.g. holidays.'));
		o.validate = V.interval;

		return m.render().then(function(node) {
			return E('div', {}, [ common.renderApplyBanner(report), node ]);
		});
	}
});
