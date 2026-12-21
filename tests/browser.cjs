// Only synthetic media. The test never requests screen or accessibility permission.
const { chromium } = require('playwright');
const assert = require('node:assert/strict');
const { spawn } = require('node:child_process');
const { once } = require('node:events');

async function test() {
  const host = spawn(process.argv[2] || 'target/debug/lightdesk', ['--demo', '--port', '0', '--managed'], {
    stdio: ['pipe', 'pipe', 'inherit'],
  });
  let browser;
  try {
    const url = (await once(host.stdout, 'data'))[0].toString().trim();
    const origin = new URL(url).origin;
    async function status(key, body) {
      const r = await fetch(origin + '/connect', {
        method: 'POST',
        headers: { 'X-LightDesk-Key': key },
        body: JSON.stringify(body),
      });
      return r.status;
    }
    const token = url.split('#')[1];
    assert.equal(await status('wrong', {}), 401);
    assert.equal(await status(token, {}), 400);
    browser = await chromium.launch({ channel: 'chromium' });
    const errors = [];
    for (const mobile of [false, true]) {
      const name = mobile ? 'phone' : 'desktop';
      const page = await browser.newPage(
        mobile
          ? { viewport: { width: 390, height: 844 }, hasTouch: true, isMobile: true }
          : { viewport: { width: 1280, height: 820 } },
      );
      page.on('pageerror', (e) => errors.push(e.message));
      page.on('console', (m) => {
        if (m.type() === 'error') console.log(m.text());
      });
      page.setDefaultTimeout(8000);
      await page.goto(url);
      assert.equal(new URL(page.url()).hash, '');
      assert.equal(await page.evaluate(() => document.body.scrollWidth <= innerWidth), true);
      if (process.env.SHOTS) await page.screenshot({ path: '/tmp/ld-' + name + '.png' });
      await page.click('summary');
      await page.selectOption('#codec', mobile ? 'H.264' : 'auto');
      if (mobile) await page.selectOption('#width', '1280');
      await page.click('#connect');
      try {
        await page.waitForFunction(() => document.querySelector('video').currentTime > 0.25);
        await page.waitForFunction(
          () =>
            document.querySelector('#stats').textContent.includes('p') ||
            document.querySelector('#stats').textContent.includes('FPS'),
        );
      } catch (e) {
        console.error(await page.locator('#error').textContent());
        throw e;
      }
      console.log(name, await page.locator('#stats').textContent());
      assert.equal(await status(token, {}), 409);
      assert.equal(await page.locator('#mode').textContent(), '演示');
      if (process.env.SHOTS) await page.screenshot({ path: '/tmp/ld-live-' + name + '.png' });
      if (mobile) await page.touchscreen.tap(185, 440);
      else {
        await page.mouse.click(600, 440);
        await page.keyboard.press('A');
        await page.mouse.wheel(0, 120);
      }
      await page.click('#magnify');
      assert.equal(await page.locator('#magnify span').textContent(), '200%');
      await page.click('#keyboard');
      await page.fill('#text', '你好，LightDesk');
      await page.click('#compose button');
      await page.waitForTimeout(450);
      assert.equal(await page.inputValue('#text'), '');
      if (process.env.SHOTS) await page.screenshot({ path: '/tmp/ld-zoom-' + name + '.png' });
      await page.click('#exit');
      await page.waitForSelector('#home');
      await page.waitForTimeout(650);
      await page.close();
    }
    assert.deepEqual(errors, []);
    console.log('Browser checks passed');
  } finally {
    host.stdin.end();
    if (browser) await browser.close();
  }
}
test().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
