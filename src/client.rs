// Native receiver. WebRTC runs on the caller's network thread. UI events
// wake that thread through its own UDP socket, even when the desktop is idle.
#[cfg(target_os = "macos")]
use crate::{Config, Mode, peer::Peer};
use crate::{Result, direct, ice, offer::Offer};
use serde_json::{Value, json};
use std::{
    collections::VecDeque,
    ffi::{CStr, c_char, c_void},
    net::{Ipv4Addr, SocketAddr, UdpSocket},
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, Ordering},
    },
    time::{Duration, Instant},
};
use str0m::{
    Event, IceConnectionState, Output, RtcConfig,
    change::SdpAnswer,
    channel::{ChannelConfig, Reliability},
    media::{Direction, MediaKind},
};

type Sink = extern "C" fn(*mut c_void, u8, *const u8, usize) -> bool;

#[derive(Default)]
struct Inbox {
    wake: Option<(UdpSocket, SocketAddr)>,
    keys: VecDeque<Vec<u8>>,
    motion: Option<Vec<u8>>,
}

impl Inbox {
    fn signal(&self) {
        if let Some((sock, addr)) = &self.wake {
            let _ = sock.send_to(&[0], addr);
        }
    }
}

#[derive(Default)]
struct Client {
    stop: Arc<AtomicBool>,
    inbox: Mutex<Inbox>,
}

#[unsafe(no_mangle)]
extern "C" fn ld_client() -> *mut Client {
    Box::into_raw(Box::default())
}

// SAFETY: the Swift Connection owns this allocation until its last reference
// (including the network queue's strong reference) has been released.
#[unsafe(no_mangle)]
unsafe extern "C" fn ld_release(client: *mut Client) {
    drop(unsafe { Box::from_raw(client) });
}

#[unsafe(no_mangle)]
extern "C" fn ld_stop(client: &Client) {
    client.stop.store(true, Ordering::Release);
    client.inbox.lock().unwrap().signal();
}

#[unsafe(no_mangle)]
unsafe extern "C" fn ld_input(client: &Client, data: *const u8, len: usize, motion: bool) {
    if !(1..=8192).contains(&len) {
        return;
    }
    let bytes = unsafe { std::slice::from_raw_parts(data, len) }.to_vec();
    enqueue(client, bytes, motion);
}

fn enqueue(client: &Client, bytes: Vec<u8>, motion: bool) {
    let mut q = client.inbox.lock().unwrap();
    let idle = q.keys.is_empty() && q.motion.is_none();
    if motion {
        q.motion = Some(bytes);
    } else if q.keys.len() < 128 {
        q.keys.push_back(bytes);
    } else {
        // Never silently drop a key-up on an overloaded connection.
        client.stop.store(true, Ordering::Release);
    }
    if idle {
        q.signal();
    }
}

#[unsafe(no_mangle)]
unsafe extern "C" fn ld_run(
    client: &Client,
    code: *const c_char,
    settings: *const c_char,
    context: *mut c_void,
    sink: Sink,
) {
    static INIT: std::sync::Once = std::sync::Once::new();
    INIT.call_once(|| {
        str0m::crypto::from_feature_flags().install_process_default();
    });
    let code = unsafe { CStr::from_ptr(code) }.to_string_lossy();
    let settings = unsafe { CStr::from_ptr(settings) }.to_bytes();
    let emit = |kind, bytes: &[u8]| sink(context, kind, bytes.as_ptr(), bytes.len());
    if let Err(err) = client.run(&code, settings, &emit)
        && !client.stop.load(Ordering::Acquire)
    {
        emit(0, err.to_string().as_bytes());
    }
}

impl Client {
    fn negotiate(&self, pairing: Option<direct::Pairing>, offer: &str) -> Result<String> {
        #[cfg(target_os = "macos")]
        if pairing.is_none() {
            let (peer, reply) = Peer::accept(
                Config {
                    ip: Ipv4Addr::LOCALHOST,
                    port: 0,
                    mode: Mode::Demo,
                    managed: false,
                    direct: false,
                },
                offer,
            )?;
            peer.start(self.stop.clone());
            return Ok(reply);
        }
        pairing.ok_or("请输入连接码")?.negotiate(offer, &self.stop)
    }

    fn run(&self, code: &str, settings: &[u8], emit: &impl Fn(u8, &[u8]) -> bool) -> Result<()> {
        let mut opts: Offer = serde_json::from_slice(settings)?;
        opts.validate()?;
        let (pairing, (socket, routes)) = if code.is_empty() {
            (None, ice::bind(Ipv4Addr::LOCALHOST, false)?)
        } else {
            std::thread::scope(|scope| -> Result<_> {
                let gather = scope.spawn(|| ice::bind(Ipv4Addr::LOCALHOST, true));
                let pairing = direct::Pairing::join(code)?;
                Ok((Some(pairing), gather.join().map_err(|_| "ICE 失败")??))
            })?
        };
        let mut rtc = RtcConfig::new()
            .clear_codecs()
            .enable_h264(true)
            .enable_h265(opts.hevc)
            .set_reordering_size_video(24)
            .build(Instant::now());
        routes.candidates(&mut rtc)?;
        let mut changes = rtc.sdp_api();
        changes.add_media(MediaKind::Video, Direction::RecvOnly, None, None, None);
        let desk = changes.add_channel("desk".into());
        let motion = changes.add_channel_with_config(ChannelConfig {
            label: "motion".into(),
            ordered: false,
            reliability: Reliability::MaxRetransmits { retransmits: 0 },
            ..Default::default()
        });
        let (offer, pending) = changes.apply().ok_or("无法创建会话")?;
        opts.sdp = offer.to_sdp_string();
        let offer = serde_json::to_string(&opts)?;
        let reply = self.negotiate(pairing, &offer)?;
        let answer: Value = serde_json::from_str(&reply)?;
        if let Some(err) = answer["error"].as_str() {
            return Err(err.to_string().into());
        }
        rtc.sdp_api().accept_answer(
            pending,
            SdpAnswer::from_sdp_string(answer["sdp"].as_str().ok_or("应答无效")?)?,
        )?;
        if !emit(1, reply.as_bytes()) {
            return Ok(());
        }
        self.inbox.lock().unwrap().wake = Some((socket.try_clone()?, routes.wake()));
        let mut buf = [0; 4096];
        let mut ready = false;
        let mut motion_ready = false;
        let mut heartbeat = Instant::now();
        let mut next_ping = heartbeat;
        let mut refresh = heartbeat;
        let mut loss = 0;
        let mut rate = opts.mbps;
        let mut anchor = None;
        let mut sequence = 0u32;
        let mut stable = 0;
        let mut closing = false;
        while rtc.is_alive() && heartbeat.elapsed() < Duration::from_secs(9) {
            let mut deadline = match rtc.poll_output()? {
                Output::Transmit(out) => {
                    routes.send(&socket, &out.contents, out.destination)?;
                    continue;
                }
                Output::Event(event) => {
                    match event {
                        Event::ChannelOpen(id, _) if id == desk => ready = true,
                        Event::ChannelOpen(id, _) if id == motion => motion_ready = true,
                        Event::ChannelClose(id) if id == desk || id == motion => break,
                        Event::IceConnectionStateChange(IceConnectionState::Disconnected) => break,
                        Event::ChannelData(d) if d.id == desk && d.data == b"pong" => {
                            heartbeat = Instant::now();
                        }
                        Event::ChannelData(d)
                            if opts.scroll
                                && d.id == desk
                                && d.binary
                                && d.data.starts_with(b"LDsc") =>
                        {
                            if let Some((header, strip)) = d.data.split_first_chunk::<12>() {
                                let base = u32::from_be_bytes(header[4..8].try_into().unwrap());
                                let n = u32::from_be_bytes(header[8..].try_into().unwrap());
                                if Some(base) == anchor
                                    && n == sequence + 1
                                    && strip.len() <= 16384
                                    && emit(4, strip)
                                {
                                    sequence = n;
                                } else if Instant::now() >= refresh {
                                    if let Some(mut c) = rtc.channel(desk) {
                                        c.write(false, br#"{"t":"refresh"}"#)?;
                                    }
                                    refresh = Instant::now() + Duration::from_millis(300);
                                }
                            }
                        }
                        Event::ChannelData(d)
                            if d.id == desk && d.binary && d.data.len() <= 8200 =>
                        {
                            emit(3, &d.data);
                        }
                        Event::MediaData(frame) => {
                            if !frame.contiguous {
                                loss += 1;
                            }
                            let decoded = frame.contiguous && emit(2, &frame.data);
                            anchor = decoded.then_some(frame.time.numer() as u32);
                            sequence = 0;
                            if !decoded && Instant::now() >= refresh {
                                if let Some(mut c) = rtc.channel(desk) {
                                    c.write(false, br#"{"t":"refresh"}"#)?;
                                }
                                refresh = Instant::now() + Duration::from_millis(300);
                            }
                        }
                        _ => {}
                    }
                    continue;
                }
                Output::Timeout(t) => t,
            };
            if closing {
                break;
            }
            if self.stop.load(Ordering::Acquire) {
                if let Some(mut c) = rtc.channel(desk) {
                    c.write(false, br#"{"t":"bye"}"#)?;
                }
                closing = true;
                continue;
            }
            if ready {
                let mut c = rtc.channel(desk).ok_or("控制通道已断开")?;
                if Instant::now() >= next_ping {
                    c.write(false, br#"{"t":"ping"}"#)?;
                    next_ping = Instant::now() + Duration::from_secs(1);
                    let old = rate;
                    if loss > 0 {
                        rate = (rate * 3 / 4).max(2);
                        stable = 0;
                    } else if stable >= 3 {
                        rate = (rate + 1).min(opts.mbps);
                        stable = 0;
                    } else {
                        stable += 1;
                    }
                    if rate != old {
                        c.write(
                            false,
                            json!({"t":"budget","mbps":rate}).to_string().as_bytes(),
                        )?;
                    }
                    loss = 0;
                    continue;
                }
                deadline = deadline.min(next_ping);
                let mut q = self.inbox.lock().unwrap();
                if let Some(bytes) = q.keys.front() {
                    if !c.write(false, bytes)? {
                        return Err("控制通道拥塞".into());
                    }
                    q.keys.pop_front();
                    continue;
                }
                // The unordered channel can open later than the control channel.
                if motion_ready && let Some(bytes) = q.motion.take() {
                    let mut channel = rtc.channel(motion).ok_or("指针通道已断开")?;
                    channel.write(false, &bytes)?;
                    continue;
                }
            }
            ice::receive(&socket, &routes, &mut rtc, &mut buf, deadline)?;
        }
        rtc.disconnect();
        if !closing {
            return Err("与主机的连接已断开".into());
        }
        Ok(())
    }
}

// Linux uses the system GTK and GStreamer bindings. Only compressed access
// units cross the pipe. The invitation never appears in the command line.
#[cfg(any(target_os = "linux", target_os = "macos"))]
pub fn receive() -> Result<()> {
    use std::io::{self, BufRead, Write};
    str0m::crypto::from_feature_flags().install_process_default();
    let mut lines = io::BufReader::new(io::stdin())
        .lines()
        .map_while(std::result::Result::ok);
    let code = lines.next().ok_or("missing invitation")?;
    let settings = lines.next().ok_or("missing settings")?;
    let client = Arc::new(Client::default());
    let reader = client.clone();
    std::thread::spawn(move || {
        for line in lines {
            if line.len() > 8192 {
                break;
            }
            let motion = line.starts_with("{\"t\":\"move\"");
            enqueue(&reader, line.into_bytes(), motion);
        }
        ld_stop(&reader);
    });
    let emit = |kind, frame: &[u8]| {
        let mut out = io::stdout().lock();
        let result = out
            .write_all(&[kind])
            .and_then(|_| out.write_all(&(frame.len() as u32).to_be_bytes()))
            .and_then(|_| out.write_all(frame))
            .and_then(|_| out.flush());
        if result.is_err() {
            ld_stop(&client);
        }
        result.is_ok()
    };
    client.run(&code, settings.as_bytes(), &emit)
}
