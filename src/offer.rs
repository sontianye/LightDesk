use crate::Result;
use serde::{Deserialize, Serialize};
#[derive(Deserialize, Serialize)]
pub struct Offer {
    pub sdp: String,
    pub width: u16,
    pub fps: u8,
    pub mbps: u8,
    pub hevc: bool,
    #[serde(default)]
    pub scroll: bool,
}

impl Offer {
    pub fn validate(&self) -> Result<()> {
        if !matches!(self.width, 1280 | 1920 | 2560 | 3840 | 5120)
            || !matches!(self.fps, 30 | 60 | 120)
            || (self.fps == 120 && self.width > 2560)
            || !(2..=60).contains(&self.mbps)
            || (self.width > 3840 && !self.hevc)
        {
            return Err("unsupported quality".into());
        }
        Ok(())
    }
}

#[test]
fn reject_unbounded_capture() {
    let mut o = Offer {
        sdp: String::new(),
        width: 5120,
        fps: 60,
        mbps: 40,
        hevc: false,
        scroll: false,
    };
    assert!(o.validate().is_err());
    o.hevc = true;
    assert!(o.validate().is_ok());
    o.width = 65535;
    assert!(o.validate().is_err());
    o.width = 2560;
    o.fps = 0;
    assert!(o.validate().is_err());
    o.fps = 30;
    o.mbps = 240;
    assert!(o.validate().is_err());
}
