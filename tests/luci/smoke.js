// LuCI smoke test: log in, open every YunaPBX page, fail on JavaScript
// errors or LuCI error boxes, save a screenshot of each page.
// Usage: node tests/luci/smoke.js http://127.0.0.1:8080 [screenshot dir]
const { chromium } = require('playwright');

const base = process.argv[2] || 'http://127.0.0.1:8080';
const outDir = process.argv[3] || null;
const PAGES = [ 'overview', 'phones', 'trunks', 'outgoing', 'incoming', 'timeframes', 'history', 'settings' ];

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
			await page.screenshot({ path: `${outDir}/${p}.png`, fullPage: true });
	}

	// Open the phone editor modal and the destination picker.
	await page.goto(`${base}/cgi-bin/luci/admin/services/yunapbx/phones`);
	await page.waitForLoadState('networkidle');
	const edit = await page.$('.cbi-section-table-row .cbi-button-edit');
	if (edit) {
		await edit.click();
		await page.waitForSelector('.modal', { timeout: 5000 }).catch(() => {});
		await page.waitForTimeout(1000);
		const modal = await page.$('.modal');
		const pageErrors = errors.splice(0);
		const ok = modal && !pageErrors.length;
		if (!ok) failed++;
		console.log(`${ok ? 'PASS' : 'FAIL'} luci/phone-editor`);
		pageErrors.forEach((e) => console.log(`    ${e}`));
		if (outDir && modal)
			await page.screenshot({ path: `${outDir}/phone-editor.png` });
	}
	else {
		failed++;
		console.log('FAIL luci/phone-editor (no edit button)');
	}

	await browser.close();
	console.log(`\n${PAGES.length + 1 - failed} passed, ${failed} failed`);
	process.exit(failed ? 1 : 0);
})();
