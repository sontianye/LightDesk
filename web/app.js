'use strict';
const $ = (id) => document.getElementById(id);
const surface = $('surface'),
  video = document.querySelector('video');
const online = typeof direct !== 'undefined';
const local = location.hostname === '127.0.0.1' || location.hostname === 'localhost';
const clamp = (x, low = 0, high = 1) => Math.min(high, Math.max(low, x));
let session, notifyTimer, recovery;
$('relay').hidden = !online;
$('width').onchange = () => {
  const large = Number($('width').value) > 2560;
  if (large && $('fps').value === '120') $('fps').value = '60';
  $('fps').querySelector('[value="120"]').disabled = large;
};
$('host').textContent = online ? '公网直连 · 无需 VPN' : local ? '本机 · ' + location.host : location.host;
$('key').value = location.hash.slice(1);
$('keyField').hidden = !!$('key').value;
if (location.hash) history.replaceState(null, '', location.pathname);

function notice(message) {
  $('notice').textContent = message;
  clearTimeout(notifyTimer);
  notifyTimer = setTimeout(() => ($('notice').textContent = ''), 2800);
}

function send(t, fields = {}) {
  const ch = t === 'move' && session?.motion?.readyState === 'open' ? session.motion : session?.channel;
  if (ch?.readyState !== 'open') return;
  if (session.paused && !['ping', 'reset', 'bye'].includes(t)) return;
  if (t === 'move' && ch.bufferedAmount > 2048) return;
  if (['move', 'button', 'reset'].includes(t)) fields = { ...fields, seq: ++session.seq };
  if (['button', 'wheel', 'key', 'text'].includes(t)) session.detail?.changed();
  ch.send(JSON.stringify({ t, ...fields }));
}

function busy(message) {
  $('connect').disabled = Boolean(message);
  $('connect').querySelector('span').textContent = message || '连接桌面';
  $('cancel').hidden = !message;
  for (const el of $('join').querySelectorAll('input,select')) el.disabled = Boolean(message);
}

function disconnect(message = '') {
  clearTimeout(recovery?.timer);
  recovery = null;
  if (session) {
    release();
    send('bye');
    clearInterval(session.timer);
    clearTimeout(session.timeout);
    session.detail?.stop();
    clearTimeout(session.grace);
    clearTimeout(session.stable);
    const closing = session;
    session = null;
    closing.abort.abort();
    closing.pc.close();
  }
  video.srcObject = null;
  video.onplaying = null;
  $('text').value = '';
  setPad(false);
  $('tools').hidden = $('session').hidden = true;
  fitKeyboard();
  $('keyboard').setAttribute('aria-pressed', 'false');
  $('home').hidden = false;
  busy();
  $('stats').textContent = '';
  $('notice').textContent = '';
  delete $('mode').dataset.path;
  $('mode').removeAttribute('title');
  $('stats').removeAttribute('title');
  $('error').textContent = message;
  if (document.fullscreenElement) document.exitFullscreen().catch(() => {});
}

// Only resume sessions that have already played authenticated video. Never
// persist an invitation, replay input or silently switch to another host.
const backoff = [600, 1600, 3500, 7000, 10000];
function interrupted(s, reason) {
  if (s !== session) return;
  const retry = s.resume;
  if (!retry || retry.attempt >= backoff.length || Date.now() > retry.until) return disconnect(reason);
  if (s.ready) {
    retry.view = { zoom, panX, panY, trackpad };
    if (!retry.attempt) retry.until = Date.now() + 60000;
  }
  disconnect();
  recovery = retry;
  const delay = backoff[retry.attempt++];
  busy('网络中断，准备重连 · ' + retry.attempt + '/' + backoff.length);
  retry.timer = setTimeout(resume, delay);
}

function resume() {
  if (!recovery || session) return;
  clearTimeout(recovery.timer);
  if (Date.now() >= recovery.until) return disconnect('重连超时，请检查网络。');
  if (document.hidden || (online && !navigator.onLine)) {
    busy('等待恢复连接…');
    recovery.timer = setTimeout(resume, 1000);
    return;
  }
  const retry = recovery;
  recovery = null;
  connect(retry);
}
window.addEventListener('online', resume);
$('cancel').onclick = () => disconnect();

// Fast decrease on sustained packet loss, slow recovery on clean samples.
// Do not treat an unchanged (and therefore quiet) desktop as congestion.
function adapt(s, r) {
  if (!s.last || !s.auto) return;
  const lost = Math.max(0, r.packetsLost - s.last.packetsLost);
  const total = r.packetsReceived - s.last.packetsReceived + lost;
  if (total < 20) return;
  const before = s.budget;
  if (lost / total > 0.025) {
    s.clean = 0;
    s.budget = Math.max(2, Math.floor(s.budget * 0.7));
  } else if (lost === 0 && ++s.clean >= 4) {
    s.clean = 0;
    s.budget = Math.min(s.max, s.budget + 1);
  } else if (lost) s.clean = 0;
  if (s.budget !== before) send('budget', { mbps: s.budget });
}

async function stats(s) {
  if (s !== session) return;
  if (s.channel.readyState !== 'open') return interrupted(s, '控制通道已断开。');
  s.sent = performance.now();
  send('ping');
  if (performance.now() - s.pong > 9000) return interrupted(s, '主机没有响应，请重新连接。');
  const reports = await s.pc.getStats().catch(() => null);
  if (!reports) return;
  if (s !== session) return;
  if (online) {
    const transport = [...reports.values()].find(
      (r) => r.type === 'transport' && r.selectedCandidatePairId,
    );
    const selected = reports.get(transport?.selectedCandidatePairId);
    if (selected) {
      const endpoints = [selected.localCandidateId, selected.remoteCandidateId].map(
        (id) => reports.get(id)?.candidateType,
      );
      const path = endpoints.some((x) => !x)
        ? '路径未知'
        : endpoints.includes('relay')
          ? '中继'
          : endpoints.every((x) => x === 'host')
            ? '本地直连'
            : 'ICE 直连';
      $('mode').title = path + ' · ' + endpoints.join(' / ');
      $('mode').dataset.path = path;
    }
  }
  for (const r of reports.values()) {
    if (r.type !== 'inbound-rtp' || !r.frameWidth) continue;
    const fps = r.framesPerSecond ?? 0;
    const quality = video.getVideoPlaybackQuality?.();
    if (quality && s.quality) {
      const played = quality.totalVideoFrames - quality.droppedVideoFrames;
      const last = s.quality.totalVideoFrames - s.quality.droppedVideoFrames;
      s.rendered = Math.max(
        0,
        Math.round(((played - last) * 1000) / Math.max(1, quality.creationTime - s.quality.creationTime)),
      );
    }
    s.quality = quality;
    const rate = s.last
      ? ((r.bytesReceived - s.last.bytesReceived) * 0.008) / Math.max(1, r.timestamp - s.last.timestamp)
      : null;
    adapt(s, r);
    s.last = r;
    const codec = reports.get(r.codecId)?.mimeType.split('/')[1] || '';
    const size = r.frameWidth + '×' + r.frameHeight;
    const delay = s.rtt ? Math.round(s.rtt) + ' ms' : '';
    const still = !$('detail').hidden;
    const display = still ? '高清静帧' : (s.rendered ?? fps) + ' FPS';
    $('stats').textContent =
      innerWidth < 640
        ? [
            innerWidth >= 375 && $('mode').dataset.path,
            innerWidth >= 375 && r.frameHeight + 'p',
            still ? '高清' : (s.rendered ?? fps) + 'fps',
            innerWidth >= 360 && delay,
          ]
            .filter(Boolean)
            .join(' ')
        : [
            $('mode').dataset.path,
            size,
            codec,
            display,
            rate === null ? '' : rate.toFixed(1) + ' Mbps',
            delay,
          ]
            .filter(Boolean)
            .join('  ·  ');
    $('stats').title = size + ' ' + codec + ' · 接收 ' + fps + ' FPS · 控制通道往返 ' + delay;
  }
}

async function localExchange(key, offer, signal) {
  const res = await fetch('/connect', {
    signal,
    method: 'POST',
    headers: { 'X-LightDesk-Key': key },
    body: JSON.stringify(offer),
  });
  if (res.status === 401) {
    $('keyField').hidden = false;
    throw new DOMException('邀请链接无效或已过期', 'NotAllowedError');
  }
  if (!res.ok) throw Error(await res.text());
  return res.json();
}

$('join').onsubmit = (event) => {
  event.preventDefault();
  if (!session && !recovery) connect();
};

async function connect(retry) {
  const key = $('key').value.trim();
  if (retry && retry.key !== key) return disconnect('连接码已更改，请手动连接。');
  $('error').textContent = '';
  if (online && !/^LD2-[A-Za-z0-9_-]{43}$/.test($('key').value.trim())) {
    $('keyField').hidden = false;
    return disconnect('请粘贴主机生成的完整 LD2 连接码。');
  }
  if (!window.RTCPeerConnection) return disconnect('此浏览器未启用 WebRTC，请使用兼容浏览器或 HTTPS。');
  const width = Number($('width').value),
    fps = Number($('fps').value);
  const mbps = Number($('mbps').value) || { 1280: 4, 1920: 8, 2560: 12, 3840: 24, 5120: 40 }[width];
  const iceServers = online ? [...direct.iceServers] : [];
  if (online && $('turn').value.trim()) {
    const urls = $('turn').value.trim();
    if (!/^turns?:[^/\s@]+$/.test(urls)) return disconnect('请输入 turn: 或 turns: 地址。');
    iceServers.push({ urls, username: $('turnUser').value, credential: $('turnPass').value });
  }
  let pc;
  try {
    pc = new RTCPeerConnection({ iceServers });
  } catch {
    return disconnect('无法创建 WebRTC 会话，请检查浏览器和 TURN 设置。');
  }
  const channel = pc.createDataChannel('desk');
  const s = (session = {
    pc,
    abort: new AbortController(),
    resume: retry,
    channel,
    motion: pc.createDataChannel('motion', { ordered: false, maxRetransmits: 0 }),
    seq: 0,
    pong: performance.now(),
    auto: $('mbps').value === '0',
    max: mbps,
    budget: mbps,
    clean: 0,
  });
  busy(retry ? '正在恢复连接…' : '正在建立连接…');
  s.timeout = setTimeout(
    () => {
      interrupted(s, '未收到画面，请检查主机录屏权限、桌面会话和网络。');
    },
    retry ? Math.min(16000, Math.max(1, retry.until - Date.now())) : 60000,
  );
  channel.onopen = () => {
    if (s !== session) return;
    s.sent = s.pong = performance.now();
    send('ping');
    s.timer = setInterval(() => stats(s), 1000);
  };
  channel.binaryType = 'arraybuffer';
  channel.onmessage = (e) => {
    if (s !== session) return;
    if (e.data instanceof ArrayBuffer) return s.detail?.receive(e.data);
    if (e.data === 'pong') {
      s.pong = performance.now();
      s.rtt = s.pong - s.sent;
    }
  };
  channel.onclosing = channel.onclose = () => {
    interrupted(s, '会话已结束，请检查主机权限和网络后重连。');
  };
  pc.onconnectionstatechange = () => {
    if (s !== session) return;
    clearTimeout(s.grace);
    if (s.paused && pc.connectionState === 'connected') {
      s.paused = false;
      release();
      send('refresh');
      notice('连接已恢复');
    }
    if (pc.connectionState === 'disconnected') {
      s.paused = true;
      notice('网络中断，输入已暂停');
      release();
      s.grace = setTimeout(() => interrupted(s, '网络已断开。'), 2500);
    }
    if (pc.connectionState === 'failed')
      interrupted(
        s,
        online
          ? '直连失败。请切换 Wi-Fi 或移动网络，检查 UDP 是否可用。'
          : '连接失败，请确认两端可以通过私网互通。',
      );
  };
  pc.ontrack = (e) => {
    if (s !== session) return;
    if ('jitterBufferTarget' in e.receiver) e.receiver.jitterBufferTarget = 0;
    video.onplaying = () => {
      if (session !== s || s.ready) return;
      s.ready = true;
      if ($('autoRetry').checked) {
        s.resume = retry || { key, attempt: 0, until: Infinity };
        if (retry)
          s.stable = setTimeout(() => {
            retry.attempt = 0;
            retry.until = Infinity;
          }, 10000);
      }
      if (s.canSharpen && video.requestVideoFrameCallback && window.createImageBitmap)
        s.detail = stillLayer(video, $('detail'), (id) => send('detail', { id }));
      clearTimeout(s.timeout);
      $('home').hidden = true;
      $('session').hidden = false;
      $('mode').textContent = { View: '仅查看', Control: '远程控制', Demo: '演示' }[s.mode];
      $('keyboard').hidden = !s.canInput;
      $('pad').hidden = !s.canInput || !navigator.maxTouchPoints;
      shortcuts(s.os);
      resetView();
      if (retry) {
        ({ zoom, panX, panY } = retry.view);
        layout();
        notice('连接已恢复');
      }
      setPad(Boolean(retry?.view?.trackpad));
      surface.focus();
      if (!retry && navigator.maxTouchPoints) notice('单指点击或拖动 · 双指滚动或缩放');
    };
    video.srcObject = new MediaStream([e.track]);
    video.play().catch(() => {
      if (s === session) disconnect('浏览器阻止了视频播放。');
    });
  };
  try {
    pc.addTransceiver('video', { direction: 'recvonly' });
    await pc.setLocalDescription(await pc.createOffer());
    if (s !== session) return;
    if (online) busy('正在验证连接码…');
    const sdp = pc.localDescription.sdp;
    const hevc = $('codec').value !== 'H.264' && / H265\/90000/i.test(sdp);
    if (!hevc && (width > 3840 || $('codec').value === 'H.265'))
      throw Error('此设备无法接收 H.265，请选择 4K 或以下分辨率和 H.264。');
    const offer = { sdp, width, fps, mbps, hevc };
    const signal = s.abort.signal;
    const answer = online
      ? await direct.exchange(key, offer, pc, iceServers.length > 1, signal)
      : await localExchange(key, offer, signal);
    if (s !== session) return;
    $('connect').querySelector('span').textContent = '正在连接桌面…';
    s.canSharpen = answer.detail && $('sharpen').checked;
    s.mode = answer.mode;
    s.canInput = answer.mode !== 'View';
    s.os = answer.os;
    await pc.setRemoteDescription({ type: 'answer', sdp: answer.sdp });
  } catch (err) {
    if (s === session) {
      if (online) $('keyField').hidden = false;
      if (err.name === 'NotAllowedError') disconnect(err.message);
      else interrupted(s, err.message);
    }
  }
}

$('exit').onclick = () => disconnect();
window.addEventListener('pagehide', () => disconnect());
window.addEventListener('blur', release);
document.addEventListener('visibilitychange', () => {
  session?.detail?.changed();
  if (document.hidden) release();
  else if (session?.ready) send('refresh');
  else resume();
});

let zoom = 1,
  panX = 0,
  panY = 0;
function layout() {
  if (!video.videoWidth) return;
  const w = surface.clientWidth,
    h = surface.clientHeight;
  const scale = zoom * Math.min(w / video.videoWidth, h / video.videoHeight);
  const vw = video.videoWidth * scale,
    vh = video.videoHeight * scale;
  const maxX = Math.max(0, (vw - w) / 2),
    maxY = Math.max(0, (vh - h) / 2);
  panX = clamp(panX, -maxX, maxX);
  panY = clamp(panY, -maxY, maxY);
  Object.assign(video.style, {
    width: vw + 'px',
    height: vh + 'px',
    left: (w - vw) / 2 + panX + 'px',
    top: (h - vh) / 2 + panY + 'px',
  });
  $('detail').style.cssText = video.style.cssText;
  if (trackpad) pointer(padPoint);
  $('magnify').querySelector('span').textContent = Math.round(zoom * 100) + '%';
}
function resetView() {
  zoom = 1;
  panX = panY = 0;
  $('cursor').hidden = !trackpad;
  if (trackpad) padPoint = { x: 0.5, y: 0.5 };
  layout();
}
function scaleAt(value, x = 0, y = 0) {
  const next = clamp(value, 1, 5);
  panX = x - ((x - panX) * next) / zoom;
  panY = y - ((y - panY) * next) / zoom;
  zoom = next;
  layout();
}
new ResizeObserver(layout).observe(surface);
video.onresize = layout;
$('magnify').onclick = () => {
  if (zoom > 1) resetView();
  else scaleAt(2);
  surface.focus();
};
$('full').hidden = !document.fullscreenEnabled;
$('full').onclick = async () => {
  if (document.fullscreenElement) await document.exitFullscreen();
  else await $('session').requestFullscreen();
  surface.focus();
};

// Coordinates are normalized within the video, excluding letterboxing.
function position(e, clip = false) {
  const r = video.getBoundingClientRect();
  if (!r.width || !r.height) return;
  const x = (e.clientX - r.left) / r.width,
    y = (e.clientY - r.top) / r.height;
  if (!clip && (x < 0 || x > 1 || y < 0 || y > 1)) return;
  return { x: clamp(x), y: clamp(y) };
}
function pointer(at) {
  const cursor = $('cursor');
  cursor.hidden = false;
  cursor.style.left = video.offsetLeft + at.x * video.offsetWidth + 'px';
  cursor.style.top = video.offsetTop + at.y * video.offsetHeight + 'px';
}
// Use the whole touch surface, including the letterbox bars.
let trackpad = false,
  padPoint;
function setPad(enabled) {
  trackpad = enabled;
  $('pad').setAttribute('aria-pressed', String(enabled));
  $('session').toggleAttribute('data-pad', enabled);
  $('cursor').hidden = !enabled;
  if (enabled) {
    const r = surface.getBoundingClientRect();
    padPoint = position({ clientX: r.left + r.width / 2, clientY: r.top + r.height / 2 }, true);
    pointer(padPoint);
  }
}
$('pad').onclick = () => {
  release();
  setPad(!trackpad);
  notice(trackpad ? '滑动移指针 · 轻点单击 · 长按拖动' : '单指直接点按 · 双指滚动或缩放');
  surface.focus();
};
function slide(dx, dy) {
  const gain = clamp(Math.hypot(dx, dy) / 6, 0.6, 2.6);
  const w = video.offsetWidth,
    h = video.offsetHeight;
  padPoint = {
    x: clamp(padPoint.x + (dx * gain) / Math.min(w, surface.clientWidth)),
    y: clamp(padPoint.y + (dy * gain) / Math.min(h, surface.clientHeight)),
  };
  if (zoom > 1) {
    const x = video.offsetLeft + padPoint.x * w,
      y = video.offsetTop + padPoint.y * h;
    panX += clamp(x, 20, surface.clientWidth - 20) - x;
    panY += clamp(y, 20, surface.clientHeight - 20) - y;
    layout();
  }
  pointer(padPoint);
  move(padPoint);
}
let pendingMove,
  moveTimer,
  nextMove = 0,
  drag,
  tapTime = 0,
  tapPos;
// Send the first change immediately. During a burst, retain only the newest
// coordinates and cap the event rate independently of display refresh.
function move(at) {
  pendingMove = at;
  if (moveTimer) return;
  const flush = () => {
    moveTimer = 0;
    if (!pendingMove) return;
    send('move', pendingMove);
    nextMove = performance.now() + 8;
    pendingMove = null;
  };
  const wait = nextMove - performance.now();
  if (wait <= 0) flush();
  else moveTimer = setTimeout(flush, wait);
}
function button(at, btn, down) {
  pendingMove = null;
  const now = performance.now();
  if (down) {
    const twice =
      tapPos &&
      now - tapTime < 420 &&
      Math.hypot(at.x - tapPos.x, at.y - tapPos.y) < 0.012 &&
      btn === tapPos.button;
    drag = { button: btn, count: twice ? 2 : 1 };
    tapPos = { ...at, button: btn };
    tapTime = twice ? 0 : now;
  }
  if (drag) send('button', { ...at, ...drag, down });
  if (!down) drag = null;
}
function release() {
  clearTimeout(moveTimer);
  nextMove = moveTimer = 0;
  drag = pendingMove = null;
  touches.clear();
  gesture = null;
  send('reset');
}
surface.oncontextmenu = (e) => e.preventDefault();
surface.onwheel = (e) => {
  e.preventDefault();
  const factor = e.deltaMode ? 16 : 1,
    at = position(e);
  if (e.ctrlKey)
    scaleAt(
      zoom * Math.exp(-e.deltaY * 0.01),
      e.offsetX - surface.clientWidth / 2,
      e.offsetY - surface.clientHeight / 2,
    );
  else if (zoom > 1 && e.altKey) {
    panX -= e.deltaX;
    panY -= e.deltaY;
    layout();
  } else if (session?.canInput && at)
    send('wheel', { ...at, dx: e.deltaX * factor, dy: e.deltaY * factor });
};

const touches = new Map();
let gesture;
function pair() {
  const [a, b] = [...touches.values()];
  const box = surface.getBoundingClientRect();
  return {
    x: (a.clientX + b.clientX - box.left - box.right) / 2,
    y: (a.clientY + b.clientY - box.top - box.bottom) / 2,
    dist: Math.max(1, Math.hypot(a.clientX - b.clientX, a.clientY - b.clientY)),
  };
}
surface.onpointerdown = (e) => {
  surface.focus();
  surface.setPointerCapture(e.pointerId);
  const at = position(e);
  if (e.pointerType !== 'touch') {
    if (session?.canInput && at) button(at, e.button, true);
    return;
  }
  touches.set(e.pointerId, e);
  if (touches.size === 1) gesture = { start: e, at: trackpad ? padPoint : at, time: performance.now() };
  if (touches.size > 2) {
    release();
    return;
  }
  if (touches.size === 2) {
    if (drag) button(trackpad ? padPoint : position(gesture?.start || e, true), 0, false);
    const initial = pair();
    gesture = { pair: initial, initial };
  }
};
surface.onpointermove = (e) => {
  const at = position(e, true);
  if (!at) return;
  if (e.pointerType !== 'touch') {
    $('cursor').hidden = true;
    if (session?.canInput && (drag || position(e))) move(at);
    return;
  }
  if (!gesture || !touches.has(e.pointerId)) return;
  const prev = touches.get(e.pointerId);
  touches.set(e.pointerId, e);
  if (touches.size === 2 && gesture.pair) {
    const a = gesture.pair,
      b = pair();
    const start = gesture.initial;
    const distance = Math.abs(b.dist - start.dist);
    const drift = Math.hypot(b.x - start.x, b.y - start.y);
    if (!gesture.kind) {
      if (distance < 10 && drift < 5) return;
      gesture.kind = distance > drift * 1.5 || (zoom > 1 && !trackpad) ? 'pinch' : 'scroll';
    }
    if (gesture.kind === 'pinch') {
      scaleAt((zoom * b.dist) / a.dist, a.x, a.y);
      panX += b.x - a.x;
      panY += b.y - a.y;
      layout();
    } else if (session?.canInput)
      send('wheel', { ...(trackpad ? padPoint : at), dx: (a.x - b.x) * 2, dy: (a.y - b.y) * 2 });
    gesture.pair = b;
  } else if (gesture.start && gesture.at && session?.canInput) {
    if (!gesture.moved) {
      if (Math.hypot(e.clientX - gesture.start.clientX, e.clientY - gesture.start.clientY) <= 5) return;
      gesture.moved = true;
      if (!trackpad || performance.now() - gesture.time > 350) button(gesture.at, 0, true);
    }
    if (trackpad) return slide(e.clientX - prev.clientX, e.clientY - prev.clientY);
    if (drag) {
      move(at);
      pointer(at);
    }
  }
};
surface.onpointerup = (e) => {
  const at = e.pointerType === 'touch' && trackpad ? padPoint : position(e, true);
  if (e.pointerType === 'touch') {
    touches.delete(e.pointerId);
    if (gesture?.at && session?.canInput && at) {
      pointer(at);
      if (!drag && !gesture.moved) button(at, performance.now() - gesture.time > 550 ? 2 : 0, true);
    }
    gesture = null;
  }
  if (drag && at) button(at, e.button, false);
};
surface.onpointercancel = release;

function key(code, down) {
  send('key', { code, down });
}
surface.onkeydown = surface.onkeyup = (e) => {
  if (!session?.canInput || e.isComposing) return;
  e.preventDefault();
  key(e.code, e.type === 'keydown');
  if (e.type === 'keyup' && e.code.startsWith('Meta')) send('reset');
};
surface.onblur = release;
$('keyboard').onclick = () => {
  $('tools').hidden = !$('tools').hidden;
  $('keyboard').setAttribute('aria-pressed', String(!$('tools').hidden));
  fitKeyboard();
  if ($('tools').hidden) surface.focus();
  else $('text').focus();
};
$('compose').onsubmit = (e) => {
  e.preventDefault();
  if (session?.paused || session?.channel.readyState !== 'open') return notice('连接中断，文字尚未发送');
  if ($('text').value) send('text', { text: $('text').value });
  $('text').value = '';
  $('text').focus();
};
function shortcuts(os) {
  const mod = os === 'macos' ? 'MetaLeft' : 'ControlLeft';
  const labels = {
    Esc: ['Escape'],
    Tab: ['Tab'],
    '↵': ['Enter'],
    '⌫': ['Backspace'],
    '←': ['ArrowLeft'],
    '↑': ['ArrowUp'],
    '↓': ['ArrowDown'],
    '→': ['ArrowRight'],
  };
  for (const name of ['A', 'C', 'V', 'Z', 'S'])
    labels[(os === 'macos' ? '⌘' : 'Ctrl+') + name] = [mod, 'Key' + name];
  $('shortcuts').replaceChildren();
  for (const [name, codes] of Object.entries(labels)) {
    const btn = document.createElement('button');
    btn.textContent = name;
    btn.onclick = () => {
      codes.forEach((code) => key(code, true));
      [...codes].reverse().forEach((code) => key(code, false));
    };
    $('shortcuts').append(btn);
  }
}

// Keep the compose bar above the mobile keyboard.
function fitKeyboard() {
  const viewport = window.visualViewport;
  const editing = viewport && !$('tools').hidden;
  $('session').style.height = editing ? viewport.height + 'px' : '';
  $('session').style.top = editing ? viewport.offsetTop + 'px' : '';
}
window.visualViewport?.addEventListener('resize', fitKeyboard);
window.visualViewport?.addEventListener('scroll', fitKeyboard);
