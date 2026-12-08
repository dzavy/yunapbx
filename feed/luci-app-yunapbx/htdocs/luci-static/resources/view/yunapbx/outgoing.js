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

		m = new form.Map('yunapbx', _('Outgoing calls'));

		// --- Routes --------------------------------------------------------------
		s = m.section(form.GridSection, 'route', _('Routes'),
			_('A dialled number is matched against the routes from top to bottom; the first match is used. Each phone lists the routes it may use. Internal numbers need no route.'));
		s.addremove = true;
		s.anonymous = true;  // section names are generated from the display name
		s.sortable = true;
		s.nodescriptions = true;
		s.addbtntitle = _('Add route');
		s.handleAdd = function(ev) {
			var sid = uci.add('yunapbx', 'route', common.nameFromLabel('route', 'route'));
			uci.set('yunapbx', sid, 'name', _('New route'));
			return this.map.save(null, true).then(L.bind(function() {
				return this.renderMoreOptionsModal(sid);
			}, this));
		};

		o = s.option(form.Value, 'name', _('Name'));
		o.rmempty = false;
		o.validate = V.label;

		o = s.option(form.Value, 'prefix', _('Starts with'), _('e.g. 0 for national, 00 for international. May be empty.'));
		o.validate = V.dialprefix;

		o = s.option(form.Value, 'min_len', _('Digits after it, min.'));
		o.datatype = 'range(0,20)';
		o.rmempty = false;

		o = s.option(form.Value, 'max_len', _('max.'));
		o.datatype = 'range(0,20)';
		o.rmempty = false;

		o = s.option(form.Value, 'strip', _('Remove digits'), _('Removed from the front before dialling out.'));
		o.datatype = 'range(0,20)';
		o.placeholder = '0';
		o.modalonly = true;

		o = s.option(form.Value, 'prepend', _('Add in front'));
		o.validate = V.dialstr;
		o.modalonly = true;

		o = common.refOption(s, null, form.DynamicList, 'trunk', _('Trunks'), 'trunk',
			_('Tried in this order; the next one only when a trunk is unavailable.'));
		o.rmempty = false;

		o = s.option(form.Value, 'cid_number', _('Caller ID'), _('Overrides the phone\'s caller ID.'));
		o.validate = V.dialstr;
		o.modalonly = true;

		o = s.option(form.Value, 'pin', _('PIN'), _('Callers must enter this PIN before the call goes out.'));
		o.validate = V.pin;
		o.password = true;
		o.modalonly = true;

		// --- Emergency -------------------------------------------------------------
		s = m.section(form.TableSection, 'emergency', _('Emergency numbers'),
			_('Always reachable from every phone, without PIN, through the preferred trunk and then any other.'));
		s.addremove = true;
		s.anonymous = true;

		o = s.option(form.Value, 'number', _('Number'));
		o.rmempty = false;
		o.validate = V.dialstr;

		o = common.refOption(s, null, form.ListValue, 'trunk', _('Preferred trunk'), 'trunk');
		o.value('', _('any'));
		o.optional = true;

		// --- Caller ID map ----------------------------------------------------------
		s = m.section(form.TableSection, 'cid_map', _('Caller ID by extension'),
			_('Outgoing caller ID for a range of extensions: prefix followed by extension plus offset. E.g. prefix 4420712345, offset 0: extension 201 calls out as 4420712345201.'));
		s.addremove = true;
		s.anonymous = true;

		o = s.option(form.Value, 'first', _('First extension'));
		o.validate = V.extension;
		o.rmempty = false;

		o = s.option(form.Value, 'last', _('Last extension'));
		o.validate = V.extension;
		o.rmempty = false;

		o = s.option(form.Value, 'prefix', _('Prefix'));
		o.validate = V.dialprefix;

		o = s.option(form.Value, 'add', _('Offset'));
		o.datatype = 'uinteger';
		o.placeholder = '0';

		return m.render().then(function(node) {
			return E('div', {}, [ common.renderApplyBanner(report), node ]);
		});
	}
});
