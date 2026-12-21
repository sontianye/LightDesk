// iOS, Android and Windows link the receiver only. No screen capture, input
// injection, local HTTP server or child process implementation.
#![cfg(any(target_os = "ios", target_os = "windows", target_os = "android"))]
mod broker;
mod client;
mod direct;
mod ice;
mod offer;
type Result<T> = std::result::Result<T, Box<dyn std::error::Error + Send + Sync>>;
