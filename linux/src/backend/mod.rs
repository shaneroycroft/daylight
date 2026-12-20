pub mod sysfs;
pub mod wayland;
pub mod x11;

use crate::core::white_point;
use std::path::PathBuf;

pub trait OutputBackend {
    fn name(&self) -> &'static str;
    fn apply_kelvin(&mut self, kelvin: f64) -> Result<(), String>;
    fn restore(&mut self) -> Result<(), String>;
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum BackendKind {
    Auto,
    Wayland,
    X11,
    Sysfs,
    DryRun,
}

impl BackendKind {
    pub fn parse(s: &str) -> Option<Self> {
        match s.trim().to_ascii_lowercase().as_str() {
            "auto" => Some(Self::Auto),
            "wayland" | "wlr" | "wlr-gamma" => Some(Self::Wayland),
            "x11" | "xrandr" => Some(Self::X11),
            "sysfs" | "eink" | "frontlight" => Some(Self::Sysfs),
            "dry-run" | "dryrun" | "none" => Some(Self::DryRun),
            _ => None,
        }
    }

    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Auto => "auto",
            Self::Wayland => "wayland",
            Self::X11 => "x11",
            Self::Sysfs => "sysfs",
            Self::DryRun => "dry-run",
        }
    }
}

#[derive(Debug, Clone)]
pub struct BackendConfig {
    pub kind: BackendKind,
    pub warm_led: Option<PathBuf>,
    pub cool_led: Option<PathBuf>,
}

pub fn open_backend(cfg: &BackendConfig) -> Result<Box<dyn OutputBackend>, String> {
    match cfg.kind {
        BackendKind::DryRun => Ok(Box::new(DryRunBackend::default())),
        BackendKind::Sysfs => {
            let b = sysfs::SysfsFrontlightBackend::open(
                cfg.warm_led.as_deref(),
                cfg.cool_led.as_deref(),
            )?;
            Ok(Box::new(b))
        }
        BackendKind::Wayland => Ok(Box::new(wayland::WaylandGammaBackend::connect()?)),
        BackendKind::X11 => Ok(Box::new(x11::X11GammaBackend::connect()?)),
        BackendKind::Auto => {
            if cfg.warm_led.is_some() && cfg.cool_led.is_some() {
                if let Ok(b) = sysfs::SysfsFrontlightBackend::open(
                    cfg.warm_led.as_deref(),
                    cfg.cool_led.as_deref(),
                ) {
                    return Ok(Box::new(b));
                }
            }
            if std::env::var_os("WAYLAND_DISPLAY").is_some() {
                if let Ok(b) = wayland::WaylandGammaBackend::connect() {
                    return Ok(Box::new(b));
                }
            }
            if std::env::var_os("DISPLAY").is_some() {
                if let Ok(b) = x11::X11GammaBackend::connect() {
                    return Ok(Box::new(b));
                }
            }
            if let Ok(b) = sysfs::SysfsFrontlightBackend::open(None, None) {
                return Ok(Box::new(b));
            }
            eprintln!("daylightd: no Wayland/X11/sysfs output available; falling back to dry-run");
            Ok(Box::new(DryRunBackend::default()))
        }
    }
}

#[derive(Default)]
pub struct DryRunBackend {
    last_kelvin: Option<i32>,
}

impl OutputBackend for DryRunBackend {
    fn name(&self) -> &'static str {
        "dry-run"
    }

    fn apply_kelvin(&mut self, kelvin: f64) -> Result<(), String> {
        let rounded = kelvin.round() as i32;
        if self.last_kelvin == Some(rounded) {
            return Ok(());
        }
        let g = white_point::gains(kelvin);
        eprintln!(
            "daylightd [dry-run]: apply {}K (r={:.3}, g={:.3}, b={:.3})",
            rounded, g.red, g.green, g.blue
        );
        self.last_kelvin = Some(rounded);
        Ok(())
    }

    fn restore(&mut self) -> Result<(), String> {
        if self.last_kelvin.take().is_some() {
            eprintln!("daylightd [dry-run]: restored original display color");
        }
        Ok(())
    }
}
