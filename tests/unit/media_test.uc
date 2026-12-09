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

// --- playback copies -------------------------------------------------------------------
config("config settings 'settings'\n\toption storage '/mnt/usb'\n\nconfig moh 'jazz'\n");
let rec = `${root}/mnt/usb/recordings/2026/12/09`;
system(`mkdir -p '${rec}' '${root}/mnt/usb/sounds' '${root}/mnt/usb/moh/jazz'`);
fs.writefile(`${rec}/101500-201-202-1765.1.wav`, 'RIFF recording');
fs.writefile(`${root}/mnt/usb/sounds/hello.wav`, 'RIFF hello');
fs.writefile(`${root}/mnt/usb/moh/jazz/song.wav`, 'RIFF song');
fs.writefile(`${tmp}/secret`, 'root:secret');
fs.symlink(`${tmp}/secret`, `${rec}/101600-201-202-1766.1.wav`);
fs.symlink(`${tmp}/secret`, `${root}/mnt/usb/sounds/evil.wav`);

let dl = `${root}${media.DOWNLOAD_DIR}`;
is(media.fetch(o, 'recording', '2026/12/09/101500-201-202-1765.1.wav'), { path: `${media.DOWNLOAD_DIR}/recording.wav`, size: 14 }, 'recording copied for playback');
is(fs.readfile(`${dl}/recording.wav`), 'RIFF recording', 'copy has the content');
is(media.fetch(o, 'sound', 'hello').path, `${media.DOWNLOAD_DIR}/sound.wav`, 'sound copied');
is(fs.lsdir(dl), [ 'sound.wav' ], 'one file at a time');
is(media.fetch(o, 'moh', 'jazz/song.wav').path, `${media.DOWNLOAD_DIR}/moh.wav`, 'music on hold file copied');
is(media.fetch(o, 'recording', '2026/12/09/101600-201-202-1766.1.wav'), { error: 'No such file' }, 'symbolic link out of the folder refused');
is(media.fetch(o, 'sound', 'evil'), { error: 'No such file' }, 'symbolic link in sounds refused');
ok(media.fetch(o, 'recording', '2026/12/09/../../../../../secret.wav').error, 'path traversal refused');
ok(media.fetch(o, 'recording', '/etc/shadow').error, 'absolute path refused');
ok(media.fetch(o, 'moh', 'rock/song.wav').error, 'unknown class refused');
ok(media.fetch(o, 'moh', 'jazz/../../sounds/hello.wav').error, 'path in moh name refused');
ok(media.fetch(o, 'voicemail', 'x').error, 'unknown kind refused');
is(media.existing_recordings(o, [ '2026/12/09/101500-201-202-1765.1.wav', '2026/12/09/nope.wav', '../x' ]),
	{ '2026/12/09/101500-201-202-1765.1.wav': true }, 'existing recordings');

// --- recording cleanup -------------------------------------------------------------------
let now = time();
system(`mkdir -p '${root}/mnt/usb/recordings/2025/01/02'`);
fs.writefile(`${root}/mnt/usb/recordings/2025/01/02/old.wav`, 'x');
system(`touch -d @${now - 100 * 86400} '${root}/mnt/usb/recordings/2025/01/02/old.wav'`);
is(media.cleanup({ ...o, now: now }), { deleted: 1, keep_days: 90 }, 'old recording deleted (default 90 days)');
ok(!fs.access(`${root}/mnt/usb/recordings/2025`), 'empty folders removed');
ok(fs.access(`${rec}/101500-201-202-1765.1.wav`), 'recent recording kept');
config("config settings 'settings'\n\toption storage '/mnt/usb'\n\nconfig recording 'recording'\n\toption keep_days '0'\n");
is(media.cleanup({ ...o, now: now + 1000 * 86400 }), { deleted: 0 }, 'keep_days 0 keeps everything');
config("config settings 'settings'\n\toption storage '/mnt/usb'\n\nconfig recording 'recording'\n\toption keep_days '1'\n");
is(media.cleanup({ ...o, now: now + 2 * 86400 }).deleted, 2, 'keep_days honoured (links count as files)');
config("config settings 'settings'\n");
ok(media.cleanup(o).error, 'no storage: nothing to clean');

system(`rm -rf '${tmp}'`);
done();
