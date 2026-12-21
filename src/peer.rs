use super::{Config, Mode, Result, detail::Detail, offer::Offer, stream::Stream};
use serde_json::{Value, json};
use std::{
    net::UdpSocket,
    sync::atomic::{AtomicBool, Ordering},
    time::{Duration, Instant},
};
use str0m::{
    Event, IceConnectionState, Output, Rtc, RtcConfig,
    change::SdpOffer,
    channel::ChannelId,
    format::Codec,
    media::{MediaTime, Mid, Pt},
};

pub struct Peer {
    rtc: Rtc,
    socket: UdpSocket,
    routes: crate::ice::Routes,
    opts: Offer,
    mode: Mode,
    channel: Option<ChannelId>,
    motion: Option<ChannelId>,
    last_move: u64,
    detail: Detail,
    budget: u8,
    video: Option<(Mid, Pt)>,
    stream: Option<Stream>,
    heartbeat: Instant,
    paused: bool,
}

impl Peer {
    pub fn accept(cfg: Config, body: &str) -> Result<(Self, String)> {
        let mut opts: Offer = serde_json::from_str(body)?;
        opts.hevc &= cfg!(target_os = "macos");
        opts.scroll &= cfg!(target_os = "macos") && (opts.fps == 120 || opts.width >= 3840);
        opts.validate()?;
        let (socket, routes) = crate::ice::bind(cfg.ip, cfg.direct)?;
        let mut rtc = RtcConfig::new()
            .set_ice_lite(!cfg.direct)
            .set_extension(5, str0m::rtp::Extension::PlayoutDelay)
            .clear_codecs()
            .enable_h264(!opts.hevc)
            .enable_h265(opts.hevc)
            .set_send_buffer_video(512)
            .build(Instant::now());
        routes.candidates(&mut rtc)?;
        let answer = rtc
            .sdp_api()
            .accept_offer(SdpOffer::from_sdp_string(&opts.sdp)?)?
            .to_sdp_string();
        if !answer.contains(if opts.hevc { "H265/" } else { "H264/" }) {
            return Err("no common video codec".into());
        }
        let payload = json!({"sdp":answer, "mode":format!("{:?}",cfg.mode), "hevc":opts.hevc,
            "os":std::env::consts::OS,"detail":cfg!(target_os="macos")})
        .to_string();
        Ok((
            Self {
                rtc,
                socket,
                routes,
                budget: opts.mbps,
                opts,
                mode: cfg.mode,
                channel: None,
                motion: None,
                last_move: 0,
                detail: Detail::default(),
                video: None,
                stream: None,
                heartbeat: Instant::now(),
                paused: false,
            },
            payload,
        ))
    }

    fn event(&mut self, event: Event) -> Result<bool> {
        match event {
            Event::MediaAdded(media) => {
                let writer = self.rtc.writer(media.mid).ok_or("missing video writer")?;
                let pt = writer
                    .payload_params()
                    .find(|p| {
                        let s = p.spec();
                        s.codec == Codec::H265
                            || (s.codec == Codec::H264
                                && s.format.packetization_mode == Some(1)
                                && s.format.profile_level_id.is_none_or(|id| id >> 16 == 0x42))
                    })
                    .ok_or("unsupported video profile")?
                    .pt();
                self.video = Some((media.mid, pt));
            }
            Event::ChannelOpen(id, name) if name == "desk" => {
                self.channel = Some(id);
                self.heartbeat = Instant::now();
            }
            Event::ChannelOpen(id, name) if name == "motion" => self.motion = Some(id),
            Event::ChannelData(d)
                if Some(d.id) == self.motion
                    && !self.paused
                    && self.mode != Mode::View
                    && d.data.len() <= 256 =>
            {
                if let Ok(v) = serde_json::from_slice::<Value>(&d.data)
                    && v["t"] == "move"
                    && let Some(n) = v["seq"].as_u64()
                    && n > self.last_move
                    && let Some(s) = &mut self.stream
                {
                    self.last_move = n;
                    s.send(&v)?;
                }
            }
            Event::ChannelData(d) if Some(d.id) == self.channel && d.data.len() <= 8192 => {
                let Ok(v) = serde_json::from_slice::<Value>(&d.data) else {
                    return Ok(true);
                };
                match v["t"].as_str() {
                    Some("bye") => return Ok(false),
                    Some("ping") => {
                        self.heartbeat = Instant::now();
                        self.paused = false;
                        if let Some(mut c) = self.rtc.channel(d.id) {
                            c.write(false, b"pong")?;
                        }
                    }
                    Some("refresh") => self.refresh()?,
                    Some("detail") if cfg!(target_os = "macos") => {
                        if let Some(id) = v["id"].as_u64().and_then(|x| u32::try_from(x).ok())
                            && let Some(s) = &mut self.stream
                            && self.detail.request(id, Instant::now())
                        {
                            s.send(&json!({"t":"detail","id":id}))?;
                        }
                    }
                    Some("budget") => {
                        if let (Some(n), Some(s)) = (v["mbps"].as_u64(), &mut self.stream) {
                            let rate = n.clamp(2, u64::from(self.opts.mbps));
                            self.budget = rate as u8;
                            s.send(&json!({"t":"budget", "mbps":rate}))?;
                        }
                    }
                    Some(t) if !self.paused && allows_input(self.mode, t) => {
                        if matches!(t, "button" | "reset") {
                            self.last_move = self.last_move.max(v["seq"].as_u64().unwrap_or(0));
                        }
                        if let Some(s) = &mut self.stream {
                            s.send(&v)?;
                        }
                    }
                    _ => {}
                }
            }
            Event::KeyframeRequest(_) => self.refresh()?,
            Event::ChannelClose(id) if Some(id) == self.motion => self.motion = None,
            Event::ChannelClose(_)
            | Event::IceConnectionStateChange(IceConnectionState::Disconnected) => {
                return Ok(false);
            }
            _ => {}
        }
        if self.stream.is_none() && self.channel.is_some() && self.video.is_some() {
            eprintln!("Connected · {:?}", self.mode);
            self.stream = Some(Stream::start(
                &self.opts,
                self.mode,
                &self.socket,
                self.routes.wake(),
            )?);
        }
        Ok(true)
    }

    fn refresh(&mut self) -> Result<()> {
        if let Some(s) = &mut self.stream {
            s.send(&json!({"t":"refresh"}))?;
        }
        Ok(())
    }

    pub fn start(self, stop: std::sync::Arc<AtomicBool>) -> std::thread::JoinHandle<()> {
        std::thread::spawn(move || {
            if let Err(e) = self.run(&stop) {
                eprintln!("Session ended: {e}");
            }
        })
    }

    fn run(mut self, end: &AtomicBool) -> Result<()> {
        let mut buf = [0u8; 4096];
        let base = Instant::now();
        let mut anchor = 0u32;
        let mut sequence = 0u32;
        while !end.load(Ordering::Acquire)
            && self.rtc.is_alive()
            && self.heartbeat.elapsed() < Duration::from_secs(12)
        {
            // Release a held key or drag before the 12s session timeout.
            if !self.paused
                && self.mode == Mode::Control
                && self.heartbeat.elapsed() >= Duration::from_secs(3)
                && let Some(s) = &mut self.stream
            {
                s.send(&json!({"t":"reset"}))?;
                self.paused = true;
            }
            let mut deadline = match self.rtc.poll_output()? {
                Output::Transmit(out) => {
                    self.routes
                        .send(&self.socket, &out.contents, out.destination)?;
                    continue;
                }
                Output::Event(e) => {
                    if !self.event(e)? {
                        break;
                    }
                    continue;
                }
                Output::Timeout(t) => t,
            };
            if let (Some(s), Some((mid, pt))) = (&self.stream, self.video)
                && let Some((ts, frame)) = s.frame()?
            {
                let Some(frame) = self.detail.consume(frame, ts) else {
                    continue;
                };
                // A scroll strip depends on one specific video frame and every
                // intervening strip. Never buffer a long chain on a slow link.
                if self.opts.scroll && frame.starts_with(b"LDsc") {
                    if let Some(id) = self.channel
                        && let Some(mut c) = self.rtc.channel(id)
                    {
                        sequence = sequence.wrapping_add(1);
                        if c.buffered_amount() < 32768 && frame.len() <= 16384 {
                            let mut patch = Vec::with_capacity(frame.len() + 8);
                            patch.extend_from_slice(b"LDsc");
                            patch.extend_from_slice(&anchor.to_be_bytes());
                            patch.extend_from_slice(&sequence.to_be_bytes());
                            patch.extend_from_slice(&frame[4..]);
                            if c.write(true, &patch)? {
                                continue;
                            }
                        }
                        if let Some(s) = self.stream.as_mut() {
                            s.send(&json!({"t":"resync"}))?;
                        }
                    }
                    continue;
                }
                let ticks = (ts.duration_since(base).as_micros() * 9 / 100) as u64;
                anchor = ticks as u32;
                sequence = 0;
                let time = MediaTime::from_90khz(ticks);
                self.rtc
                    .writer(mid)
                    .ok_or("video ended")?
                    .playout_delay(MediaTime::from_millis(0), MediaTime::from_millis(0))
                    .write(pt, ts, time, frame)?;
                continue;
            }
            if self.detail.pending()
                && let Some(channel) = self.channel.and_then(|id| self.rtc.channel(id))
                && let Some(next) = self.detail.pump(channel, Instant::now(), self.budget)?
            {
                if next <= Instant::now() {
                    continue;
                }
                deadline = deadline.min(next);
            }
            crate::ice::receive(
                &self.socket,
                &self.routes,
                &mut self.rtc,
                &mut buf,
                deadline,
            )?;
        }
        self.rtc.disconnect();
        eprintln!("Disconnected");
        Ok(())
    }
}

fn allows_input(mode: Mode, event: &str) -> bool {
    mode != Mode::View
        && matches!(
            event,
            "move" | "button" | "wheel" | "key" | "text" | "reset"
        )
}

#[test]
fn view_mode_never_sends_input() {
    for event in ["move", "button", "wheel", "key", "text", "reset"] {
        assert!(!allows_input(Mode::View, event));
        assert!(allows_input(Mode::Control, event));
    }
    assert!(!allows_input(Mode::Control, "unknown"));
}
