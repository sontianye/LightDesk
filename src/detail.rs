// The ordered desk channel carries optional stills in small messages. Keep the
// queue shallow so a late snapshot cannot hold up control replies for long.
use crate::Result;
use std::time::{Duration, Instant};
use str0m::channel::Channel;

const CHUNK: usize = 8192;
const MAX_PNG: usize = 1536 * 1024;

#[derive(Default)]
pub struct Detail {
    requested: Option<u32>,
    allowed: Option<Instant>,
    transfer: Option<Transfer>,
}

struct Transfer {
    data: Vec<u8>,
    offset: usize,
    next: Instant,
}

impl Detail {
    pub fn request(&mut self, id: u32, now: Instant) -> bool {
        if id == 0 || self.allowed.is_some_and(|t| t > now) {
            return false;
        }
        self.allowed = Some(now + Duration::from_millis(750));
        self.requested = Some(id);
        self.transfer = None;
        true
    }

    // A normal Annex B access unit supersedes both pending and queued stills.
    pub fn consume(&mut self, mut data: Vec<u8>, now: Instant) -> Option<Vec<u8>> {
        if !data.starts_with(b"LDpn") {
            self.transfer = None;
            self.requested = None;
            return Some(data);
        }
        let id = u32::from_be_bytes(data.get(4..8)?.try_into().ok()?);
        if self.requested == Some(id)
            && data.len() <= MAX_PNG + 8
            && data[8..].starts_with(b"\x89PNG\r\n\x1a\n")
        {
            self.requested = None;
            // Replace the worker prefix with the wire header (request ID, total length).
            let len = (data.len() - 8) as u32;
            data[..4].copy_from_slice(&id.to_be_bytes());
            data[4..8].copy_from_slice(&len.to_be_bytes());
            self.transfer = Some(Transfer {
                data,
                offset: 8,
                next: now,
            });
        }
        None
    }

    pub fn pump(
        &mut self,
        mut channel: Channel<'_>,
        now: Instant,
        mbps: u8,
    ) -> Result<Option<Instant>> {
        let Some(t) = &mut self.transfer else {
            return Ok(None);
        };
        if now >= t.next {
            let end = (t.offset + CHUNK).min(t.data.len());
            let mut message = Vec::with_capacity(CHUNK + 8);
            message.extend_from_slice(&t.data[..8]);
            message.extend_from_slice(&t.data[t.offset..end]);
            if channel.buffered_amount() < CHUNK * 4 && channel.write(true, &message)? {
                t.offset = end;
                if end == t.data.len() {
                    self.transfer = None;
                    return Ok(Some(now));
                }
                // Use at most half the current bitrate, capped at 12 Mbps.
                t.next =
                    now + Duration::from_micros(CHUNK as u64 * 16 / u64::from(mbps.clamp(2, 24)));
                return Ok(Some(now));
            } else {
                t.next = now + Duration::from_millis(10);
            }
        }
        Ok(Some(t.next))
    }

    pub fn pending(&self) -> bool {
        self.transfer.is_some()
    }
}

#[test]
fn only_current_still_can_follow_video() {
    let mut d = Detail::default();
    let t = Instant::now();
    let png = b"LDpn\0\0\0\x01\x89PNG\r\n\x1a\n";
    assert!(d.request(1, t));
    assert!(!d.request(2, t));
    assert!(d.consume(png[..6].to_vec(), t).is_none());
    assert!(!d.pending());
    assert!(d.consume(png.to_vec(), t).is_none());
    assert!(d.pending());
    let video = vec![0, 0, 0, 1, 23];
    assert_eq!(d.consume(video.clone(), t), Some(video));
    assert!(!d.pending());
    assert!(d.request(2, t + Duration::from_secs(1)));
    assert!(d.consume(png.to_vec(), t).is_none());
    assert!(!d.pending());
}
