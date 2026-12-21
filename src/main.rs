mod broker;
mod client;
mod detail;
mod direct;
mod ice;
mod offer;
mod peer;
mod stream;

use std::{
    env,
    io::{self, Read},
    net::Ipv4Addr,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
    thread,
    time::Duration,
};
use subtle::ConstantTimeEq;
use tiny_http::{Header, Method, Request, Response, Server};

type Result<T> = std::result::Result<T, Box<dyn std::error::Error + Send + Sync>>;
#[cfg(target_os = "macos")]
unsafe extern "C" {
    fn lightdesk_mac(worker: bool);
}

#[derive(Clone, Copy, Default, Debug, PartialEq)]
enum Mode {
    #[default]
    Demo,
    View,
    Control,
}

#[derive(Clone, Copy)]
struct Config {
    ip: Ipv4Addr,
    port: u16,
    mode: Mode,
    managed: bool,
    direct: bool,
}

impl Config {
    fn parse(args: &[String]) -> Result<Self> {
        let mut cfg = Self {
            ip: Ipv4Addr::LOCALHOST,
            port: 7040,
            mode: Mode::Demo,
            managed: false,
            direct: false,
        };
        let mut args = args.iter().map(String::as_str);
        while let Some(arg) = args.next() {
            match arg {
                "--bind" => cfg.ip = args.next().ok_or("missing address")?.parse()?,
                "--port" => cfg.port = args.next().ok_or("missing port")?.parse()?,
                "--share" => cfg.mode = Mode::View,
                "--control" if cfg.mode == Mode::View => cfg.mode = Mode::Control,
                "--managed" => cfg.managed = true,
                "--direct" => cfg.direct = true,
                "--demo" => cfg.mode = Mode::Demo,
                _ => return Err(format!("unknown or misplaced argument: {arg}").into()),
            }
        }
        // Only accept loopback and Tailscale's IPv4 range. Signaling relies on the private tunnel.
        if !cfg.ip.is_loopback()
            && (u32::from(cfg.ip) >> 22 != u32::from(Ipv4Addr::new(100, 64, 0, 0)) >> 22)
        {
            return Err("Use localhost or this machine's Tailscale IPv4 address".into());
        }
        if cfg.direct && !cfg.ip.is_loopback() {
            return Err("--direct does not use --bind".into());
        }
        Ok(cfg)
    }
}

fn main() -> Result<()> {
    let args: Vec<_> = env::args().skip(1).collect();
    if args == ["--receive"] {
        return client::receive();
    }
    #[cfg(target_os = "macos")]
    if args
        .first()
        .is_some_and(|s| s == "--worker" || s == "--native-probe")
        || (args.is_empty()
            && env::current_exe()?
                .to_string_lossy()
                .contains(".app/Contents/MacOS/"))
    {
        unsafe { lightdesk_mac(args.first().is_some_and(|s| s == "--worker")) };
        return Ok(());
    }
    if args.iter().any(|s| s == "--help" || s == "-h") {
        println!(
            "lightdesk [--demo | --share [--control]] [--direct | --bind TAILSCALE_IP] [--port 7040]\nDefault: local synthetic demo. Stop with Ctrl+C to revoke the private link."
        );
        return Ok(());
    }
    serve(Config::parse(&args)?)
}

fn serve(cfg: Config) -> Result<()> {
    str0m::crypto::from_feature_flags().install_process_default();
    let stopping = Arc::new(AtomicBool::new(false));
    if cfg.managed {
        let end = stopping.clone();
        thread::spawn(move || {
            let _ = io::stdin().read(&mut [0u8; 1]);
            end.store(true, Ordering::Release);
            // Bound shutdown even if a slow client is still writing its SDP.
            thread::sleep(Duration::from_secs(2));
            std::process::exit(0);
        });
    }
    if cfg.direct {
        return direct::serve(cfg, stopping);
    }
    let server = Server::http((cfg.ip, cfg.port))?;
    let mut secret = [0; 16];
    getrandom::fill(&mut secret).map_err(|_| "no OS random source")?;
    let key = format!("{:032x}", u128::from_be_bytes(secret));
    eprintln!(
        "LightDesk · {:?} · stop to revoke access. Keep this link private.",
        cfg.mode
    );
    println!("http://{}/#{}", server.server_addr(), key);
    let mut session: Option<thread::JoinHandle<()>> = None;
    while !stopping.load(Ordering::Acquire) {
        let Some(mut req) = server.recv_timeout(Duration::from_millis(250))? else {
            continue;
        };
        match (req.method(), req.url()) {
            (&Method::Get, "/") => reply(req, 200, "text/html", include_str!("../web/index.html")),
            (&Method::Get, "/app.js") => reply(
                req,
                200,
                "text/javascript",
                concat!(
                    include_str!("../web/detail.js"),
                    "\n",
                    include_str!("../web/app.js")
                ),
            ),
            (&Method::Get, "/app.css") => {
                reply(req, 200, "text/css", include_str!("../web/app.css"))
            }
            (&Method::Post, "/connect") => {
                let valid = req.headers().iter().any(|h| {
                    h.field.equiv("X-LightDesk-Key")
                        && bool::from(key.as_bytes().ct_eq(h.value.as_bytes()))
                });
                if !valid {
                    reply(req, 401, "text/plain", "邀请链接无效或已过期");
                    continue;
                }
                if session.as_ref().is_some_and(|s| !s.is_finished()) {
                    reply(req, 409, "text/plain", "这台电脑已有会话，请先断开原连接");
                    continue;
                }
                let mut offer = String::new();
                if !matches!(req.body_length(), Some(1..=65536))
                    || req
                        .as_reader()
                        .take(65537)
                        .read_to_string(&mut offer)
                        .is_err()
                {
                    reply(req, 400, "text/plain", "无效的连接请求");
                    continue;
                }
                if stopping.load(Ordering::Acquire) {
                    break;
                }
                match peer::Peer::accept(cfg, &offer) {
                    Ok((peer, answer)) => {
                        session = Some(peer.start(stopping.clone()));
                        reply(req, 200, "application/json", answer);
                    }
                    Err(e) => {
                        eprintln!("Negotiation: {e}");
                        reply(
                            req,
                            400,
                            "text/plain",
                            "无法协商视频，请尝试 H.264 或更换浏览器",
                        );
                    }
                }
            }
            _ => reply(req, 404, "text/plain", "Not found"),
        }
    }
    for _ in 0..20 {
        if session.as_ref().is_none_or(|s| s.is_finished()) {
            break;
        }
        thread::sleep(Duration::from_millis(50));
    }
    Ok(())
}

fn reply(req: Request, status: u16, mime: &str, data: impl Into<String>) {
    let mut res = Response::from_string(data).with_status_code(status);
    for (name, value) in [
        ("Content-Type", format!("{mime}; charset=utf-8").as_str()),
        ("Cache-Control", "no-store"),
        ("X-Content-Type-Options", "nosniff"),
        ("Referrer-Policy", "no-referrer"),
        (
            "Content-Security-Policy",
            "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; media-src 'self' blob:; frame-ancestors 'none'; base-uri 'none'; object-src 'none'",
        ),
    ] {
        res.add_header(Header::from_bytes(name, value).unwrap());
    }
    let _ = req.respond(res);
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn sharing_requires_explicit_opt_in() {
        let parse =
            |s: &str| Config::parse(&s.split_whitespace().map(str::to_string).collect::<Vec<_>>());
        assert_eq!(parse("").unwrap().mode, Mode::Demo);
        assert!(parse("--control").is_err());
        assert_eq!(parse("--direct").unwrap().mode, Mode::Demo);
        assert_eq!(parse("--direct --share").unwrap().mode, Mode::View);
        assert!(parse("--direct --control").is_err());
        assert!(parse("--direct --bind 100.64.0.1").is_err());
        assert!(parse("--bind 0.0.0.0").is_err());
        assert!(parse("--bind 100.128.0.1").is_err());
        assert_eq!(
            parse("--bind 100.64.0.1 --share --control").unwrap().mode,
            Mode::Control
        );
    }
}
