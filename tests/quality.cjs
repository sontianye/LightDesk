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
    const uncapped = Boolean(process.env.UNCAPPED);
    const scroll = process.env.LIGHTDESK_DEMO === 'scroll';
    browser = await chromium.launch({
      channel: 'chromium',
      args: uncapped ? ['--disable-frame-rate-limit', '--disable-gpu-vsync'] : [],
    });
    const page = await browser.newPage();
    await page.addInitScript(() => {
      window.RTCPeerConnection = class extends RTCPeerConnection {
        constructor(config) {
          super(config);
          window.peer = this;
        }
      };
    });
    await page.goto(url);
    await page.click('summary');
    for (const [width, codec, fps] of [
      [1280, 'H.265', 60],
      [2560, 'H.264', 60],
      [2560, 'H.265', 60],
      [2560, 'H.265', 120],
      [3840, 'H.265', 60],
      [5120, 'H.265', 60],
    ]) {
      if (process.env.WIDTH && width !== +process.env.WIDTH) continue;
      if (process.env.FPS && fps !== +process.env.FPS) continue;
      await page.selectOption('#width', String(width));
      await page.selectOption('#codec', codec);
      await page.selectOption('#fps', String(fps));
      await page.click('#connect');
      await page.waitForFunction(
        () =>
          document.querySelector('video').currentTime > 1 || document.querySelector('#error').textContent,
        undefined,
        { timeout: 9000 },
      );
      assert.equal(await page.innerText('#error'), '');
      const result = await page.evaluate(async () => {
        const video = document.querySelector('video');
        const read = () => video.getVideoPlaybackQuality();
        const inbound = async () =>
          [...(await window.peer.getStats()).values()].find(
            (r) => r.type === 'inbound-rtp' && r.kind === 'video',
          );
        const before = await inbound();
        let callbacks = 0;
        const tick = () => {
          callbacks++;
          handle = requestAnimationFrame(tick);
        };
        let handle = requestAnimationFrame(tick);
        const a = read();
        await new Promise((r) => setTimeout(r, 5000));
        const b = read();
        cancelAnimationFrame(handle);
        const after = await inbound();
        return {
          width: video.videoWidth,
          height: video.videoHeight,
          animationFPS: Math.round((callbacks * 1000) / (b.creationTime - a.creationTime)),
          decoded: after.framesDecoded - before.framesDecoded,
          received: after.framesReceived - before.framesReceived,
          frames: b.totalVideoFrames - a.totalVideoFrames,
          dropped: b.droppedVideoFrames - a.droppedVideoFrames,
          seconds: (b.creationTime - a.creationTime) / 1000,
          stats: document.getElementById('stats').textContent,
        };
      });
      if (!scroll && width <= 2560) Object.assign(result, await require('./pointer.cjs')(page));
      console.log(JSON.stringify({ scroll, uncapped, codec, fps, ...result }));
      assert.equal(result.width, width);
      assert(result.frames > 0);
      await page.click('#exit');
      await page.waitForTimeout(650);
    }
  } finally {
    host.stdin.end();
    if (browser) await browser.close();
  }
}
run().catch((e) => {
  console.error(e);
  process.exitCode = 1;
});
