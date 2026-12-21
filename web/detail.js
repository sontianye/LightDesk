// Only ask for a still when decoded video has gone quiet. The request ID
// expires as soon as a new frame arrives, even during asynchronous PNG decode.
function stillLayer(video, canvas, request) {
  let timer,
    callback,
    pending,
    serial = 0,
    stopped = false,
    next = 0,
    due = 0;
  function clear() {
    pending = null;
    if (!canvas.hidden) {
      canvas.hidden = true;
      canvas.width = canvas.height = 0;
    }
  }
  // Reuse a single timeout during a burst instead of allocating one per frame.
  function idle() {
    timer = null;
    if (stopped || document.hidden) return;
    const wait = Math.max(next, due) - performance.now();
    if (wait > 1) {
      timer = setTimeout(idle, wait);
      return;
    }
    pending = { id: ++serial, bytes: 0, parts: [] };
    next = performance.now() + 900;
    request(serial);
  }
  function changed() {
    clear();
    due = performance.now() + 550;
    if (!timer && !stopped && !document.hidden) timer = setTimeout(idle, 550);
  }
  function frame() {
    changed();
    if (!stopped) callback = video.requestVideoFrameCallback(frame);
  }
  async function receive(data) {
    const p = pending;
    if (!p || data.byteLength <= 8) return;
    const header = new DataView(data);
    if (header.getUint32(0) !== p.id) return;
    const total = header.getUint32(4);
    p.bytes += data.byteLength - 8;
    if (total > 1536 * 1024 || p.bytes > total) return clear();
    p.parts.push(new Uint8Array(data, 8));
    if (p.bytes !== total) return;
    let image;
    try {
      image = await createImageBitmap(new Blob(p.parts, { type: 'image/png' }));
      if (pending !== p || image.width !== video.videoWidth || image.height !== video.videoHeight) return;
      canvas.width = image.width;
      canvas.height = image.height;
      canvas.getContext('2d', { alpha: false }).drawImage(image, 0, 0);
      canvas.hidden = false;
    } catch {
      // The live video remains usable if the optional image cannot be decoded.
    } finally {
      image?.close();
      if (pending === p) pending = null;
    }
  }
  function stop() {
    stopped = true;
    clearTimeout(timer);
    video.cancelVideoFrameCallback(callback);
    clear();
  }
  frame();
  return { changed, receive, stop };
}
