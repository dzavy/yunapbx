// SPDX-License-Identifier: GPL-2.0-or-later
//
// luci-app-statistics graphs of the values collectd-yunapbx collects
// (yunapbx-statistics; see statistics.uc for the names). Counters are
// stored per second and drawn per hour.
'use strict';
'require baseclass';

const PER_HOUR = '3600,*';

function calls() {
	return [ {
		title: '%H: Calls in progress',
		vlabel: 'Calls',
		number_format: '%5.0lf',
		y_min: '0',
		data: {
			instances: { gauge: [ 'active', 'parked' ] },
			options: {
				gauge_active: { title: 'Active', color: '0000ff', overlay: true },
				gauge_parked: { title: 'Parked', color: 'ff8000', overlay: true, noarea: true },
			},
		},
	}, {
		title: '%H: Finished calls',
		vlabel: 'Calls/h',
		number_format: '%5.1lf',
		y_min: '0',
		data: {
			instances: { derive: [ 'inbound', 'outbound', 'internal' ] },
			options: {
				derive_inbound: { title: 'Inbound', color: '00a000', transform_rpn: PER_HOUR },
				derive_outbound: { title: 'Outbound', color: '0000ff', transform_rpn: PER_HOUR },
				derive_internal: { title: 'Internal', color: '808080', transform_rpn: PER_HOUR },
			},
		},
	}, {
		title: '%H: Answered calls',
		vlabel: 'Calls/h',
		number_format: '%5.1lf',
		y_min: '0',
		data: {
			instances: { derive: [ 'answered', 'unanswered' ] },
			options: {
				derive_answered: { title: 'Answered', color: '00a000', transform_rpn: PER_HOUR },
				derive_unanswered: { title: 'Not answered', color: 'ff0000', transform_rpn: PER_HOUR },
			},
		},
	} ];
}

function phones() {
	return {
		title: '%H: Phones',
		vlabel: 'Phones',
		number_format: '%5.0lf',
		y_min: '0',
		data: {
			instances: { gauge: [ 'online', 'busy' ] },
			options: {
				gauge_online: { title: 'Registered', color: '00a000', overlay: true },
				gauge_busy: { title: 'In a call', color: '0000ff', overlay: true },
			},
		},
	};
}

function trunk(name) {
	return [ {
		title: `%H: Trunk ${name}: calls`,
		vlabel: 'Calls',
		number_format: '%5.0lf',
		y_min: '0',
		data: {
			instances: { gauge: [ 'calls' ] },
			options: { gauge_calls: { title: 'Calls in progress', color: '0000ff' } },
		},
	}, {
		title: `%H: Trunk ${name}: finished calls`,
		vlabel: 'Calls/h',
		number_format: '%5.1lf',
		y_min: '0',
		data: {
			instances: { derive: [ 'inbound', 'outbound' ] },
			options: {
				derive_inbound: { title: 'Inbound', color: '00a000', transform_rpn: PER_HOUR },
				derive_outbound: { title: 'Outbound', color: '0000ff', transform_rpn: PER_HOUR },
			},
		},
	}, {
		title: `%H: Trunk ${name}: registration`,
		vlabel: 'Registered',
		number_format: '%5.0lf',
		y_min: '0',
		y_max: '1',
		data: {
			instances: { gauge: [ 'registered' ] },
			options: { gauge_registered: { title: 'Registered', color: '00a000' } },
		},
	} ];
}

function ringgroup(name) {
	return [ {
		title: `%H: Ring group ${name}: waiting callers`,
		vlabel: 'Callers',
		number_format: '%5.0lf',
		y_min: '0',
		data: {
			instances: { gauge: [ 'waiting' ] },
			options: { gauge_waiting: { title: 'Waiting', color: 'ff8000' } },
		},
	}, {
		title: `%H: Ring group ${name}: average wait`,
		vlabel: 'Seconds',
		number_format: '%5.0lf',
		y_min: '0',
		data: {
			instances: { gauge: [ 'holdtime' ] },
			options: { gauge_holdtime: { title: 'Wait before answer', color: '0000ff' } },
		},
	}, {
		title: `%H: Ring group ${name}: calls`,
		vlabel: 'Calls/h',
		number_format: '%5.1lf',
		y_min: '0',
		data: {
			instances: { derive: [ 'completed', 'abandoned' ] },
			options: {
				derive_completed: { title: 'Answered', color: '00a000', transform_rpn: PER_HOUR },
				derive_abandoned: { title: 'Caller hung up', color: 'ff0000', transform_rpn: PER_HOUR },
			},
		},
	} ];
}

function conferences() {
	return {
		title: '%H: Conference participants',
		vlabel: 'Participants',
		number_format: '%5.0lf',
		y_min: '0',
		data: {
			instances: { gauge: [ 'participants' ] },
			options: { gauge_participants: { title: 'Participants', color: '0000ff' } },
		},
	};
}

return baseclass.extend({
	title: _('Telephony'),

	rrdargs(graph, host, plugin, plugin_instance, dtype) {
		const inst = plugin_instance || '';
		let m;
		if (inst == 'calls')
			return calls();
		if (inst == 'phones')
			return phones();
		if (inst == 'conferences')
			return conferences();
		if ((m = inst.match(/^trunk-(.+)$/)) != null) {
			const graphs = trunk(m[1]);
			// Only register-mode trunks have a registration.
			return graph.dataInstances(host, plugin, plugin_instance, 'gauge').indexOf('registered') >= 0
				? graphs : graphs.slice(0, 2);
		}
		if ((m = inst.match(/^ringgroup-(.+)$/)) != null)
			return ringgroup(m[1]);
		return [];
	}
});
