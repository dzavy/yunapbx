// SPDX-License-Identifier: GPL-2.0-or-later
//
// Server-side validation of /etc/config/yunapbx.
//
// Every value that ends up in a generated Asterisk file passes through here.
// UCI can be edited outside LuCI, so client-side checks are never trusted.
// Values that could inject Asterisk configuration are REJECTED, not escaped.
//
// This module checks each option against the schema (schema.uc) and builds
// the typed model; semantic.uc then checks relations between sections.
'use strict';

import { has_control_chars } from 'yunapbx.checks';
import { SCHEMA } from 'yunapbx.schema';
import { semantic_checks } from 'yunapbx.semantic';

function convert(spec, v) {
	if (v == null)
		return null;
	switch (spec.type) {
	case 'int':  return int(v);
	case 'bool': return v == '1';
	default:     return v;
	}
}

function default_value(spec) {
	if (spec.list)
		return (type(spec.default) == 'array') ? [ ...spec.default ] : [];
	return convert(spec, spec.default);
}

function default_section(schema) {
	let out = {};
	for (let name, spec in schema.options)
		out[name] = default_value(spec);
	return out;
}

function is_empty(v) {
	return v == null || v === '' || (type(v) == 'array' && !length(v));
}

// Validate the raw output of uci get_all('yunapbx') (or null for no config).
//
// Returns { model, errors: [...], warnings: [...] }; errors and warnings are
// { section, option, message } objects. 'model' is only meaningful when there
// are no errors. In the model, singleton types are objects and collection
// types are arrays (in config order) of objects that carry '.name'.
//
// env.modules: the optional packages installed, e.g. { recording: true }
// (apply.uc detects them); kept in the model as model.modules.
export function validate(raw, env) {
	let errors = [], warnings = [];
	let err  = (section, option, message) => push(errors,   { section: section, option: option, message: message });
	let warn = (section, option, message) => push(warnings, { section: section, option: option, message: message });

	let model = { modules: { ...(env?.modules ?? {}) } };
	for (let stype, schema in SCHEMA)
		model[stype] = schema.singleton ? default_section(schema) : [];

	raw = raw ?? {};
	let sections = map(keys(raw), (k) => raw[k]);
	sections = sort(sections, (a, b) => a['.index'] - b['.index']);

	for (let s in sections) {
		let name = s['.name'], stype = s['.type'];
		let schema = SCHEMA[stype];

		if (!schema) {
			warn(name, null, `unknown section type '${stype}' ignored`);
			continue;
		}
		if (schema.singleton && name != stype) {
			err(name, null, `section of type '${stype}' must be named '${stype}'`);
			continue;
		}
		if (schema.named && s['.anonymous']) {
			err(name, null, `sections of type '${stype}' must be named`);
			continue;
		}
		if (!s['.anonymous'] && !match(name, /^[a-z0-9_]{1,24}$/)) {
			err(name, null, 'section name may only contain a-z, 0-9 and _ (max. 24 characters)');
			continue;
		}

		let out = schema.singleton ? model[stype] : default_section(schema);
		let bad = {};

		for (let opt in keys(s)) {
			if (substr(opt, 0, 1) == '.')
				continue;
			let spec = schema.options[opt];
			if (!spec) {
				warn(name, opt, 'unknown option ignored');
				continue;
			}

			let value = s[opt];
			let items;
			if (type(value) == 'array') {
				if (!spec.list) {
					err(name, opt, 'must be a single value, not a list');
					bad[opt] = true;
					continue;
				}
				items = value;
			}
			else {
				items = [ value ];
			}

			for (let v in items) {
				let msg = null;
				if (type(v) != 'string')
					msg = 'must be a string';
				else if (has_control_chars(v, spec.multiline))
					msg = 'must not contain control characters';
				else if (v != '')
					msg = spec.check(v);
				if (msg) {
					err(name, opt, msg);
					bad[opt] = true;
					break;
				}
			}
			if (bad[opt])
				continue;

			if (spec.list)
				out[opt] = map(filter(items, (v) => v != ''), (v) => convert(spec, v));
			else if (value == '')
				out[opt] = default_value(spec);
			else
				out[opt] = convert(spec, value);
		}

		for (let opt, spec in schema.options)
			if (spec.required && !bad[opt] && is_empty(out[opt]))
				err(name, opt, 'is required');

		if (!schema.singleton) {
			out['.name'] = name;
			out['.anonymous'] = !!s['.anonymous'];
			push(model[stype], out);
		}
	}

	if (!length(errors))
		semantic_checks(model, err, warn);

	return { model: model, errors: errors, warnings: warnings };
};
