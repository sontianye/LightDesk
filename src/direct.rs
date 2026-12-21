// MQTT is a rendezvous point only. The invitation stays on the two
// devices. Authentication covers both peer IDs, the direction and the SDP.
use crate::Result;
use aes_gcm::{Aes256Gcm, KeyInit, Nonce, aead::AeadInPlace};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD as B64};

use sha2::{Digest, Sha256};
use std::{
    sync::atomic::{AtomicBool, Ordering},
    time::{SystemTime, UNIX_EPOCH},
};

#[cfg(any(target_os = "macos", target_os = "linux"))]
use std::collections::HashMap;
use std::time::Duration;
#[cfg(any(target_os = "macos", target_os = "linux"))]
const LIFETIME: u64 = 120;

fn random<const N: usize>() -> [u8; N] {
    let mut bytes = [0; N];
    getrandom::fill(&mut bytes).expect("OS random source unavailable");
    bytes
}

struct Room {
    id: String,
    key: Aes256Gcm,
    #[cfg(any(target_os = "macos", target_os = "linux"))]
    seen: HashMap<String, u64>,
}

impl Room {
    fn new(secret: &[u8; 32]) -> Self {
        let hash = Sha256::digest(secret);
        let id = format!(
            "ld{:032x}",
            u128::from_be_bytes(hash[..16].try_into().unwrap())
        );
        let key = Aes256Gcm::new(secret.into());
        Self {
            id,
            key,
            #[cfg(any(target_os = "macos", target_os = "linux"))]
            seen: HashMap::new(),
        }
    }

    fn seal(&self, aad: &str, body: &str) -> Result<String> {
        let nonce = random::<12>();
        let mut data = body.as_bytes().to_vec();
        self.key
            .encrypt_in_place(&Nonce::from(nonce), aad.as_bytes(), &mut data)
            .map_err(|_| "cannot seal message")?;
        Ok(B64.encode([nonce.as_slice(), &data].concat()))
    }

    fn decrypt(&self, aad: &str, data: &str) -> Option<Vec<u8>> {
        let bytes = B64.decode(data).ok()?;
        let (iv, ciphertext) = bytes.split_first_chunk::<12>()?;
        let mut plaintext = ciphertext.to_vec();
        self.key
            .decrypt_in_place(iv.into(), aad.as_bytes(), &mut plaintext)
            .ok()?;
        Some(plaintext)
    }

    fn answer_aad(&self, client: &str) -> String {
        format!("LD2|ANSWER|{}|{client}", self.id)
    }

    #[cfg(any(target_os = "macos", target_os = "linux"))]
    fn open(&mut self, client: &str, data: &str, now: u64) -> Option<String> {
        if client.len() != 32
            || !client.bytes().all(|x| x.is_ascii_hexdigit())
            || data.len() > 90_000
        {
            return None;
        }
        self.seen.retain(|_, until| *until >= now);
        if self.seen.contains_key(client) || self.seen.len() >= 256 {
            return None;
        }
        let plaintext = self.decrypt(&format!("LD2|OFFER|{client}|{}", self.id), data)?;
        let envelope = std::str::from_utf8(&plaintext).ok()?;
        let (stamp, offer) = envelope.split_once('\n')?;
        let stamp = stamp.parse::<u64>().ok()?;
        if now.abs_diff(stamp) > LIFETIME || offer.len() > 65536 {
            return None;
        }
        self.seen
            .insert(client.into(), stamp.saturating_add(LIFETIME));
        Some(offer.to_string())
    }
}

pub struct Pairing {
    room: Room,
    client: String,
    broker: crate::broker::Broker,
}

impl Pairing {
    pub fn join(code: &str) -> Result<Self> {
        let secret: [u8; 32] = code
            .strip_prefix("LD2-")
            .and_then(|s| B64.decode(s).ok())
            .and_then(|bytes| bytes.try_into().ok())
            .ok_or("连接码无效")?;
        let room = Room::new(&secret);
        let client = format!("{:032x}", u128::from_be_bytes(random()));
        let topic = format!("lightdesk/v2/{}", room.id);
        let broker =
            crate::broker::Broker::join(format!("{topic}/{client}"), B64.encode(random::<16>()))?;
        Ok(Self {
            room,
            client,
            broker,
        })
    }
    pub fn negotiate(self, offer: &str, stop: &AtomicBool) -> Result<String> {
        let Self {
            room,
            client,
            mut broker,
        } = self;
        let topic = format!("lightdesk/v2/{}", room.id);
        if stop.load(Ordering::Acquire) {
            return Err("连接已取消".into());
        }
        let stamp = SystemTime::now().duration_since(UNIX_EPOCH)?.as_secs();
        let msg = room.seal(
            &format!("LD2|OFFER|{client}|{}", room.id),
            &format!("{stamp}\n{offer}"),
        )?;
        let packet = format!("{client}.{msg}");
        broker.publish(topic.clone(), packet.clone())?;
        let mut retry = Some(std::time::Instant::now() + Duration::from_millis(2500));
        let deadline = std::time::Instant::now() + Duration::from_secs(10);
        while std::time::Instant::now() < deadline && !stop.load(Ordering::Acquire) {
            if retry.is_some_and(|at| std::time::Instant::now() >= at) {
                retry = None;
                broker.publish(topic.clone(), packet.clone())?;
            }
            if let Some(data) = broker.poll()?
                && let Some(reply) = room.decrypt(&room.answer_aad(&client), &data)
            {
                return Ok(String::from_utf8(reply)?);
            }
        }
        Err("主机未应答，请检查连接码和网络".into())
    }
}

#[cfg(any(target_os = "macos", target_os = "linux"))]
mod host;
#[cfg(any(target_os = "macos", target_os = "linux"))]
pub use host::serve;

#[test]
fn rejects_wrong_key_replay_expired_and_wrong_peer() {
    let mut room = Room::new(&[1; 32]);
    let id = "0123456789abcdef0123456789abcdef";
    let mut msg = b"1000\nhello".to_vec();
    let aad = format!("LD2|OFFER|{id}|{}", room.id);
    let iv = random::<12>();
    room.key
        .encrypt_in_place(&Nonce::from(iv), aad.as_bytes(), &mut msg)
        .unwrap();
    let data = B64.encode([iv.as_slice(), &msg].concat());
    assert!(Room::new(&[2; 32]).open(id, &data, 1000).is_none());
    assert!(room.open(&"a".repeat(32), &data, 1000).is_none());
    assert!(room.open(id, &data, 1201).is_none());
    assert!(
        room.open(
            id,
            &room.seal(&room.answer_aad(id), "answer").unwrap(),
            1000
        )
        .is_none()
    );
    assert_eq!(room.open(id, &data, 1000).as_deref(), Some("hello"));
    assert!(room.open(id, &data, 1000).is_none());
}
