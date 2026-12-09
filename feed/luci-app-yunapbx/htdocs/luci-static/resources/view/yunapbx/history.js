// SPDX-License-Identifier: GPL-2.0-or-later
'use strict';
'require view';
'require ui';
'require dom';
'require yunapbx.common as common';

var PAGE = 50;
var DIRECTIONS = { '': _('All'), 'in': _('Incoming'), 'out': _('Outgoing'), 'int': _('Internal') };

function csvCell(v) {
	v = String(v == null ? '' : v);
	return /[",\n]/.test(v) ? '"' + v.replace(/"/g, '""') + '"' : v;
}

return view.extend({
	handleSaveApply: null,
	handleSave: null,
	handleReset: null,

	offset: 0,
	search: '',
	direction: '',
	result: { total: 0, rows: [] },

	load: function() {
		return this.fetch();
	},

	fetch: function() {
		return common.callCallHistory(PAGE, this.offset, this.search, this.direction).then(L.bind(function(r) {
			this.result = r || { total: 0, rows: [] };
			return this.result;
		}, this));
	},

	update: function() {
		return this.fetch().then(L.bind(function() {
			dom.content(document.getElementById('yunapbx-history'), this.renderTable());
		}, this));
	},

	renderTable: function() {
		var r = this.result, rows = r.rows || [];
		var table = E('table', { 'class': 'table' }, [
			E('tr', { 'class': 'tr table-titles' }, [
				E('th', { 'class': 'th' }, _('Time')),
				E('th', { 'class': 'th' }, _('Direction')),
				E('th', { 'class': 'th' }, _('From')),
				E('th', { 'class': 'th' }, _('To')),
				E('th', { 'class': 'th' }, _('Trunk')),
				E('th', { 'class': 'th' }, _('Result')),
				E('th', { 'class': 'th' }, _('Duration')),
				E('th', { 'class': 'th' })
			])
		]);

		rows.forEach(L.bind(function(c) {
			var to = (c.yuna_dir == 'in' && c.yuna_did) ? c.yuna_did : c.dst;
			// Came in on one trunk and went out on another: forwarded.
			var fwd = c.yuna_in_trunk && c.yuna_trunk && c.yuna_in_trunk != c.yuna_trunk;
			table.appendChild(E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, c.start),
				E('td', { 'class': 'td' }, fwd ? _('Forwarded') : (DIRECTIONS[c.yuna_dir] || c.yuna_dir)),
				E('td', { 'class': 'td', 'title': c.clid }, c.src),
				E('td', { 'class': 'td' }, to),
				E('td', { 'class': 'td' }, fwd ? '%s → %s'.format(c.yuna_in_trunk, c.yuna_trunk) : (c.yuna_trunk || c.yuna_in_trunk || '-')),
				E('td', { 'class': 'td' }, c.disposition),
				E('td', { 'class': 'td' }, c.billsec ? '%d:%02d'.format(Math.floor(c.billsec / 60), c.billsec % 60) : '-'),
				E('td', { 'class': 'td' }, c.recording ? E('button', {
					'class': 'btn cbi-button-action',
					'title': _('Play the recording'),
					'click': ui.createHandlerFn(this, function() {
						return common.playMedia('recording', c.yuna_rec, _('Call from %s to %s, %s').format(c.src, to, c.start));
					})
				}, _('Play')) : '')
			]));
		}, this));

		if (!rows.length)
			table.appendChild(E('tr', { 'class': 'tr placeholder' }, E('td', { 'class': 'td' }, E('em', {}, _('No calls')))));

		var last = Math.min(this.offset + PAGE, r.total);
		return E('div', {}, [
			table,
			E('div', { 'class': 'cbi-page-actions' }, [
				E('span', {}, r.total ? _('%d–%d of %d').format(this.offset + 1, last, r.total) + ' ' : ''),
				E('button', {
					'class': 'btn', 'disabled': this.offset == 0 ? '' : null,
					'click': ui.createHandlerFn(this, function() { this.offset = Math.max(0, this.offset - PAGE); return this.update(); })
				}, _('Newer')),
				' ',
				E('button', {
					'class': 'btn', 'disabled': last >= r.total ? '' : null,
					'click': ui.createHandlerFn(this, function() { this.offset += PAGE; return this.update(); })
				}, _('Older'))
			])
		]);
	},

	exportCsv: function() {
		// Fetch everything matching the current filter, newest first.
		var all = [];
		var step = L.bind(function(offset) {
			return common.callCallHistory(1000, offset, this.search, this.direction).then(L.bind(function(r) {
				all = all.concat(r.rows || []);
				return (offset + 1000 < r.total) ? step(offset + 1000) : all;
			}, this));
		}, this);
		return step(0).then(function(rows) {
			var cols = [ 'start', 'answer', 'end', 'yuna_dir', 'src', 'clid', 'dst', 'yuna_did', 'yuna_in_trunk', 'yuna_trunk', 'disposition', 'duration', 'billsec', 'yuna_rec' ];
			var lines = [ cols.join(',') ].concat(rows.map(function(c) {
				return cols.map(function(k) { return csvCell(c[k]); }).join(',');
			}));
			var a = E('a', {
				'href': URL.createObjectURL(new Blob([ lines.join('\n') + '\n' ], { type: 'text/csv' })),
				'download': 'call-history.csv'
			});
			document.body.appendChild(a);
			a.click();
			a.remove();
		});
	},

	render: function() {
		var search = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'placeholder': _('Number, name, trunk…') });
		var dir = E('select', { 'class': 'cbi-input-select' }, Object.keys(DIRECTIONS).map(function(k) {
			return E('option', { 'value': k }, DIRECTIONS[k]);
		}));
		var apply = ui.createHandlerFn(this, function() {
			this.search = search.value;
			this.direction = dir.value;
			this.offset = 0;
			return this.update();
		});
		search.addEventListener('keydown', function(ev) { if (ev.key == 'Enter') apply(ev); });

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, _('Call history')),
			E('div', { 'class': 'cbi-map-descr' }, _('One line per call leg. Kept on the storage device when one is configured.')),
			E('div', { 'class': 'cbi-section' }, [
				E('div', { 'style': 'display:flex;gap:.5em;flex-wrap:wrap;margin-bottom:1em' }, [
					search, dir,
					E('button', { 'class': 'btn cbi-button-action', 'click': apply }, _('Filter')),
					E('button', { 'class': 'btn', 'click': ui.createHandlerFn(this, 'exportCsv') }, _('Export CSV'))
				]),
				E('div', { 'id': 'yunapbx-history' }, this.renderTable())
			])
		]);
	}
});
