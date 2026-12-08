// Shared helpers for unit tests (imported as 'lib' via -L tests/unit).
'use strict';

let count = 0, failures = 0;

export function ok(cond, name) {
	count++;
	if (!cond)
		failures++;
	print(`${cond ? 'ok' : 'not ok'} ${count} - ${name}\n`);
};

export function is(got, want, name) {
	let g = sprintf('%J', got), w = sprintf('%J', want);
	ok(g == w, name);
	if (g != w)
		print(`#   got:  ${g}\n#   want: ${w}\n`);
};

export function done() {
	print(`1..${count}\n`);
	exit(failures ? 1 : 0);
};

// Raw uci get_all() style config from [ name, type, opts ] triples.
// A name starting with '@' makes an anonymous section.
export function cfg(...sections) {
	let out = {}, i = 0;
	for (let s in sections) {
		let anon = substr(s[0], 0, 1) == '@';
		let name = anon ? sprintf('cfg%02x', i) : s[0];
		let sec = { '.name': name, '.type': s[1], '.index': i++, '.anonymous': anon };
		for (let k, v in (s[2] ?? {}))
			sec[k] = v;
		out[name] = sec;
	}
	return out;
};

export function has(list, section, option) {
	for (let e in list)
		if (e.section == section && e.option == option)
			return true;
	return false;
};
