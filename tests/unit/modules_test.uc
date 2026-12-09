// Optional packages: call recording (yunapbx-recording).
'use strict';

import { validate } from 'yunapbx.validate';
import { render } from 'yunapbx.render';
import { ok, is, done, cfg, has } from 'lib';

const PHONE = { number: '201', name: 'Alice', secret: 'Xk9pQ2mZ7vLw', vm_pin: '4711', record: 'both' };
let storage = [ 'settings', 'settings', { storage: '/mnt/usb' } ];
let r;

r = validate(cfg([ 'alice', 'phone', PHONE ], storage));
ok(has(r.warnings, 'alice', 'record'), 'warning: recording package not installed');
ok(index(render(r.model)['extensions.conf'], 'yuna-rec') < 0, 'no recording without the package');

r = validate(cfg([ 'alice', 'phone', PHONE ]), { modules: { recording: true } });
ok(has(r.warnings, 'settings', 'storage'), 'warning: recording needs storage');
ok(index(render(r.model)['extensions.conf'], 'yuna-rec') < 0, 'no recording without storage');

r = validate(cfg([ 'alice', 'phone', { ...PHONE, record: 'sometimes' } ]));
ok(has(r.errors, 'alice', 'record'), 'record value checked');

r = validate(cfg([ 'alice', 'phone', PHONE ], storage), { modules: { recording: true } });
is(r.warnings, [], 'recording with package and storage');
let f = render(r.model);
ok(index(f['extensions.conf'], 'MixMonitor(/mnt/usb/recordings/${YUNA_RECFILE},b)') >= 0, 'MixMonitor into storage');
ok(index(f['extensions.conf'], 'YUNA_RECIN_201 = 1') >= 0, 'records calls to the phone');
ok(index(f['pjsip.conf'], 'set_var = YUNA_RECOUT=1') >= 0, 'records calls from the phone');

r = validate(cfg([ 'alice', 'phone', { ...PHONE, record: '0' } ], storage), { modules: { recording: true } });
ok(index(render(r.model)['extensions.conf'], 'yuna-rec') < 0, 'nothing rendered when no phone records');

done();
