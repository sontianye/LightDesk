// Only bundled in the standalone viewer. Never put the invitation in an HTTP
// request, WebSocket URL, topic, local storage or log.
const direct = (() => {
  const encode = (s) => new TextEncoder().encode(s);
  const hex = (bytes) => Array.from(bytes, (x) => x.toString(16).padStart(2, '0')).join('');
  const random = (n) => crypto.getRandomValues(new Uint8Array(n));
  const unbase = (s) =>
    Uint8Array.from(atob(s.replaceAll('-', '+').replaceAll('_', '/')), (c) => c.charCodeAt(0));
  const base = (bytes) =>
    btoa(String.fromCharCode(...bytes))
      .replaceAll('+', '-')
      .replaceAll('/', '_')
      .replace(/=+$/, '');
  const iceServers = [{ urls: ['stun:stun.cloudflare.com:3478', 'stun:stun.l.google.com:19302'] }];

  function gather(pc, waitForRelay) {
    if (pc.iceGatheringState === 'complete') return;
    return new Promise((resolve) => {
      const finish = () => {
        clearTimeout(timeout);
        pc.onicecandidate = null;
        resolve();
      };
      let timeout = setTimeout(finish, 2700);
      pc.onicecandidate = ({ candidate }) => {
        if (!candidate) finish();
        else if (candidate.type === (waitForRelay ? 'relay' : 'srflx')) {
          clearTimeout(timeout);
          timeout = setTimeout(finish, 120);
        }
      };
    });
  }

  async function exchange(code, offer, pc, waitForRelay, signal) {
    if (!crypto.subtle) throw Error('请在本地文件或 HTTPS 页面中打开控制端。');

    const secret = unbase(code.slice(4));
    if (base(secret) !== code.slice(4)) throw Error('连接码格式不正确，请重新复制。');
    const key = await crypto.subtle.importKey('raw', secret, 'AES-GCM', false, ['encrypt', 'decrypt']);
    const room = 'ld' + hex(new Uint8Array(await crypto.subtle.digest('SHA-256', secret)).slice(0, 16));
    const id = hex(random(16));
    const iv = random(12);
    // Gather ICE candidates concurrently with the broker connection.
    const ready = Promise.resolve(gather(pc, waitForRelay));
    const seal = async () => {
      await ready;
      const body = encode(
        Math.floor(Date.now() / 1000) + '\n' + JSON.stringify({ ...offer, sdp: pc.localDescription.sdp }),
      );
      const raw = await crypto.subtle.encrypt(
        { name: 'AES-GCM', iv, additionalData: encode('LD2|OFFER|' + id + '|' + room) },
        key,
        body,
      );
      return base(new Uint8Array([...iv, ...new Uint8Array(raw)]));
    };
    const topic = 'lightdesk/v2/' + room;
    signal.throwIfAborted();
    return rendezvous(topic, id, signal, seal, async (ciphertext) => {
      const bytes = unbase(ciphertext);
      const plaintext = await crypto.subtle.decrypt(
        {
          name: 'AES-GCM',
          iv: bytes.slice(0, 12),
          additionalData: encode('LD2|ANSWER|' + room + '|' + id),
        },
        key,
        bytes.slice(12),
      );
      return JSON.parse(new TextDecoder().decode(plaintext));
    });
  }

  // MQTT 3.1.1 over WSS, clean session, one subscription and a QoS 0 publish.
  // Authenticate the response before treating it as a WebRTC description.
  function rendezvous(topic, id, signal, seal, open) {
    const utf = (value) => [value.length >> 8, value.length & 255, ...encode(value)];
    const reply = topic + '/' + id;
    return new Promise((resolve, reject) => {
      const ws = new WebSocket('wss://broker.emqx.io:8084/mqtt', 'mqtt');
      ws.binaryType = 'arraybuffer';
      let retry;
      const timer = setTimeout(() => done(null, '连接超时，请检查连接码、两端时间和主机状态。'), 12000);
      const cancel = () => done(null, '已取消连接');
      signal.addEventListener('abort', cancel, { once: true });
      function done(answer, error) {
        signal.removeEventListener('abort', cancel);
        clearTimeout(timer);
        clearTimeout(retry);
        ws.onopen = ws.onclose = ws.onmessage = null;
        ws.close();
        if (error) reject(new Error(error));
        else resolve(answer);
      }
      function send(type, body) {
        const header = [type];
        let n = body.length;
        do {
          const digit = n % 128;
          n = Math.floor(n / 128);
          header.push(digit | (n ? 128 : 0));
        } while (n);
        ws.send(new Uint8Array([...header, ...body]));
      }
      // Pipeline CONNECT and SUBSCRIBE. Publish only after the broker
      // acknowledges our private reply subscription.
      ws.onopen = () => {
        send(0x10, [...utf('MQTT'), 4, 2, 0, 30, ...utf(id.slice(0, 22))]);
        send(0x82, [0, 1, ...utf(reply), 0]);
      };
      ws.onclose = () => done(null, '无法连接信令服务，请检查网络。');
      let buffer = new Uint8Array();
      ws.onmessage = async (e) => {
        if (e.data.byteLength + buffer.length > 98304) return done(null, '信令过长');
        buffer = new Uint8Array([...buffer, ...new Uint8Array(e.data)]);
        while (buffer.length >= 2) {
          const type = buffer[0];
          let i = 1,
            len = 0;
          do {
            if (i >= buffer.length) return;
            if (i > 4) return done(null, '信令格式错误');
            len += (buffer[i] & 127) * 128 ** (i - 1);
          } while (buffer[i++] & 128);
          if (buffer.length < i + len) return;
          const packet = buffer.subarray(i, i + len);
          buffer = buffer.slice(i + len);
          if (type === 0x20 && packet[1] !== 0) return done(null, '信令服务拒绝连接。');
          else if (type === 0x90 && packet[2] === 0) {
            try {
              const sealed = await seal();
              if (ws.readyState !== WebSocket.OPEN) return;
              const packet = [...utf(topic), ...encode(id + '.' + sealed)];
              send(0x30, packet);
              retry = setTimeout(() => {
                if (ws.readyState === WebSocket.OPEN) send(0x30, packet);
              }, 2500);
            } catch {
              done(null, '无法加密连接信息，请重试。');
            }
          } else if (type === 0x30) {
            const offset = 2 + (packet[0] << 8) + packet[1];
            if (new TextDecoder().decode(packet.slice(2, offset)) !== reply) continue;
            try {
              const answer = await open(new TextDecoder().decode(packet.slice(offset)));
              done(answer, answer.error);
            } catch {
              /* Ignore unauthenticated traffic. */
            }
          }
        }
      };
    });
  }
  return { iceServers, exchange };
})();
