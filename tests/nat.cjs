// Replace only the signaled candidates, leaving real ICE, DTLS, RTP and
// SCTP intact. Each loopback port rejects inbound traffic until its peer
// has sent a packet, modelling two endpoint-independent UDP mappings.
const { createSocket } = require('node:dgram');
const { once } = require('node:events');

module.exports = async function simulate(page, delay) {
  let active = true;
  const sides = [createSocket('udp4'), createSocket('udp4')];
  const close = () => {
    active = false;
    sides.forEach((s) => s.close());
  };
  const peers = [];
  try {
    await Promise.all(
      sides.map(async (socket, i) => {
        socket.on('message', (data, src) => {
          const peer = (peers[i] ??= src);
          if (peer.port !== src.port || peer.address !== src.address) return;
          const dst = peers[1 - i];
          if (!dst) return;
          const forward = () => {
            if (active) sides[1 - i].send(data, dst.port, dst.address);
          };
          if (delay) setTimeout(forward, delay);
          else forward();
        });
        socket.bind(0, '127.0.0.1');
        await once(socket, 'listening');
      }),
    );
    await page.addInitScript(
      ([hostPort, viewerPort]) => {
        function mapped(description, port) {
          if (window.bypassNat) return description;
          if (!description) return null;
          const lines = description.sdp
            .split('\r\n')
            .filter((line) => !/^a=(candidate:|end-of-candidates)/.test(line));
          const first = lines.findIndex((line) => line.startsWith('a=mid:'));
          lines.splice(
            first + 1,
            0,
            'a=candidate:123 1 udp 1694498815 127.0.0.1 ' + port + ' typ srflx raddr 0.0.0.0 rport 0',
          );
          return { type: description.type, sdp: lines.join('\r\n') };
        }
        const proto = RTCPeerConnection.prototype;
        const local = Object.getOwnPropertyDescriptor(proto, 'localDescription').get;
        const remote = proto.setRemoteDescription;
        Object.defineProperty(proto, 'localDescription', {
          get() {
            return mapped(local.call(this), viewerPort);
          },
        });
        proto.setRemoteDescription = function (d) {
          return remote.call(this, mapped(d, hostPort));
        };
      },
      sides.map((socket) => socket.address().port),
    );
    return close;
  } catch (err) {
    close();
    throw err;
  }
};
