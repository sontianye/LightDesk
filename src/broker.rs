// Small clean-session MQTT client. No retention, QoS 0, fresh session ID.
// Broker traffic carries only authenticated ciphertext and routing identifiers.
use crate::Result;
use bytes::BytesMut;
use mqttbytes::{
    QoS::AtMostOnce,
    v4::{self, Connect, ConnectReturnCode, Packet, Publish, Subscribe, SubscribeReasonCode},
};

use std::{
    io::{ErrorKind, Read, Write},
    net::{TcpStream, ToSocketAddrs},
    time::{Duration, Instant},
};

const BROKER: &str = "broker.emqx.io";
const LIMIT: usize = 98_304;

#[cfg(target_vendor = "apple")]
type Tls = native_tls::TlsStream<TcpStream>;

#[cfg(target_vendor = "apple")]
fn connect_tls(tcp: TcpStream) -> Result<Tls> {
    Ok(native_tls::TlsConnector::new()?.connect(BROKER, tcp)?)
}

#[cfg(not(target_vendor = "apple"))]
type Tls = rustls::StreamOwned<rustls::ClientConnection, TcpStream>;

#[cfg(not(target_vendor = "apple"))]
fn connect_tls(tcp: TcpStream) -> Result<Tls> {
    use rustls::{ClientConfig, ClientConnection, RootCertStore};
    let roots = RootCertStore::from_iter(webpki_roots::TLS_SERVER_ROOTS.iter().cloned());
    let cfg = ClientConfig::builder()
        .with_root_certificates(roots)
        .with_no_client_auth();
    let tls = ClientConnection::new(cfg.into(), BROKER.try_into()?)?;
    Ok(Tls::new(tls, tcp))
}

pub struct Broker {
    stream: Tls,
    buffer: BytesMut,
    beat: Instant,
    last: Instant,
    topic: String,
}

fn packet(err: mqttbytes::Error) -> std::io::Error {
    std::io::Error::other(err.to_string())
}

impl Broker {
    pub fn join(topic: String, id: String) -> Result<Self> {
        let timeout = Duration::from_secs(5);
        let tcp = (BROKER, 8883)
            .to_socket_addrs()?
            .find_map(|a| TcpStream::connect_timeout(&a, Duration::from_secs(2)).ok())
            .ok_or("MQTT unreachable")?;
        tcp.set_read_timeout(Some(timeout))?;
        tcp.set_write_timeout(Some(timeout))?;
        tcp.set_nodelay(true)?;
        let stream = connect_tls(tcp)?;
        let mut client = Self {
            stream,
            buffer: BytesMut::new(),
            beat: Instant::now(),
            last: Instant::now(),
            topic,
        };
        let mut msg = BytesMut::new();
        let mut connect = Connect::new(id);
        connect.keep_alive = 45;
        connect.write(&mut msg).map_err(packet)?;
        let mut sub = Subscribe::new(&client.topic, AtMostOnce);
        sub.pkid = 1;
        sub.write(&mut msg).map_err(packet)?;
        client.send(&msg)?;
        if !matches!(client.read()?, Some(Packet::ConnAck(a)) if a.code == ConnectReturnCode::Success)
        {
            return Err("MQTT login failed".into());
        }
        let success = [SubscribeReasonCode::Success(AtMostOnce)];
        if !matches!(client.read()?, Some(Packet::SubAck(a)) if a.return_codes == success) {
            return Err("MQTT subscription failed".into());
        }
        client
            .stream
            .get_ref()
            .set_read_timeout(Some(Duration::from_secs(1)))?;
        Ok(client)
    }

    fn send(&mut self, data: &[u8]) -> Result<()> {
        self.stream.write_all(data)?;
        self.stream.flush()?;
        Ok(())
    }

    fn read(&mut self) -> Result<Option<Packet>> {
        let mut buf = [0; 8192];
        loop {
            match v4::read(&mut self.buffer, LIMIT) {
                Ok(p) => {
                    self.last = Instant::now();
                    return Ok(Some(p));
                }
                Err(mqttbytes::Error::InsufficientBytes(_)) => {}
                Err(e) => return Err(packet(e).into()),
            }
            match self.stream.read(&mut buf) {
                Ok(0) => return Err("broker disconnected".into()),
                Ok(n) => self.buffer.extend_from_slice(&buf[..n]),
                Err(e) if matches!(e.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut) => {
                    return Ok(None);
                }
                Err(e) => return Err(e.into()),
            }
        }
    }

    pub fn poll(&mut self) -> Result<Option<String>> {
        if self.last.elapsed() > Duration::from_secs(50) {
            return Err("broker heartbeat timeout".into());
        }
        if self.beat.elapsed() > Duration::from_secs(20) {
            self.send(&[0xc0, 0])?;
            self.beat = Instant::now();
        }
        Ok(match self.read()? {
            Some(Packet::Publish(p)) if p.topic == self.topic && !p.retain => {
                String::from_utf8(p.payload.to_vec()).ok()
            }
            _ => None,
        })
    }

    pub fn publish(&mut self, topic: String, ciphertext: String) -> Result<()> {
        let mut packet_bytes = BytesMut::new();
        Publish::new(topic, AtMostOnce, ciphertext)
            .write(&mut packet_bytes)
            .map_err(packet)?;
        self.send(&packet_bytes)
    }
}
