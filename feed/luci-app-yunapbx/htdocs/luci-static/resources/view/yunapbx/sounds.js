// SPDX-License-Identifier: GPL-2.0-or-later
'use strict';
'require view';
'require form';
'require uci';
'require ui';
'require rpc';
'require yunapbx.common as common';

// Where LuCI uploads; the ACL allows writing this path only.
var UPLOAD = '/tmp/yunapbx-upload';

var callSoundImport = rpc.declare({
	object: 'yunapbx',
	method: 'sound_import',
	params: [ 'name', 'format' ]
});

var callSoundDelete = rpc.declare({
	object: 'yunapbx',
	method: 'sound_delete',
	params: [ 'name' ]
});

var callMohList = rpc.declare({
	object: 'yunapbx',
	method: 'moh_list'
});

var callMohImport = rpc.declare({
	object: 'yunapbx',
	method: 'moh_import',
	params: [ 'class', 'filename', 'format' ]
});

var callMohDelete = rpc.declare({
	object: 'yunapbx',
	method: 'moh_delete',
	params: [ 'class', 'file' ]
});

function extension(filename) {
	var m = /\.([A-Za-z0-9]+)$/.exec(filename || '');
	return m ? m[1].toLowerCase() : '';
}

function seconds(s) {
	return (s == null) ? '-' : (s >= 60 ? '%d:%02d'.format(Math.floor(s / 60), s % 60) : _('%d s').format(s));
}

// Run an rpc call that returns { error } on failure; reload on success.
function act(promise) {
	return promise.then(function(res) {
		if (res && res.error) {
			ui.addNotification(null, E('p', {}, res.error), 'error');
			return;
		}
		window.location.reload();
	}).catch(function(err) {
		ui.addNotification(null, E('p', {}, err.message), 'error');
	});
}

// Ask LuCI to upload a file, then call importFn(filename, format).
function upload(importFn) {
	return ui.uploadFile(UPLOAD).then(function(reply) {
		ui.showModal(_('Converting…'), [ E('p', { 'class': 'spinning' }, _('Converting the file for the phone system…')) ]);
		return importFn(reply.name, extension(reply.name)).finally(function() { ui.hideModal(); });
	}).catch(function(err) {
		// Cancelled uploads end here as well.
		if (!/cancelled/i.test(err.message))
			ui.addNotification(null, E('p', {}, err.message), 'error');
	});
}

function soundUpload(name) {
	var input = E('input', { 'type': 'text', 'class': 'cbi-input-text', 'value': name || '', 'placeholder': 'welcome', 'maxlength': 32 });
	var go = function() {
		var n = input.value.trim();
		if (!/^[a-z0-9_-]{1,32}$/.test(n)) {
			input.classList.add('cbi-input-invalid');
			return;
		}
		ui.hideModal();
		upload(function(filename, format) { return act(callSoundImport(n, format)); });
	};
	ui.showModal(_('Upload sound'), [
		E('p', {}, _('WAV, MP3, OGG or FLAC; it is converted for the phones. Uploading under an existing name replaces that sound.')),
		E('div', { 'class': 'cbi-value' }, [
			E('label', { 'class': 'cbi-value-title' }, _('Name')),
			E('div', { 'class': 'cbi-value-field' }, [ input,
				E('div', { 'class': 'cbi-value-description' }, _('Lower-case letters, digits, _ and - only. This is what menus refer to.')) ])
		]),
		E('div', { 'class': 'right' }, [
			E('button', { 'class': 'btn', 'click': ui.hideModal }, _('Cancel')), ' ',
			E('button', { 'class': 'btn cbi-button-action', 'click': go }, _('Choose file…'))
		])
	]);
	input.focus();
}

function soundsTable(res) {
	var rows = (res.sounds || []).map(function(x) {
		return E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td' }, [ E('strong', {}, x.name), x.missing ? E('em', {}, ' ' + _('(not uploaded yet)')) : '' ]),
			E('td', { 'class': 'td' }, x.missing ? '-' : seconds(x.seconds)),
			E('td', { 'class': 'td' }, (x.used_by || []).join(', ') || '-'),
			E('td', { 'class': 'td cbi-section-actions' }, E('div', {}, [
				x.missing ? '' : E('button', { 'class': 'btn', 'click': ui.createHandlerFn(this, function() {
					return common.playMedia('sound', x.name);
				}) }, _('Play')),
				' ',
				E('button', { 'class': 'btn cbi-button-action', 'click': function() { soundUpload(x.name); } },
					x.missing ? _('Upload') : _('Replace')),
				' ',
				x.missing ? '' : E('button', {
					'class': 'btn cbi-button-remove',
					'disabled': (x.used_by || []).length ? true : null,
					'title': (x.used_by || []).length ? _('Used by %s').format(x.used_by.join(', ')) : null,
					'click': ui.createHandlerFn(this, function() {
						if (confirm(_('Delete the sound "%s"?').format(x.name)))
							return act(callSoundDelete(x.name));
					})
				}, _('Delete'))
			]))
		]);
	});
	return E('table', { 'class': 'table' }, [
		E('tr', { 'class': 'tr table-titles' }, [
			E('th', { 'class': 'th' }, _('Sound')),
			E('th', { 'class': 'th' }, _('Length')),
			E('th', { 'class': 'th' }, _('Used by')),
			E('th', { 'class': 'th' })
		])
	].concat(rows.length ? rows : [
		E('tr', { 'class': 'tr placeholder' }, E('td', { 'class': 'td', 'colspan': 4 }, E('em', {}, _('No sounds yet.'))))
	]));
}

function mohTables(res) {
	return (res.classes || []).map(function(c) {
		var rows = (c.files || []).map(function(f) {
			return E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td' }, f.name),
				E('td', { 'class': 'td' }, seconds(f.seconds)),
				E('td', { 'class': 'td cbi-section-actions' }, E('div', {}, [ E('button', {
					'class': 'btn',
					'click': ui.createHandlerFn(this, function() { return common.playMedia('moh', c.name + '/' + f.name); })
				}, _('Play')), ' ', E('button', {
					'class': 'btn cbi-button-remove',
					'click': ui.createHandlerFn(this, function() {
						if (confirm(_('Delete "%s"?').format(f.name)))
							return act(callMohDelete(c.name, f.name));
					})
				}, _('Delete')) ]))
			]);
		});
		return E('div', { 'class': 'cbi-section' }, [
			E('h4', {}, c.title == c.name ? c.name : '%s (%s)'.format(c.title, c.name)),
			E('table', { 'class': 'table' }, rows.length ? rows : [
				E('tr', { 'class': 'tr placeholder' }, E('td', { 'class': 'td' },
					E('em', {}, c.name == 'default' ? _('No files: callers on hold hear silence.') : _('No files yet.'))))
			]),
			E('div', { 'class': 'cbi-section-create' }, E('button', {
				'class': 'btn cbi-button-add',
				'click': function() {
					upload(function(filename, format) { return act(callMohImport(c.name, filename, format)); });
				}
			}, _('Add music…')))
		]);
	});
}

return view.extend({
	load: function() {
		return Promise.all([
			common.callLastApply(),
			uci.load('yunapbx'),
			common.callSounds(),
			callMohList()
		]);
	},

	render: function(data) {
		var report = data[0], sounds = data[2] || {}, moh = data[3] || {};
		var m, s, o;

		// Music on hold classes are configuration; their files are not.
		m = new form.Map('yunapbx', null);
		s = m.section(form.GridSection, 'moh', _('Music on hold classes'),
			_('The class "default" always exists. Others can be chosen per ring group. Save the class before adding music to it.'));
		s.addremove = true;
		s.anonymous = false;
		s.nodescriptions = true;
		s.addbtntitle = _('Add class');

		o = s.option(form.Value, 'name', _('Title'));
		o.validate = common.validators.label;

		o = s.option(form.Flag, 'random', _('Shuffle'));

		var storageNote = (sounds.error || moh.error)
			? E('div', { 'class': 'alert-message warning' }, sounds.error || moh.error)
			: E('p', {}, _('Stored in %s.').format(E('code', {}, (sounds.dir || '').replace(/\/sounds$/, '')).outerHTML));

		return m.render().then(function(mapNode) {
			return E('div', {}, [
				common.renderApplyBanner(report),
				E('h2', {}, _('Sounds & music on hold')),
				storageNote,

				E('div', { 'class': 'cbi-section' }, [
					E('h3', {}, _('Sounds')),
					E('p', { 'class': 'cbi-section-descr' },
						_('Played by IVR menus. Upload a file, or record one from a phone allowed to record: dial <code>*55</code> and a number, e.g. <code>*551</code> records the sound "1".')),
					soundsTable(sounds),
					E('div', { 'class': 'cbi-section-create' }, E('button', {
						'class': 'btn cbi-button-add',
						'disabled': sounds.error ? true : null,
						'click': function() { soundUpload(''); }
					}, _('Upload sound…')))
				]),

				E('div', { 'class': 'cbi-section' }, [
					E('h3', {}, _('Music on hold'))
				].concat(moh.error ? [] : mohTables(moh))),

				mapNode
			]);
		});
	}
});
