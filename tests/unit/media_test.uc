// Sounds and music on hold management (media.uc) with a fake sox.
'use strict';

import * as fs from 'fs';
import * as media from 'yunapbx.media';
import { ok, is, done } from 'lib';

let tmp = `/tmp/yunapbx-media-${time()}`;
let root = `${tmp}/root`;
let conf = `${tmp}/config`;
system(`mkdir -p '${root}/etc/yunapbx' '${root}/mnt' '${conf}' '${root}/prompts/en/digits' '${root}/prompts/de' '${root}/prompts/letters'`);

// Fake sox: "sox -t <type> <in> ... <out>"; fails on input "bad", else
// writes one second of 8 kHz 16 bit audio (44 + 16000 bytes).
let sox = `${tmp}/sox`;
fs.writefile(sox, '#!/bin/sh\nin=$3; for a; do out=$a; done\n' +
	'grep -q bad "$in" && { echo "sox FAIL formats: no handler" >&2; exit 2; }\n' +
	'head -c 16044 /dev/zero > "$out"\n');
fs.chmod(sox, 493);

let upload = `${tmp}/upload`;
let o = { confdir: conf, savedir: `${tmp}/save`, root: root, upload: upload, sox: sox,
	asterisk: `${tmp}/no-asterisk`, prompts: '/prompts', owner: null };

function config(text) {
	fs.writefile(`${conf}/yunapbx`, text);
}
function up(data) {
	fs.writefile(upload, data);
}

config("config settings 'settings'\n\nconfig moh 'jazz'\n\toption name 'Jazz'\n\n" +
	"config ivr 'main'\n\toption name 'Main'\n\toption sound_invalid 'oops'\n\n" +
	"config ivr_action\n\toption ivr 'main'\n\toption type 'play'\n\toption sound 'welcome'\n");

// --- sounds ----------------------------------------------------------------
is(media.sounds(o).sounds, [
	{ name: 'oops', formats: [], used_by: [ 'ivr:main' ], missing: true },
	{ name: 'welcome', formats: [], used_by: [ 'ivr:main' ], missing: true },
], 'referenced sounds listed as missing');

up('RIFF');
ok(media.sound_import(o, '../x', 'wav').error, 'bad name refused');
ok(!fs.access(upload), 'upload removed after a refusal');

up('RIFF');
ok(index(media.sound_import(o, 'welcome', 'exe').error, 'Unsupported') == 0, 'unknown type refused');

ok(media.sound_import(o, 'welcome', 'wav').error == 'No uploaded file', 'no upload');

up('bad data');
let r = media.sound_import(o, 'welcome', 'mp3');
ok(index(r.error, 'Conversion failed: sox FAIL') == 0, 'sox error reported');
is(fs.lsdir(`${root}/etc/yunapbx/sounds`), [], 'failed conversion leaves nothing behind');

fs.writefile(`${root}/etc/yunapbx/sounds/welcome.gsm`, 'old');
up('ID3 good');
is(media.sound_import(o, 'welcome', 'MP3'), { name: 'welcome', seconds: 1 }, 'sound imported');
is(sort(fs.lsdir(`${root}/etc/yunapbx/sounds`)), [ 'welcome.wav', 'welcome.wav16' ], '8 and 16 kHz files, older format removed');
ok(!fs.access(upload), 'upload removed after import');

let s = media.sounds(o).sounds;
is(map(s, (x) => [ x.name, x.formats, !!x.missing ]), [ [ 'welcome', [ 'wav', 'wav16' ], false ], [ 'oops', [], true ] ], 'sound listing');
is(s[0].seconds, 1, 'duration from the file size');

r = media.sound_delete(o, 'welcome');
is(r.used_by, [ 'ivr:main' ], 'sound in use is not deleted');
ok(fs.access(`${root}/etc/yunapbx/sounds/welcome.wav`), 'file still there');

up('good');
media.sound_import(o, 'spare', 'wav');
is(media.sound_delete(o, 'spare'), { deleted: 'spare' }, 'unused sound deleted');
ok(!fs.access(`${root}/etc/yunapbx/sounds/spare.wav16`), 'all formats removed');
ok(media.sound_delete(o, 'spare').error, 'deleting twice fails');

// --- storage ---------------------------------------------------------------------
config("config settings 'settings'\n\toption storage '/mnt/usb'\n");
ok(index(media.sounds(o).error, 'not available') > 0, 'storage not mounted reported');
up('good');
ok(index(media.sound_import(o, 'x', 'wav').error, 'not available') > 0, 'no import while storage is missing');
fs.mkdir(`${root}/mnt/usb`);
up('good');
media.sound_import(o, 'x', 'wav');
ok(fs.access(`${root}/mnt/usb/sounds/x.wav`), 'sounds go to storage');

// --- music on hold ------------------------------------------------------------------
config("config settings 'settings'\n\nconfig moh 'jazz'\n\toption name 'Jazz'\n");
is(map(media.moh_list(o).classes, (c) => [ c.name, c.title, c.files ]),
	[ [ 'default', 'default', [] ], [ 'jazz', 'Jazz', [] ] ], 'classes listed');

up('good');
ok(media.moh_import(o, 'rock', 'a.mp3', 'mp3').error, 'unknown class refused');
up('good');
is(media.moh_import(o, 'jazz', 'My Song (live).MP3', 'mp3'), { class: 'jazz', name: 'my_song_live.wav' }, 'file name made safe');
up('good');
is(media.moh_import(o, 'default', '...', 'wav').class, 'default', 'default class without a section');
let jazz = media.moh_list(o).classes[1].files;
is(jazz, [ { name: 'my_song_live.wav', size: 16044, seconds: 1 } ], 'class files listed');

ok(media.moh_delete(o, 'jazz', '../../sounds/x.wav').error, 'path in file name refused');
is(media.moh_delete(o, 'jazz', 'my_song_live.wav'), { deleted: 'my_song_live.wav' }, 'file deleted');
ok(media.moh_delete(o, 'jazz', 'my_song_live.wav').error, 'missing file');

// --- system prompts --------------------------------------------------------------------
for (let f in [ 'en/vm-intro.gsm', 'en/vm-intro.ulaw', 'en/digits/1.gsm', 'de/hallo.gsm', 'en/READ ME.txt', 'beep.gsm', 'letters/a.gsm' ])
	fs.writefile(`${root}/prompts/${f}`, '');
is(media.system_sounds(o), { language: 'en', sounds: [ 'beep', 'digits/1', 'letters/a', 'vm-intro' ] }, 'system prompts, with the shared directory');
config("config settings 'settings'\n\toption sound_language 'de'\n");
is(media.system_sounds(o).sounds, [ 'beep', 'hallo', 'letters/a' ], 'prompts of the configured language');

system(`rm -rf '${tmp}'`);
done();
