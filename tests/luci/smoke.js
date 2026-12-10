// LuCI smoke test: log in, open every YunaPBX page, fail on JavaScript
// errors or LuCI error boxes, save a screenshot of each page.
// Usage: node tests/luci/smoke.js http://127.0.0.1:8080 [screenshot dir]
const { chromium } = require('playwright');

const base = process.argv[2] || 'http://127.0.0.1:8080';
const outDir = process.argv[3] || null;
const PAGES = [ 'overview', 'phones', 'trunks', 'groups', 'outgoing', 'incoming', 'ivr', 'ivr?menu=main',
	'timeframes', 'sounds', 'history', 'settings', 'diagnostics', 'sms' ];
// Editor modals: [ name, page, row selector ].
const MODALS = [
	[ 'phone-editor', 'phones', '.cbi-section-table-row .cbi-button-edit' ],
	[ 'ringgroup-editor', 'groups', '#cbi-yunapbx-ringgroup .cbi-section-table-row .cbi-button-edit' ],
	[ 'conference-editor', 'groups', '#cbi-yunapbx-conference .cbi-section-table-row .cbi-button-edit' ],
	[ 'ivr-step-editor', 'ivr?menu=main', '#cbi-yunapbx-ivr_action .cbi-section-table-row .cbi-button-edit' ],
];

(async () => {
	const browser = await chromium.launch();
	const page = await browser.newPage({ viewport: { width: 1280, height: 900 } });
	const errors = [];
	page.on('pageerror', (e) => errors.push(`${page.url()}: ${e.message}`));
	page.on('console', (m) => { if (m.type() === 'error') errors.push(`${page.url()}: console: ${m.text()}`); });

	await page.goto(`${base}/cgi-bin/luci/`);
	await page.fill('input[name=luci_username]', 'root');
	await page.click('button.cbi-button-positive, input[type=submit], button[type=submit]');
	await page.waitForLoadState('networkidle');
	await page.waitForTimeout(1000);
	errors.splice(0);  // the login page itself answers 403

	let failed = 0;
	for (const p of PAGES) {
		await page.goto(`${base}/cgi-bin/luci/admin/services/yunapbx/${p}`);
		await page.waitForLoadState('networkidle');
		await page.waitForTimeout(1500);
		const alerts = await page.$$eval('.alert-message.error, .alert-message.danger',
			(n) => n.map((x) => x.innerText.trim()).filter(Boolean));
		const heading = await page.$eval('#view h2, #view .cbi-map h2', (n) => n.innerText).catch(() => null);
		const pageErrors = errors.splice(0);
		const ok = heading && !alerts.length && !pageErrors.length;
		if (!ok) failed++;
		console.log(`${ok ? 'PASS' : 'FAIL'} luci/${p}${heading ? ` (${heading})` : ' (no heading)'}`);
		for (const e of [ ...alerts, ...pageErrors ])
			console.log(`    ${e}`);
		if (outDir)
			await page.screenshot({ path: `${outDir}/${p.replace(/[?=]/g, '_')}.png`, fullPage: true });
	}

	for (const [ name, p, selector ] of MODALS) {
		await page.goto(`${base}/cgi-bin/luci/admin/services/yunapbx/${p}`);
		await page.waitForLoadState('networkidle');
		await page.waitForTimeout(1000);
		errors.splice(0);
		const edit = await page.$(selector);
		if (!edit) {
			failed++;
			console.log(`FAIL luci/${name} (no edit button)`);
			continue;
		}
		await edit.click();
		await page.waitForSelector('.modal', { timeout: 5000 }).catch(() => {});
		await page.waitForTimeout(1000);
		const modal = await page.$('.modal');
		const pageErrors = errors.splice(0);
		const ok = modal && !pageErrors.length;
		if (!ok) failed++;
		console.log(`${ok ? 'PASS' : 'FAIL'} luci/${name}`);
		pageErrors.forEach((e) => console.log(`    ${e}`));
		if (outDir && modal)
			await page.screenshot({ path: `${outDir}/${name}.png` });
	}

	// GSM modem trunk: modem fields instead of the SIP ones; received SMS listed.
	{
		await page.goto(`${base}/cgi-bin/luci/admin/services/yunapbx/trunks`);
		await page.waitForLoadState('networkidle');
		await page.waitForTimeout(1000);
		errors.splice(0);
		let ok = false, detail = 'no edit button for the gsm trunk';
		const edit = await page.$('tr[data-sid="gsm"] .cbi-button-edit');
		if (edit) {
			await edit.click();
			await page.waitForSelector('.modal', { timeout: 5000 }).catch(() => {});
			await page.waitForTimeout(1000);
			const imei = await page.$('.modal #widget\\.cbid\\.yunapbx\\.gsm\\.imei');
			const host = await page.isVisible('.modal #widget\\.cbid\\.yunapbx\\.gsm\\.host');
			ok = !!imei && !host;
			detail = `IMEI ${imei ? 'shown' : 'missing'}, server ${host ? 'shown' : 'hidden'}`;
			if (outDir)
				await page.screenshot({ path: `${outDir}/dongle-editor.png` });
		}
		await page.goto(`${base}/cgi-bin/luci/admin/services/yunapbx/sms`);
		await page.waitForLoadState('networkidle');
		await page.waitForTimeout(1000);
		const listed = await page.$('#yunapbx-sms-table td:text-is("Hello from GSM")');
		ok = ok && !!listed;
		detail += `, SMS ${listed ? 'listed' : 'not listed'}`;
		const pageErrors = errors.splice(0);
		ok = ok && !pageErrors.length;
		if (!ok) failed++;
		console.log(`${ok ? 'PASS' : 'FAIL'} luci/dongle (${detail})`);
		pageErrors.forEach((e) => console.log(`    ${e}`));
	}

	// SIP over TLS: certificate and key fields appear with a TLS port and
	// browse the router's files; SRTP is offered only with the TLS transport.
	{
		await page.goto(`${base}/cgi-bin/luci/admin/services/yunapbx/settings`);
		await page.waitForLoadState('networkidle');
		await page.waitForTimeout(1000);
		errors.splice(0);
		const certSel = '#cbi-yunapbx-sip-tls_cert';
		const hiddenBefore = !(await page.isVisible(certSel));
		await page.fill('#widget\\.cbid\\.yunapbx\\.sip\\.sip_tls_port', '5061');
		await page.locator('#widget\\.cbid\\.yunapbx\\.sip\\.sip_tls_port').dispatchEvent('change');
		await page.waitForTimeout(500);
		const shown = await page.isVisible(certSel) && await page.isVisible('#cbi-yunapbx-sip-tls_key');
		let browsed = false;
		if (shown) {
			await page.click(`${certSel} button`);
			browsed = !!(await page.waitForSelector(`${certSel} li:has-text("etc")`, { timeout: 5000 }).catch(() => null));
			if (outDir)
				await page.screenshot({ path: `${outDir}/tls-settings.png`, fullPage: true });
		}
		let ok = hiddenBefore && shown && browsed;
		let detail = `fields ${hiddenBefore ? 'hidden' : 'shown'} without TLS port, ${shown ? 'shown' : 'hidden'} with it, file browser ${browsed ? 'lists /etc' : 'failed'}`;

		await page.goto(`${base}/cgi-bin/luci/admin/services/yunapbx/phones`);
		await page.waitForLoadState('networkidle');
		await page.waitForTimeout(1000);
		const edit = await page.$('.cbi-section-table-row .cbi-button-edit');
		if (edit) {
			await edit.click();
			await page.waitForSelector('.modal', { timeout: 5000 }).catch(() => {});
			await page.waitForTimeout(500);
			await page.click('.modal [data-tab="media"]').catch(() => {});
			const srtpRow = '.modal [data-name="srtp"], .modal [id$=".srtp"]';
			const sel = await page.$('.modal select[id$=".transport"]');
			const srtpBefore = await page.isVisible(srtpRow);
			if (sel)
				await sel.selectOption('tls');
			await page.waitForTimeout(300);
			const srtpAfter = await page.isVisible(srtpRow);
			ok = ok && !!sel && !srtpBefore && srtpAfter;
			detail += `, transport ${sel ? 'offered' : 'missing'}, SRTP ${srtpBefore ? 'shown' : 'hidden'} for UDP / ${srtpAfter ? 'shown' : 'hidden'} for TLS`;
		}
		const pageErrors = errors.splice(0);
		ok = ok && !pageErrors.length;
		if (!ok) failed++;
		console.log(`${ok ? 'PASS' : 'FAIL'} luci/tls (${detail})`);
		pageErrors.forEach((e) => console.log(`    ${e}`));
	}

	// Status -> Telephony (yunapbx-live): the parked call start-luci made,
	// phones and trunks; and the card on Status -> Overview.
	{
		await page.goto(`${base}/cgi-bin/luci/admin/status/telephony`);
		await page.waitForLoadState('networkidle');
		// The call is parked again after each timeout, in the next free space.
		const parked = await page.waitForSelector('#yunapbx-telephony td:text-matches("^7[1-9]$")', { timeout: 15000 }).catch(() => null);
		const parkedState = await page.$('#yunapbx-telephony td:has-text("Parked")');
		const phones = await page.$$eval('#yunapbx-telephony h3', (n) => n.map((x) => x.innerText));
		const warning = await page.$('#yunapbx-telephony .alert-message');
		// GSM modem section, capacity of the backup trunk (max_calls 2).
		const gsm = await page.$('#yunapbx-telephony h3:text-is("GSM modems")');
		const capacity = await page.$('#yunapbx-telephony td:has-text("0 / 2 (0 %)")');
		// The phone list is folded; unfolded, it stays so across refreshes.
		const foldedFirst = await page.$eval('#yunapbx-telephony details', (d) => !d.open).catch(() => false);
		await page.click('#yunapbx-telephony details summary');
		await page.waitForTimeout(4500);
		const stillOpen = await page.$eval('#yunapbx-telephony details', (d) => d.open).catch(() => false);
		const phoneRows = await page.$$('#yunapbx-telephony details tr.tr:not(.table-titles)');
		if (outDir)
			await page.screenshot({ path: `${outDir}/telephony.png`, fullPage: true });
		await page.goto(`${base}/cgi-bin/luci/admin/status/overview`);
		await page.waitForLoadState('networkidle');
		const card = await page.waitForSelector('a[href$="admin/status/telephony"]', { timeout: 10000 }).catch(() => null);
		if (outDir)
			await page.screenshot({ path: `${outDir}/status-overview.png`, fullPage: true });
		const pageErrors = errors.splice(0);
		const ok = !!parked && !!parkedState && !warning && phones.includes('Phones') && phones.includes('Parked calls') && !!card &&
			!!gsm && !!capacity && foldedFirst && stillOpen && phoneRows.length > 0 && !pageErrors.length;
		if (!ok) failed++;
		console.log(`${ok ? 'PASS' : 'FAIL'} luci/telephony (parked call ${parked ? 'shown' : 'missing'}, state ${parkedState ? 'parked' : 'wrong'}, sections: ${phones.join(', ')}, ${warning ? 'not connected' : 'connected'}, overview card ${card ? 'shown' : 'missing'}, GSM ${gsm ? 'shown' : 'missing'}, capacity ${capacity ? 'shown' : 'missing'}, phones ${foldedFirst ? 'folded' : 'unfolded'} then ${stillOpen ? 'kept open' : 'closed again'} with ${phoneRows.length} rows)`);
		pageErrors.forEach((e) => console.log(`    ${e}`));
	}

	// Statistics -> Graphs -> Telephony (yunapbx-statistics): graphs drawn
	// from what collectd stored since start-luci started it.
	{
		await page.goto(`${base}/cgi-bin/luci/admin/statistics/graphs`);
		await page.waitForLoadState('networkidle');
		const tab = await page.waitForSelector('.cbi-tabmenu a:has-text("Telephony"), [data-tab-title="Telephony"]', { timeout: 15000 }).catch(() => null);
		let images = 0, titles = [];
		if (tab) {
			const pane = await page.$('[data-tab-title="Telephony"]');
			await page.click('.cbi-tabmenu li:has-text("Telephony") a, .cbi-tabmenu a:has-text("Telephony")').catch(() => {});
			await page.waitForTimeout(3000);
			if (pane) {
				images = await pane.$$eval('img', (n) => n.filter((i) => i.complete && i.naturalWidth > 0).length);
				titles = await pane.$$eval('img', (n) => n.map((i) => i.title || i.alt || '').filter(Boolean));
			}
			if (outDir)
				await page.screenshot({ path: `${outDir}/statistics.png`, fullPage: true });
		}
		const pageErrors = errors.splice(0);
		const ok = !!tab && images > 0 && !pageErrors.length;
		if (!ok) failed++;
		console.log(`${ok ? 'PASS' : 'FAIL'} luci/statistics (Telephony tab ${tab ? 'shown' : 'missing'}, ${images} graphs drawn${titles.length ? ': ' + titles.join(', ') : ''})`);
		pageErrors.forEach((e) => console.log(`    ${e}`));
	}

	// Softphone set-up: account details and a QR code from qrencode.
	{
		await page.goto(`${base}/cgi-bin/luci/admin/services/yunapbx/phones`);
		await page.waitForLoadState('networkidle');
		await page.waitForTimeout(1000);
		errors.splice(0);
		const btn = await page.$('.cbi-section-table-row button:has-text("Softphone")');
		let ok = false, detail = 'no Softphone button';
		if (btn) {
			await btn.click();
			const img = await page.waitForSelector('.modal img[src^="data:image/svg+xml"]', { timeout: 5000 }).catch(() => null);
			const pw = await page.$('.modal code:text-matches("^[A-Za-z0-9._~+-]{12,}$")');
			ok = !!img && !!pw;
			detail = `QR ${img ? 'shown' : 'missing'}, password ${pw ? 'shown' : 'missing'}`;
			if (outDir)
				await page.screenshot({ path: `${outDir}/softphone.png` });
		}
		const pageErrors = errors.splice(0);
		ok = ok && !pageErrors.length;
		if (!ok) failed++;
		console.log(`${ok ? 'PASS' : 'FAIL'} luci/softphone (${detail})`);
		pageErrors.forEach((e) => console.log(`    ${e}`));
	}

	// Play a sound: rpcd copies it, LuCI downloads it into an audio player.
	{
		await page.goto(`${base}/cgi-bin/luci/admin/services/yunapbx/sounds`);
		await page.waitForLoadState('networkidle');
		await page.waitForTimeout(1000);
		errors.splice(0);
		const play = await page.$('xpath=//tr[.//strong[text()="welcome"]]//button[text()="Play"]');
		let ok = false, detail = 'no Play button for "welcome"';
		if (play) {
			await play.click();
			const audio = await page.waitForSelector('.modal audio', { timeout: 5000 }).catch(() => null);
			const src = audio ? await audio.getAttribute('src') : null;
			const size = src ? await page.evaluate((u) => fetch(u).then((r) => r.blob()).then((b) => b.size), src) : 0;
			ok = size > 1000;
			detail = `audio ${src ? 'loaded' : 'missing'}, ${size} bytes`;
		}
		const pageErrors = errors.splice(0);
		ok = ok && !pageErrors.length;
		if (!ok) failed++;
		console.log(`${ok ? 'PASS' : 'FAIL'} luci/sound-playback (${detail})`);
		pageErrors.forEach((e) => console.log(`    ${e}`));
	}

	await browser.close();
	console.log(`\n${PAGES.length + MODALS.length + 3 - failed} passed, ${failed} failed`);
	process.exit(failed ? 1 : 0);
})();
