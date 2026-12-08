// SPDX-License-Identifier: GPL-2.0-or-later
'use strict';
'require baseclass';
'require rpc';

var callLastApply = rpc.declare({
	object: 'yunapbx',
	method: 'last_apply'
});

var callStatus = rpc.declare({
	object: 'yunapbx',
	method: 'status'
});

function issueText(e) {
	var where = [ e.section, e.option ].filter(function(x) { return x != null; }).join('.');
	return where ? '%s: %s'.format(where, e.message) : e.message;
}

return baseclass.extend({
	callLastApply: callLastApply,
	callStatus: callStatus,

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
