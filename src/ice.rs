// ICE connectivity checks belong to str0m. The one job here is discovering
// all usable routes and mappings of the same media socket used by the peer.
use std::{
    io,
    net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr, ToSocketAddrs, UdpSocket},
    time::{Duration, Instant},
};

const SERVERS: [&str; 2] = ["stun.cloudflare.com:3478", "stun.l.google.com:19302"];
const COOKIE: u32 = 0x2112_a442;

use str0m::{
    Candidate, Input, Rtc,
    net::{Protocol, Receive},
};

pub struct Routes {
    local: Vec<SocketAddr>,
    mapped: Vec<SocketAddr>,
    dual: bool,
}

impl Routes {
    pub fn candidates(&self, rtc: &mut Rtc) -> crate::Result<()> {
        for &local in &self.local {
            rtc.add_local_candidate(Candidate::host(local, "udp")?);
            for &addr in &self.mapped {
                if addr.is_ipv4() == local.is_ipv4() && addr != local {
                    rtc.add_local_candidate(Candidate::server_reflexive(addr, local, "udp")?);
                }
            }
        }
        Ok(())
    }

    pub fn wire(&self, addr: SocketAddr) -> SocketAddr {
        if self.dual
            && let IpAddr::V4(ip) = addr.ip()
        {
            return (ip.to_ipv6_mapped(), addr.port()).into();
        }
        addr
    }

    pub fn wake(&self) -> SocketAddr {
        self.wire(self.local[0])
    }

    pub fn send(&self, socket: &UdpSocket, bytes: &[u8], addr: SocketAddr) -> io::Result<()> {
        // An unreachable family must not terminate ICE checks on the other route.
        match socket.send_to(bytes, self.wire(addr)) {
            Err(e)
                if !matches!(
                    e.kind(),
                    io::ErrorKind::NetworkUnreachable
                        | io::ErrorKind::HostUnreachable
                        | io::ErrorKind::AddrNotAvailable
                        | io::ErrorKind::ConnectionRefused
                        | io::ErrorKind::WouldBlock
                ) =>
            {
                Err(e)
            }
            _ => Ok(()),
        }
    }
}

pub fn bind(ip: Ipv4Addr, direct: bool) -> io::Result<(UdpSocket, Routes)> {
    let (socket, routes) = if direct {
        gather()?
    } else {
        let socket = UdpSocket::bind((ip, 0))?;
        let addr = socket.local_addr()?;
        (
            socket,
            Routes {
                local: vec![addr],
                mapped: vec![],
                dual: false,
            },
        )
    };
    // A 5K keyframe can burst well beyond the default UDP receive buffer.
    let _ = socket2::SockRef::from(&socket).set_recv_buffer_size(2 * 1024 * 1024);
    Ok((socket, routes))
}

fn canonical(addr: SocketAddr) -> SocketAddr {
    SocketAddr::new(addr.ip().to_canonical(), addr.port())
}

// A one-byte datagram from this same socket wakes the loop for local work.
pub fn receive(
    socket: &UdpSocket,
    routes: &Routes,
    rtc: &mut Rtc,
    buf: &mut [u8],
    deadline: Instant,
) -> crate::Result<()> {
    let wait = deadline
        .saturating_duration_since(Instant::now())
        .min(Duration::from_millis(200));
    if !wait.is_zero() {
        socket.set_read_timeout(Some(wait))?;
        match socket.recv_from(buf) {
            Ok((n, source)) => {
                let source = canonical(source);
                if let Some(&destination) = routes
                    .local
                    .iter()
                    .find(|a| a.is_ipv4() == source.is_ipv4())
                    && source != destination
                    && let Ok(contents) = buf[..n].try_into()
                {
                    rtc.handle_input(Input::Receive(
                        Instant::now(),
                        Receive {
                            proto: Protocol::Udp,
                            source,
                            destination,
                            contents,
                        },
                    ))?;
                }
                return Ok(());
            }
            Err(e)
                if matches!(
                    e.kind(),
                    io::ErrorKind::TimedOut
                        | io::ErrorKind::WouldBlock
                        | io::ErrorKind::ConnectionReset
                        | io::ErrorKind::ConnectionRefused
                ) => {}
            Err(e) => return Err(e.into()),
        }
    }
    rtc.handle_input(Input::Timeout(Instant::now()))?;
    Ok(())
}

fn route(target: SocketAddr) -> Option<IpAddr> {
    let probe = UdpSocket::bind(if target.is_ipv4() {
        "0.0.0.0:0"
    } else {
        "[::]:0"
    })
    .ok()?;
    probe.connect(target).ok()?;
    let ip = probe.local_addr().ok()?.ip();
    (!ip.is_unspecified() && !ip.is_loopback()).then_some(ip)
}

fn dual_socket() -> io::Result<UdpSocket> {
    use socket2::{Domain, Socket, Type};
    let socket = Socket::new(Domain::IPV6, Type::DGRAM, None)?;
    socket.set_only_v6(false)?;
    socket.bind(&SocketAddr::from((Ipv6Addr::UNSPECIFIED, 0)).into())?;
    Ok(socket.into())
}

fn gather() -> io::Result<(UdpSocket, Routes)> {
    let mut servers = Vec::new();
    for name in SERVERS {
        let Ok(all) = name.to_socket_addrs() else {
            continue;
        };
        let ips: Vec<_> = all.collect();
        for v4 in [true, false] {
            if let Some(&addr) = ips.iter().find(|a| a.is_ipv4() == v4)
                && !servers.contains(&addr)
            {
                servers.push(addr);
            }
        }
    }
    let mut ips = Vec::new();
    for v4 in [true, false] {
        let fallback = if v4 {
            SocketAddr::from(([192, 0, 2, 1], 3478))
        } else {
            SocketAddr::from(([0x2001, 0xdb8, 0, 0, 0, 0, 0, 1], 3478))
        };
        if let Some(ip) = servers
            .iter()
            .copied()
            .filter(|a| a.is_ipv4() == v4)
            .chain([fallback])
            .find_map(route)
        {
            ips.push(ip);
        }
    }
    let first = *ips
        .first()
        .ok_or_else(|| io::Error::other("没有可用的网络路径"))?;
    let socket = if ips.len() == 2 {
        dual_socket().or_else(|_| {
            ips.truncate(1);
            UdpSocket::bind((first, 0))
        })?
    } else {
        UdpSocket::bind((first, 0))?
    };
    let port = socket.local_addr()?.port();
    let mut routes = Routes {
        dual: ips.len() == 2,
        local: ips
            .into_iter()
            .map(|ip| SocketAddr::new(ip, port))
            .collect(),
        mapped: Vec::new(),
    };
    servers.retain(|s| routes.local.iter().any(|l| l.is_ipv4() == s.is_ipv4()));
    if !servers.is_empty() {
        routes.mapped = mapped(&socket, &routes, &servers)?;
    }
    eprintln!(
        "ICE · {} local, {} mapped",
        routes.local.len(),
        routes.mapped.len()
    );
    Ok((socket, routes))
}

fn mapped(
    socket: &UdpSocket,
    routes: &Routes,
    servers: &[SocketAddr],
) -> io::Result<Vec<SocketAddr>> {
    let mut request = [0u8; 20];
    request[1] = 1;
    request[4..8].copy_from_slice(&COOKIE.to_be_bytes());
    getrandom::fill(&mut request[8..]).map_err(|_| io::Error::other("OS random unavailable"))?;
    let mut data = [0; 1024];
    let mut mappings = Vec::new();
    let mut replied = Vec::new();
    for ms in [350, 700] {
        for server in servers {
            let _ = routes.send(socket, &request, *server);
        }
        let mut deadline = Instant::now() + Duration::from_millis(ms);
        while let Some(wait) = deadline.checked_duration_since(Instant::now()) {
            socket.set_read_timeout(Some(wait.max(Duration::from_millis(1))))?;
            match socket.recv_from(&mut data) {
                Ok((len, from)) if servers.contains(&canonical(from)) => {
                    if let Some(addr) = decode(&data[..len], &request) {
                        // Different egress routes can have distinct mappings. Give
                        // the second server a short chance to report its address.
                        if mappings.is_empty() {
                            deadline = deadline.min(Instant::now() + Duration::from_millis(100));
                        }
                        if !mappings.contains(&addr) {
                            mappings.push(addr);
                        }
                        if !replied.contains(&from) {
                            replied.push(from);
                        }
                        if replied.len() == servers.len() {
                            return Ok(mappings);
                        }
                    }
                }
                Ok(_) => continue,
                Err(e)
                    if matches!(
                        e.kind(),
                        io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut
                    ) =>
                {
                    break;
                }
                Err(e) => return Err(e),
            }
        }
        if !mappings.is_empty() {
            break;
        }
    }
    Ok(mappings)
}

// RFC 8489 Binding Success, padded TLVs, IPv4/IPv6 XOR-MAPPED-ADDRESS.
fn decode(data: &[u8], request: &[u8; 20]) -> Option<SocketAddr> {
    let header = data.get(..20)?;
    let mut attrs = data.get(20..)?;
    if header[..2] != [1, 1]
        || header[4..] != request[4..]
        || usize::from(u16::from_be_bytes([header[2], header[3]])) != attrs.len()
    {
        return None;
    }
    while let [a, b, c, d, tail @ ..] = attrs {
        let len = usize::from(u16::from_be_bytes([*c, *d]));
        let value = tail.get(..len)?;
        if [*a, *b] == [0, 0x20]
            && let [_, family, p, q, ip @ ..] = value
        {
            let port = u16::from_be_bytes([*p, *q]) ^ (COOKIE >> 16) as u16;
            let addr = match (*family, ip.len()) {
                (1, 4) => IpAddr::V4(Ipv4Addr::from(
                    u32::from_be_bytes(ip.try_into().ok()?) ^ COOKIE,
                )),
                (2, 16) => IpAddr::V6(Ipv6Addr::from(
                    u128::from_be_bytes(ip.try_into().ok()?)
                        ^ u128::from_be_bytes(request[4..].try_into().ok()?),
                )),
                _ => return None,
            };
            return (port != 0 && !addr.is_unspecified() && !addr.is_multicast())
                .then_some(SocketAddr::new(addr, port));
        }
        attrs = tail.get(len.next_multiple_of(4)..)?;
    }
    None
}

#[test]
fn stun_transaction_and_padding() {
    let mut req = [42; 20];
    req[4..8].copy_from_slice(&COOKIE.to_be_bytes());
    let mut reply = req.to_vec();
    reply[..4].copy_from_slice(&[1, 1, 0, 20]);
    reply.extend([0x80, 0x22, 0, 1, 1, 0, 0, 0, 0, 32, 0, 8, 0, 1]);
    reply.extend((1234u16 ^ 0x2112).to_be_bytes());
    reply.extend((0xc0000201u32 ^ COOKIE).to_be_bytes());
    assert_eq!(
        decode(&reply, &req),
        Some("192.0.2.1:1234".parse().unwrap())
    );
    for n in 0..reply.len() {
        assert!(decode(&reply[..n], &req).is_none());
    }
    reply[10] ^= 1;
    assert!(decode(&reply, &req).is_none());
}

#[test]
fn stun_ipv6_and_dual_stack() {
    let mut req = [42; 20];
    req[4..8].copy_from_slice(&COOKIE.to_be_bytes());
    let mut reply = req.to_vec();
    let ip = "2001:db8::7".parse::<Ipv6Addr>().unwrap();
    reply[..4].copy_from_slice(&[1, 1, 0, 24]);
    reply.extend([0, 32, 0, 20, 0, 2]);
    reply.extend((5678u16 ^ (COOKIE >> 16) as u16).to_be_bytes());
    reply.extend(ip.octets().iter().zip(&req[4..]).map(|(a, b)| a ^ b));
    assert_eq!(decode(&reply, &req), Some((ip, 5678).into()));
    let Ok(socket) = dual_socket() else { return };
    let port = socket.local_addr().unwrap().port();
    let routes = Routes {
        local: vec![
            (Ipv4Addr::LOCALHOST, port).into(),
            (Ipv6Addr::LOCALHOST, port).into(),
        ],
        mapped: vec![],
        dual: true,
    };
    socket
        .set_read_timeout(Some(Duration::from_secs(1)))
        .unwrap();
    for &addr in &routes.local {
        routes.send(&socket, &[7], addr).unwrap();
        let (n, source) = socket.recv_from(&mut [0; 8]).unwrap();
        assert_eq!(n, 1);
        assert_eq!(canonical(source), addr);
    }
}
