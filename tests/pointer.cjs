// The synthetic host draws a blue pointer. Measure the decoded pixels,
// independent of the local cursor overlay. Use the same probe on both routes.
module.exports = async function pointer(page) {
  const times = await page.evaluate(async () => {
    const video = document.querySelector('video'),
      surface = document.querySelector('#surface');
    const canvas = document.createElement('canvas');
    canvas.width = canvas.height = 1;
    const ctx = canvas.getContext('2d', { willReadFrequently: true });
    const rect = video.getBoundingClientRect();
    const times = [];
    for (let i = 0; i < 15; i++) {
      const x = i % 2 === 0 ? 0.15 : 0.85,
        y = 0.4;
      const start = performance.now();
      surface.dispatchEvent(
        new PointerEvent('pointermove', {
          pointerType: 'mouse',
          clientX: rect.x + x * rect.width,
          clientY: rect.y + y * rect.height,
        }),
      );
      for (;;) {
        await new Promise((resolve, reject) => {
          const timer = setTimeout(() => reject(Error('Video stalled')), 2000);
          video.requestVideoFrameCallback(() => {
            clearTimeout(timer);
            resolve();
          });
        });
        const delta = performance.now() - start;
        ctx.drawImage(video, x * video.videoWidth, y * video.videoHeight, 1, 1, 0, 0, 1, 1);
        if (ctx.getImageData(0, 0, 1, 1).data[2] > 160) {
          times.push(delta);
          break;
        }
        if (delta > 1800) throw Error('Remote pointer not received');
      }
    }
    return times.sort((a, b) => a - b);
  });
  return {
    pointerSamples: times.length,
    pointerMedianMs: Math.round(times[Math.floor(times.length / 2)]),
    pointerMaxMs: Math.round(times.at(-1)),
  };
};
