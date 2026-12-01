const assert = require('node:assert/strict');
const path = require('node:path');
const { chromium } = require('playwright');

const koha = process.env.KOHA_SOURCE;
if (!koha) throw new Error('Set KOHA_SOURCE to the Koha checkout used for browser tests');
const output = process.env.SUBORDINATE_BROWSER_OUTPUT || '/tmp';
const plugin = path.resolve(__dirname, '../Koha/Plugin/HKS3/SubordinateItems/subordinateitems.js');
const base = path.join(koha, 'koha-tmpl/intranet-tmpl/lib');

(async () => {
    const browser = await chromium.launch({executablePath: '/usr/bin/chromium', args: ['--no-sandbox'], headless: true});
    try {
        for (const mode of ['desktop', 'mobile', 'opac']) {
            const page = await browser.newPage({viewport: mode === 'mobile' ? {width: 390, height: 844} : {width: 1280, height: 900}});
            const errors = [];
            const requests = [];
            let fail = false;
            page.on('pageerror', error => errors.push(error.message));
            await page.route('http://subordinate.test/**', async route => {
                const url = new URL(route.request().url());
                if (!url.pathname.includes('/api/')) {
                    return route.fulfill({contentType: 'text/html', body: '<!doctype html><html lang="en"><body id="' + (mode === 'opac' ? 'opac-detail' : 'catalog_detail') + '"><div id="catalogue_detail_biblio" data-biblionumber="1"></div><main style="padding:16px"><div id="' + (mode === 'opac' ? 'bibliodescriptions' : 'bibliodetails') + '"><ul class="nav nav-tabs"><li class="nav-item"><a class="nav-link active" data-bs-toggle="tab" href="#holdings">Holdings</a></li></ul><div class="tab-content"><div id="holdings" class="tab-pane active"></div></div></div></main></body></html>'});
                }
                const q = Object.fromEntries(url.searchParams);
                requests.push(q);
                assert.equal(q.type, mode === 'opac' ? 'opac' : 'intranet');
                if (q.counts_only) return route.fulfill({json: {counts: {articles: 4100, volumes: 33}, labels: {articles: 'Articles', volumes: 'Volumes'}, title: ['Data', 'Volume', 'Year', 'Cover', 'Call number']}});
                if (fail) { fail = false; return route.fulfill({status: 500, json: {error: 'Test failure'}}); }
                const total = q.subtype === 'articles' ? 4100 : 33;
                let ids = Array.from({length: total}, (_, i) => i + 1);
                if (q.search) ids = ids.filter(i => ('Article ' + String(i).padStart(5, '0')).includes(q.search));
                if (q.sort === 'default' || q.direction === 'desc') ids.reverse();
                const filtered = ids.length;
                const rows = ids.slice(Number(q.start), Number(q.start) + Number(q.length)).map(i => {
                    const row = ['<a href="#record-' + i + '">' + (q.subtype === 'articles' ? 'Article ' : 'Volume ') + String(i).padStart(5, '0') + '</a>', String(i)];
                    return q.subtype === 'articles' ? row : row.concat(['2026', '', 'Signature ' + i]);
                });
                await route.fulfill({json: {draw: Number(q.draw), count: total, recordsTotal: total, recordsFiltered: filtered, data: rows}});
            });
            await page.goto('http://subordinate.test/cgi-bin/koha/catalogue/detail.pl?biblionumber=1');
            await page.addStyleTag({path: require.resolve('bootstrap/dist/css/bootstrap.min.css')});
            await page.addStyleTag({path: path.join(base, 'datatables/datatables.min.css')});
            await page.addScriptTag({path: path.join(base, 'jquery/jquery-3.6.0.min.js')});
            await page.addScriptTag({path: path.join(base, 'bootstrap/bootstrap.bundle.min.js')});
            await page.addScriptTag({path: path.join(base, 'datatables/datatables.min.js')});
            await page.addScriptTag({path: plugin});
            await page.waitForSelector('#subordinate_articles_tab');
            assert.equal(requests.length, 1, 'initial load only requests counts');
            assert.equal(await page.locator('#subordinate_articles_tab').textContent(), 'Articles (4100)');
            await page.click('#subordinate_articles_tab');
            await page.waitForFunction(() => document.querySelectorAll('#subordinate_articles_table tbody tr').length === 50);
            assert.equal(requests.at(-1).length, '50');
            await page.locator('#subordinate_articles_table_wrapper select').first().selectOption('100');
            await page.waitForFunction(() => document.querySelectorAll('#subordinate_articles_table tbody tr').length === 100);
            assert.equal(requests.at(-1).length, '100');
            await page.locator('#subordinate_articles_table_wrapper select').first().selectOption('50');
            await page.waitForFunction(() => document.querySelectorAll('#subordinate_articles_table tbody tr').length === 50);
            assert.equal(requests.filter(q => q.subtype === 'volumes').length, 0, 'unopened volume tab is not loaded');
            await page.locator('#subordinate_articles_table_wrapper .next').click();
            await page.waitForFunction(() => document.querySelector('#subordinate_articles_table tbody').textContent.includes('Article 04050'));
            assert.equal(requests.at(-1).start, '50');
            await page.locator('#subordinate_articles_table_wrapper input[type=search]').fill('Article 04001');
            await page.waitForFunction(() => document.querySelector('#subordinate_articles_table tbody').textContent.includes('Article 04001') && document.querySelectorAll('#subordinate_articles_table tbody tr').length === 1);
            assert.equal(requests.at(-1).search, 'Article 04001');
            await page.locator('#subordinate_articles_table_wrapper input[type=search]').fill('');
            await page.waitForFunction(() => document.querySelectorAll('#subordinate_articles_table tbody tr').length === 50);
            await page.locator('#subordinate_articles_table thead th').first().click();
            await page.waitForFunction(() => document.querySelector('#subordinate_articles_table tbody').textContent.includes('Article 00001'));
            assert.equal(requests.at(-1).sort, 'title');
            assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'table controls fit the viewport');
            await page.screenshot({path: path.join(output, 'subordinateitems-' + mode + '.png'), fullPage: true});
            fail = true;
            await page.evaluate(() => $('#subordinate_articles_table').DataTable().ajax.reload());
            await page.waitForSelector('#subordinate_articles .alert:not([hidden])');
            assert.match(await page.locator('#subordinate_articles .alert').textContent(), /could not be loaded/);
            await page.click('#subordinate_volumes_tab');
            await page.waitForFunction(() => document.querySelectorAll('#subordinate_volumes_table tbody tr').length === 33);
            assert.equal(await page.locator('#subordinate_volumes_table thead th').count(), 5);
            assert.deepEqual(errors, [], 'no browser exceptions');
            console.log(mode + ': lazy loading, 50-row paging, global search, ordering, error state and volume tab passed');
            await page.close();
        }
    } finally { await browser.close(); }
})().catch(error => { console.error(error); process.exitCode = 1; });
