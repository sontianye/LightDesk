use super::{B64, Engine, Room, random};
use crate::{Config, Result, peer::Peer};
use serde_json::json;
use std::{
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
    thread,
    time::{Duration, SystemTime, UNIX_EPOCH},
};

struct Host {
    cfg: Config,
    room: Room,
    stop: Arc<AtomicBool>,
    session: Option<thread::JoinHandle<()>>,
}

impl Host {
    fn connect(&mut self, code: &mut Option<String>) -> Result<()> {
        let mut broker = crate::broker::Broker::join(
            format!("lightdesk/v2/{}", self.room.id),
            B64.encode(random::<16>()),
        )?;
        if let Some(code) = code.take() {
            println!("{code}");
        }
        eprintln!("LightDesk · {:?} · direct mode ready", self.cfg.mode);
        // One bounded retry of exactly the same sealed request may recover
        // a lost QoS 0 answer. Do not decode or start another session.
        let mut cached: Option<(String, String, String, std::time::Instant)> = None;
        while !self.stop.load(Ordering::Acquire) {
            let Some(message) = broker.poll()? else {
                continue;
            };
            if cached.as_ref().is_some_and(|(msg, _, _, at)| {
                msg == &message && at.elapsed() < Duration::from_secs(9)
            }) {
                if let Some((_, topic, data, _)) = cached.take() {
                    broker.publish(topic, data)?;
                }
                continue;
            }
            let Some((client, cipher)) = message.split_once('.') else {
                continue;
            };
            let now = SystemTime::now().duration_since(UNIX_EPOCH)?.as_secs();
            let Some(offer) = self.room.open(client, cipher, now) else {
                continue;
            };
            let answer = self.answer(&offer);
            let topic = format!("lightdesk/v2/{}/{client}", self.room.id);
            let data = self.room.seal(&self.room.answer_aad(client), &answer)?;
            broker.publish(topic.clone(), data.clone())?;
            cached = Some((message, topic, data, std::time::Instant::now()));
        }
        Ok(())
    }

    fn answer(&mut self, offer: &str) -> String {
        if self.session.as_ref().is_some_and(|s| !s.is_finished()) {
            return json!({"error":"这台电脑已有会话，请先断开原连接"}).to_string();
        }
        match Peer::accept(self.cfg, offer) {
            Ok((peer, answer)) => {
                self.session = Some(peer.start(self.stop.clone()));
                answer
            }
            Err(e) => {
                eprintln!("Negotiation failed: {e}");
                json!({"error":"连接协商失败，请检查网络或换用 H.264"}).to_string()
            }
        }
    }
}

pub fn serve(cfg: Config, stop: Arc<AtomicBool>) -> Result<()> {
    let secret = random::<32>();
    let mut code = Some(format!("LD2-{}", B64.encode(secret)));
    let mut host = Host {
        cfg,
        room: Room::new(&secret),
        stop,
        session: None,
    };
    while !host.stop.load(Ordering::Acquire) {
        if let Err(e) = host.connect(&mut code) {
            if code.is_some() {
                return Err(e);
            }
            eprintln!("Signaling disconnected · retrying: {e}");
            thread::sleep(Duration::from_secs(3));
        }
    }
    Ok(())
}
