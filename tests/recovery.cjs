// Close the negotiated desk channel while a real synthetic session is live.
// Verify the new peer, the recovered viewport and both ways to refuse a retry.
const { chromium } = require('playwright');
const { spawn } = require('node:child_process');
const { once } = require('node:events');
const assert = require('node:assert/strict');
const { pathToFileURL } = require('node:url');
async function run() {
  const cut = Boolean(process.env.CUT_ROUTE);
  const online = cut || Boolean(process.env.DIRECT);
  const host = spawn(
    process.argv[2] || 'target/debug/lightdesk',
    ['--demo', '--managed', '--port', '0', ...(online ? ['--direct'] : [])],
    { stdio: ['pipe', 'pipe', 'inherit'] },
  );
  let browser, closeNat;
  try {
    const invite = await Promise.race([
      once(host.stdout, 'data').then(([b]) => b.toString().trim()),
      once(host, 'exit').then(() => {
        throw Error('Host stopped');
      }),
    ]);
    browser = await chromium.launch({ channel: 'chromium' });
    const page = await browser.newPage();
    if (cut) closeNat = await require('./nat.cjs')(page, 0);
    const errors = [];
    page.on('pageerror', (e) => errors.push(e.message));
    await page.addInitScript(() => {
      window.peers = [];
      const create = RTCPeerConnection.prototype.createDataChannel;
      RTCPeerConnection.prototype.createDataChannel = function (label, opts) {
        const dc = create.call(this, label, opts);
        if (label === 'desk') window.peers.push(dc);
        return dc;
      };
    });
    await page.goto(online ? pathToFileURL('dist/LightDesk.html').href : invite);
    if (online) await page.fill('#key', invite);
    await page.selectOption('#width', '1280');
    await page.click('#connect');
    await page.waitForSelector('#session');
    await page.click('#magnify');
    const interrupt = () => page.evaluate(() => window.peers.at(-1).close());
    if (cut) {
      await page.waitForFunction(() => document.querySelector('#mode').title.includes('srflx'));
      await page.evaluate(() => {
        window.bypassNat = true;
      });
    }
    const start = Date.now();
    if (cut) {
      closeNat();
      closeNat = null;
    } else await interrupt();
    await page.waitForFunction(
      () =>
        window.peers.length > 1 &&
        !document.querySelector('#session').hidden &&
        document.querySelector('video').currentTime > 0,
      undefined,
      { timeout: 45000 },
    );
    const ms = Date.now() - start;
    assert.equal(await page.textContent('#magnify span'), '200%');
    if (cut) {
      await page.waitForFunction(() => document.querySelector('#mode').title.includes('host / host'));
      const attempts = await page.evaluate(() => window.peers.length - 1);
      assert.deepEqual(errors, []);
      await page.click('#exit');
      console.log(JSON.stringify({ cut: true, reconnectMs: ms, attempts, zoomRestored: true }));
      return;
    }
    assert.equal(await page.evaluate(() => window.peers.length), 2);
    await interrupt();
    await page.click('#cancel');
    await page.waitForTimeout(2200);
    assert.equal(await page.evaluate(() => window.peers.length), 2);
    assert(await page.isEnabled('#connect'));
    await page.click('summary');
    await page.uncheck('#autoRetry');
    await page.click('#connect');
    await page.waitForSelector('#session');
    await interrupt();
    await page.waitForSelector('#home');
    await page.waitForTimeout(1200);
    assert.equal(await page.evaluate(() => window.peers.length), 3);
    assert(await page.isHidden('#cancel'));
    assert.deepEqual(errors, []);
    console.log(
      JSON.stringify({
        publicSignaling: online,
        reconnectMs: ms,
        zoomRestored: true,
        cancelled: true,
        disabled: true,
      }),
    );
  } finally {
    closeNat?.();
    host.stdin.end();
    if (browser) await browser.close();
  }
}
run().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
