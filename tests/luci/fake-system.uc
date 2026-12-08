// Stand-in for procd's ubus "system" object, which LuCI needs; there is
// no procd in the test container.
'use strict';
import * as ubus from 'ubus';
import * as uloop from 'uloop';

uloop.init();
let conn = ubus.connect();
conn.publish('system', {
	board: {
		call: function() {
			return {
				hostname: 'yunapbx-test', model: 'Container', board_name: 'container',
				release: { distribution: 'OpenWrt', version: 'test', revision: '', target: 'x86/64', description: 'OpenWrt test' }
			};
		}
	},
	info: {
		call: function() {
			return { localtime: time(), uptime: 1, load: [ 0, 0, 0 ],
				memory: { total: 1, free: 1, shared: 0, buffered: 0, available: 1 }, swap: { total: 0, free: 0 } };
		}
	}
});
uloop.run();
