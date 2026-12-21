// The platform worker owns all capture and input permissions. Its only IPC
// is newline-delimited JSON in, length-prefixed Annex B access units out.
use crate::offer::Offer;
use crate::{Mode, Result};
use std::{
    io::{self, Read, Write},
    net::UdpSocket,
    process::{Child, Command, Stdio},
    sync::mpsc::{self, Receiver},
    thread,
    time::{Duration, Instant},
};

pub struct Stream {
    child: Child,
    frames: Receiver<(Instant, Vec<u8>)>,
}

impl Stream {
    pub fn start(
        opts: &Offer,
        mode: Mode,
        socket: &UdpSocket,
        addr: std::net::SocketAddr,
    ) -> Result<Self> {
        #[cfg(target_os = "macos")]
        let mut cmd = Command::new(std::env::current_exe()?);
        #[cfg(target_os = "linux")]
        let mut cmd = {
            let mut c = Command::new("/usr/bin/python3");
            c.args(["-I", "-c", include_str!("../native/linux.py")]);
            c
        };
        #[cfg(target_os = "macos")]
        if opts.scroll {
            cmd.env("LIGHTDESK_SCROLL", "1");
        }
        let mut child = cmd
            .arg("--worker")
            .arg(match mode {
                Mode::Demo => "demo",
                Mode::View => "view",
                Mode::Control => "control",
            })
            .arg(opts.width.to_string())
            .arg(opts.fps.to_string())
            .arg(opts.mbps.to_string())
            .arg(if opts.hevc { "h265" } else { "h264" })
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()?;
        let mut output = child.stdout.take().unwrap();
        let (tx, frames) = mpsc::sync_channel(1);
        let wake = socket.try_clone()?;
        thread::spawn(move || {
            while let Ok(data) = read_frame(&mut output) {
                if tx.send((Instant::now(), data)).is_err() {
                    break;
                }
                // Wake the ICE loop only when there is a frame to send.
                let _ = wake.send_to(&[0], addr);
            }
        });
        Ok(Self { child, frames })
    }

    pub fn frame(&self) -> Result<Option<(Instant, Vec<u8>)>> {
        match self.frames.try_recv() {
            Ok(f) => Ok(Some(f)),
            Err(mpsc::TryRecvError::Empty) => Ok(None),
            Err(_) => Err("capture worker stopped".into()),
        }
    }

    pub fn send(&mut self, event: &serde_json::Value) -> Result<()> {
        let stdin = self.child.stdin.as_mut().unwrap();
        let mut message = serde_json::to_vec(event)?;
        message.push(b'\n');
        stdin.write_all(&message)?;
        Ok(())
    }
}

fn read_frame(r: &mut impl Read) -> io::Result<Vec<u8>> {
    let mut size = [0; 4];
    r.read_exact(&mut size)?;
    let len = u32::from_be_bytes(size) as usize;
    if !(5..=16 * 1024 * 1024).contains(&len) {
        return Err(io::ErrorKind::InvalidData.into());
    }
    let mut data = vec![0; len];
    r.read_exact(&mut data)?;
    Ok(data)
}

impl Drop for Stream {
    fn drop(&mut self) {
        // EOF gives the worker a chance to release held keys before exit.
        self.child.stdin.take();
        for _ in 0..25 {
            if matches!(self.child.try_wait(), Ok(Some(_))) {
                return;
            }
            thread::sleep(Duration::from_millis(10));
        }
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

#[test]
fn bounded_framing() {
    assert_eq!(read_frame(&mut &b"\0\0\0\x05abcde"[..]).unwrap(), b"abcde");
    assert!(read_frame(&mut &b"\xff\xff\xff\xff"[..]).is_err());
    assert!(read_frame(&mut &b"\0\0\0\x05abcd"[..]).is_err());
}
