// SPDX-License-Identifier: GPL-2.0-or-later
'use strict';
'require view';
'require rpc';
'require poll';
'require ui';
'require dom';
'require yunapbx.common as common';

var callGeneratedFiles = rpc.declare({
	object: 'yunapbx',
	method: 'generated_files',
	expect: { files: [] }
});

var callGeneratedFile = rpc.declare({
	object: 'yunapbx',
	method: 'generated_file',
	params: [ 'name' ]
});

var callRevert = rpc.declare({
	object: 'yunapbx',
	method: 'revert'
});

function row(label, value) {
	return E('tr', { 'class': 'tr' }, [
		E('td', { 'class': 'td left', 'width': '33%' }, label),
		E('td', { 'class': 'td left' }, value)
	]);
}

function formatKb(kb) {
	if (kb == null)
		return '-';
	return '%1024.2mB'.format(kb * 1024);
}

return view.extend({
	load: function() {
		return Promise.all([
			common.callStatus(),
			common.callLastApply(),
			callGeneratedFiles(),
			common.callLiveStatus().catch(function() { return null; })
		]);
	},

	renderLive: function(live) {
		if (!live || !live.running)
			return [];
		var phones = Object.values(live.phones || {}).filter(function(p) { return p.enabled; });
		var reg = phones.filter(function(p) { return p.registered; }).length;
		var trunks = Object.keys(live.trunks || {}).filter(function(n) { return live.trunks[n].enabled; }).map(function(n) {
			var t = live.trunks[n];
			var state = (t.mode == 'register') ? t.registration : (t.reachable || _('IP trunk'));
			return '%s: %s'.format(n, state);
		});
		return [
			row(_('Phones registered'), _('%d of %d').format(reg, phones.length)),
			row(_('Trunks'), trunks.length ? trunks.join(', ') : _('None'))
		];
	},

	renderStatus: function(st, live) {
		var ast = (st && st.asterisk) || {},
		    sto = (st && st.storage) || {},
		    net = (st && st.network) || {};

		var storage;
		if (!sto.path)
			storage = E('em', {}, _('Not configured - voicemail and call history are lost on reboot'));
		else if (!sto.available)
			storage = E('em', {}, _('%s is not available (not mounted?)').format(sto.path));
		else
			storage = _('%s - %s free of %s').format(sto.path, formatKb(sto.free_kb), formatKb(sto.total_kb));

		return E('table', { 'class': 'table' }, [
			row(_('Asterisk'), ast.running ? ast.version : E('strong', {}, _('Not running'))),
			row(_('Uptime'), ast.running ? common.formatDuration(ast.uptime) : '-'),
			row(_('Active calls'), ast.running ? String(ast.calls != null ? ast.calls : '-') : '-'),
			row(_('Active channels'), ast.running ? String(ast.channels != null ? ast.channels : '-') : '-')
		].concat(this.renderLive(live), [
			row(_('Storage'), storage),
			row(_('Local networks'), (net.local_nets && net.local_nets.length) ? net.local_nets.join(', ') : _('None detected')),
			row(_('WAN'), net.wan_private == null ? '-' :
				(net.wan_private ? _('Behind another NAT device (private address)') : _('Public address')))
		]));
	},

	renderLastApply: function(report) {
		if (!report || report.status == 'never')
			return E('p', {}, _('No configuration has been applied yet.'));

		var labels = {
			ok: _('Applied successfully'),
			unchanged: _('No changes'),
			error: _('Failed')
		};

		var rows = [
			row(_('Result'), labels[report.status] || report.status),
			row(_('Action'), report.action == 'revert' ? _('Revert') : _('Apply')),
			row(_('Time'), common.formatTime(report.time)),
			row(_('Changed files'), (report.changed && report.changed.length) ? report.changed.join(', ') : '-')
		];

		var issues = (report.errors || []).concat(report.warnings || []);
		if (issues.length)
			rows.push(row(_('Messages'), E('ul', {}, issues.map(function(e) {
				return E('li', {}, common.issueText(e));
			}))));

		return E('table', { 'class': 'table' }, rows);
	},

	handleShowFile: function(select) {
		var name = select.value;
		if (!name)
			return;

		return callGeneratedFile(name).then(function(res) {
			ui.showModal(name, [
				E('pre', { 'style': 'max-height:60vh;overflow:auto;white-space:pre' },
					res.content != null ? res.content : (res.error || _('Unable to read file'))),
				E('div', { 'class': 'right' }, [
					E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Close'))
				])
			]);
		});
	},

	handleRevert: function() {
		ui.showModal(_('Revert generated configuration'), [
			E('p', {}, _('This restores the previously generated Asterisk configuration and reloads Asterisk. The settings in LuCI are not changed, so the next save will generate the configuration again.')),
			E('div', { 'class': 'right' }, [
				E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Cancel')),
				' ',
				E('button', {
					'class': 'btn cbi-button-negative',
					'click': ui.createHandlerFn(this, function() {
						return callRevert().then(function(res) {
							ui.hideModal();
							if (res.status == 'error')
								ui.addNotification(null, E('p', {}, (res.errors || []).map(common.issueText).join('; ')), 'danger');
							else
								ui.addNotification(null, E('p', {}, _('The previous configuration has been restored.')), 'info');
							return window.location.reload();
						});
					})
				}, _('Revert'))
			])
		]);
	},

	render: function(data) {
		var status = data[0], report = data[1], files = data[2], live = data[3];

		var statusNode = E('div', {}, this.renderStatus(status, live));

		var select = E('select', { 'class': 'cbi-input-select' },
			files.map(function(f) { return E('option', { 'value': f }, f); }));

		poll.add(L.bind(function() {
			return Promise.all([
				common.callStatus(),
				common.callLiveStatus().catch(function() { return null; })
			]).then(L.bind(function(r) {
				dom.content(statusNode, this.renderStatus(r[0], r[1]));
			}, this));
		}, this), 5);

		return E('div', {}, [
			E('h2', {}, _('PBX Overview')),
			common.renderApplyBanner(report),

			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('Status')),
				statusNode
			]),

			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('Last configuration change')),
				this.renderLastApply(report)
			]),

			E('div', { 'class': 'cbi-section' }, [
				E('h3', {}, _('Generated configuration')),
				E('p', {}, _('Asterisk configuration files are generated from the settings in LuCI. They are shown here for troubleshooting and cannot be edited.')),
				files.length ? E('div', {}, [
					select, ' ',
					E('button', {
						'class': 'btn cbi-button-action',
						'click': ui.createHandlerFn(this, 'handleShowFile', select)
					}, _('Show')),
					' ',
					E('button', {
						'class': 'btn cbi-button-negative',
						'click': ui.createHandlerFn(this, 'handleRevert')
					}, _('Revert to previous'))
				]) : E('em', {}, _('No configuration has been generated yet.'))
			])
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
