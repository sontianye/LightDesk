// Opt-in network check. Only synthetic video, from our own host to our own browser.
const { chromium } = require('playwright');
const { spawn } = require('node:child_process');
const { once } = require('node:events');
const { pathToFileURL } = require('node:url');
const assert = require('node:assert/strict');

async function test() {
  const binary = process.argv[2] || 'target/debug/lightdesk';
  const host = spawn(binary, ['--direct', '--demo', '--managed'], { stdio: ['pipe', 'pipe', 'inherit'] });
  let browser, closeNat;
  const { TURN_URL, TURN_USER, TURN_PASS } = process.env;
  const delay = Number(process.env.DELAY_MS || 0);
  try {
    const key = await Promise.race([
      once(host.stdout, 'data').then(([b]) => b.toString().trim()),
      once(host, 'exit').then(() => {
        throw Error('Registration failed');
      }),
    ]);
    assert(/^LD2-[\w-]{43}$/.test(key));
    browser = await chromium.launch({ channel: 'chromium' });
    const page = await browser.newPage();
    if (process.env.SIMULATE_NAT || delay) closeNat = await require('./nat.cjs')(page, delay);
    if (TURN_URL) {
      assert(!closeNat && TURN_USER && TURN_PASS);
      await page.addInitScript(() => {
        window.RTCPeerConnection = class extends RTCPeerConnection {
          constructor(config) {
            super({ ...config, iceTransportPolicy: 'relay' });
          }
        };
      });
    }
    if (process.env.DROP_SIGNAL) {
      await page.addInitScript(() => {
        const original = WebSocket.prototype.send;
        window.offers = 0;
        WebSocket.prototype.send = function (bytes) {
          if (bytes[0] === 0x30 && ++window.offers === 1) return;
          return original.call(this, bytes);
        };
      });
    }
    const errors = [];
    page.on('pageerror', (e) => errors.push(e.message));
    page.on('websocket', (ws) => {
      ws.on('framesent', ({ payload }) => {
        if (payload.includes(key) || payload.includes('a=ice-ufrag') || payload.includes('a=fingerprint'))
          errors.push('unsealed signaling');
      });
    });
    await page.goto(pathToFileURL('dist/LightDesk.html').href);
    assert.equal(await page.locator('#relay').isVisible(), false);
    if (process.env.SHOTS) await page.screenshot({ path: 'docs/direct.png' });
    await page.fill('#key', 'invalid');
    await page.click('#connect');
    assert.match(await page.innerText('#error'), /LD2/);
    await page.fill('#key', key);
    await page.selectOption('#width', '1280');
    if (TURN_URL) {
      await page.click('summary');
      await page.fill('#turn', TURN_URL);
      await page.fill('#turnUser', TURN_USER);
      await page.fill('#turnPass', TURN_PASS);
    }
    const start = Date.now();
    await page.click('#connect');
    await page.waitForFunction(
      () => document.querySelector('video').currentTime > 0 || document.querySelector('#error').textContent,
      undefined,
      { timeout: 22000 },
    );
    assert.equal(await page.innerText('#error'), '');
    const elapsed = Date.now() - start;
    if (process.env.DROP_SIGNAL) assert.equal(await page.evaluate(() => window.offers), 2);
    await page.waitForFunction(() => document.querySelector('video').currentTime > 2);
    assert.equal(await page.innerText('#mode'), '演示');
    assert.equal(await page.evaluate(() => document.querySelector('video').videoWidth), 1280);
    const path = await page.getAttribute('#mode', 'title');
    assert.match(path, TURN_URL ? /中继.*relay/ : closeNat ? /直连.*srflx/ : /直连/);
    console.log(
      JSON.stringify({
        firstOfferDropped: Boolean(process.env.DROP_SIGNAL),
        simulatedNAT: Boolean(closeNat),
        oneWayDelayMs: delay,
        path,
        firstFrameMs: elapsed,
        stats: await page.innerText('#stats'),
        ...(await require('./pointer.cjs')(page)),
      }),
    );
    await page.click('#exit');
    assert.deepEqual(errors, []);
  } finally {
    host.stdin.end();
    closeNat?.();
    if (browser) await browser.close();
  }
}
test().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
