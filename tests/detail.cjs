// Compare a fresh worker's pre-codec PNG with the decoded video and the
// received overlay, using the same deterministic synthetic editor in both.
const { chromium } = require('playwright');
const { spawn } = require('node:child_process');
const { once } = require('node:events');
const assert = require('node:assert/strict');
const binary = process.argv[2] || 'target/debug/lightdesk';
const width = Number(process.env.WIDTH || 2560);
const start = (args) =>
  spawn(binary, args, {
    env: { ...process.env, LIGHTDESK_DEMO: 'read' },
    stdio: ['pipe', 'pipe', 'inherit'],
  });
async function reference() {
  const worker = start(['--worker', 'demo', String(width), '60', '12', 'h265']);
  const timer = setTimeout(() => worker.kill(), 8000);
  try {
    let buffer = Buffer.alloc(0),
      asked = false;
    for await (const chunk of worker.stdout) {
      buffer = Buffer.concat([buffer, chunk]);
      while (buffer.length >= 4 && buffer.length >= 4 + buffer.readUInt32BE(0)) {
        const len = buffer.readUInt32BE(0) + 4;
        if (buffer.toString('ascii', 4, 8) === 'LDpn') return buffer.subarray(12, len);
        buffer = buffer.subarray(len);
        if (!asked) {
          asked = true;
          setTimeout(() => worker.stdin.write('{"t":"detail","id":1}\n'), 450);
        }
      }
    }
    throw Error('Missing original PNG');
  } finally {
    clearTimeout(timer);
    worker.stdin.end();
  }
}

async function run() {
  const png = await reference();
  const host = start(['--demo', '--managed', '--port', '0']);
  let browser;
  try {
    const url = (await once(host.stdout, 'data'))[0].toString().trim();
    browser = await chromium.launch({ channel: 'chromium' });
    const page = await browser.newPage();
    page.on('pageerror', (e) => console.error(e.message));
    await page.goto(url);
    await page.selectOption('#width', String(width));
    await page.click('#connect');
    await page.waitForSelector('#session', { timeout: 7000 });
    const t = Date.now();
    await page.waitForSelector('#detail', { timeout: 8500 });
    const delay = Date.now() - t;
    const result = await page.evaluate(async (raw) => {
      const bitmap = await createImageBitmap(
        new Blob([Uint8Array.from(atob(raw), (c) => c.charCodeAt(0))], { type: 'image/png' }),
      );
      const canvas = document.createElement('canvas');
      const w = (canvas.width = bitmap.width),
        h = (canvas.height = bitmap.height);
      const c = canvas.getContext('2d', { willReadFrequently: true });
      function read(src) {
        c.drawImage(src, 0, 0);
        return c.getImageData(0, 0, w, h).data;
      }
      const original = read(bitmap);
      function compare(src) {
        const pixels = read(src);
        let mismatch = 0,
          maxError = 0;
        for (let i = 0; i < pixels.length; i += 4) {
          const error = Math.max(...[0, 1, 2].map((k) => Math.abs(original[i + k] - pixels[i + k])));
          if (error) mismatch++;
          maxError = Math.max(maxError, error);
        }
        return { mismatch, maxError };
      }
      return {
        w,
        h,
        video: compare(document.querySelector('video')),
        detail: compare(document.querySelector('#detail')),
      };
    }, png.toString('base64'));
    assert.equal(result.detail.mismatch, 0);
    assert(result.video.mismatch > 0);
    const old = await page.locator('#detail').evaluate((c) => c.toDataURL().slice(-2000));
    await page.mouse.move(500, 400);
    await page.mouse.wheel(0, 120);
    await page.waitForSelector('#detail', { state: 'hidden', timeout: 400 });
    await page.waitForSelector('#detail', { timeout: 8500 });
    assert.notEqual(await page.locator('#detail').evaluate((c) => c.toDataURL().slice(-2000)), old);
    await page.click('#exit');
    assert.equal(await page.locator('#detail').evaluate((c) => c.width), 0);
    console.log(
      JSON.stringify({ ...result, pngBytes: png.length, firstDetailMs: delay, changedOnScroll: true }),
    );
  } finally {
    host.stdin.end();
    if (browser) await browser.close();
  }
}
run().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
