// Chromium touch device. Assert outgoing control events, not just CSS.
const { chromium } = require('playwright');
const { spawn } = require('node:child_process');
const { once } = require('node:events');
const assert = require('node:assert/strict');

async function run() {
  const host = spawn(process.argv[2] || 'target/debug/lightdesk', ['--demo', '--managed', '--port', '0'], {
    stdio: ['pipe', 'pipe', 'inherit'],
  });
  let browser;
  try {
    const url = (await once(host.stdout, 'data'))[0].toString().trim();
    browser = await chromium.launch({ channel: 'chromium' });
    const page = await browser.newPage({
      viewport: { width: 390, height: 844 },
      hasTouch: true,
      isMobile: true,
    });
    const errors = [];
    page.on('pageerror', (e) => errors.push(e.message));
    await page.addInitScript(() => {
      window.events = [];
      const send = RTCDataChannel.prototype.send;
      RTCDataChannel.prototype.send = function (data) {
        if (typeof data === 'string') {
          const event = JSON.parse(data);
          if (['wheel', 'move', 'button'].includes(event.t)) window.events.push(event);
        }
        return send.call(this, data);
      };
    });
    await page.goto(url);
    await page.selectOption('#width', '1280');
    await page.click('#connect');
    await page.waitForSelector('#session');
    const cdp = await page.context().newCDPSession(page);
    function touch(type, ...points) {
      return cdp.send('Input.dispatchTouchEvent', {
        type,
        touchPoints: points.map(([x, y], id) => ({ x, y, id })),
      });
    }
    const read = () => page.evaluate(() => events.splice(0));
    await page.tap('#pad');
    assert.equal(await page.getAttribute('#pad', 'aria-pressed'), 'true');
    await touch('touchStart', [140, 660]);
    await touch('touchMove', [172, 660]);
    await touch('touchEnd');
    const moves = await read();
    const last = moves.findLast((e) => e.t === 'move');
    assert(last.x > 0.5 && last.x < 1);
    assert(!moves.some((e) => e.t === 'button'));
    await page.touchscreen.tap(60, 650);
    const click = await read();
    assert.deepEqual(
      click.map((e) => [e.t, e.down, e.button, e.x]),
      [
        ['button', true, 0, last.x],
        ['button', false, 0, last.x],
      ],
    );
    await page.tap('#magnify');
    await touch('touchStart', [100, 500], [220, 500]);
    await touch('touchMove', [100, 475], [220, 475]);
    await touch('touchEnd');
    assert((await read()).some((e) => e.t === 'wheel' && e.dy > 0));
    await touch('touchStart', [80, 640]);
    await page.waitForTimeout(410);
    await touch('touchMove', [95, 640]);
    await touch('touchEnd');
    assert.deepEqual(
      (await read()).filter((e) => e.t === 'button').map((e) => e.down),
      [true, false],
    );
    await page.tap('#keyboard');
    for (const [width, height] of [
      [320, 570],
      [390, 460],
      [844, 390],
    ]) {
      await page.setViewportSize({ width, height });
      await page.waitForTimeout(180);
      assert(
        await page.evaluate(() => {
          const inside = (el) => {
            const r = el.getBoundingClientRect();
            return r.left >= -1 && r.right <= innerWidth + 1 && r.bottom <= innerHeight + 1;
          };
          return (
            [...document.querySelectorAll('nav button,#compose button,#text')].every(inside) &&
            document.querySelector('#surface').clientHeight > 80
          );
        }),
      );
      if (process.env.SHOTS) await page.screenshot({ path: 'docs/mobile-' + width + '.png' });
    }
    await page.tap('#exit');
    assert.deepEqual(errors, []);
    console.log('Passed touchpad motion, click, zoomed scroll, drag and 3 viewport sizes');
  } finally {
    host.stdin.end();
    if (browser) await browser.close();
  }
}
run().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
