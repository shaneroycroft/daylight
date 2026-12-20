use crate::backend::{BackendConfig, BackendKind};
use crate::core::schedule::ColorPoints;
use std::fs;
use std::path::{Path, PathBuf};

#[derive(Debug, Clone)]
pub struct Config {
    pub latitude: Option<f64>,
    pub longitude: Option<f64>,
    pub points: ColorPoints,
    pub wake_minutes: u32,
    pub warm_not_before_minutes: u32,
    pub backend: BackendKind,
    pub warm_led: Option<PathBuf>,
    pub cool_led: Option<PathBuf>,
}

impl Default for Config {
    fn default() -> Self {
        Self {
            latitude: None,
            longitude: None,
            points: ColorPoints::RECOMMENDED,
            wake_minutes: 8 * 60,
            warm_not_before_minutes: 17 * 60,
            backend: BackendKind::Auto,
            warm_led: None,
            cool_led: None,
        }
    }
}

impl Config {
    pub fn default_path() -> PathBuf {
        if let Ok(xdg) = std::env::var("XDG_CONFIG_HOME") {
            if !xdg.is_empty() {
                return PathBuf::from(xdg).join("daylight").join("config.toml");
            }
        }
        let home = std::env::var("HOME").unwrap_or_else(|_| ".".into());
        PathBuf::from(home)
            .join(".config")
            .join("daylight")
            .join("config.toml")
    }

    pub fn backend_config(&self) -> BackendConfig {
        BackendConfig {
            kind: self.backend.clone(),
            warm_led: self.warm_led.clone(),
            cool_led: self.cool_led.clone(),
        }
    }

    pub fn load_or_default(path: &Path) -> Result<Self, String> {
        if !path.exists() {
            return Ok(Self::default());
        }
        let text = fs::read_to_string(path)
            .map_err(|e| format!("read config {}: {e}", path.display()))?;
        Self::parse(&text)
    }

    pub fn parse(text: &str) -> Result<Self, String> {
        let mut cfg = Self::default();
        for (line_no, raw_line) in text.lines().enumerate() {
            let line = raw_line.split('#').next().unwrap_or("").trim();
            if line.is_empty() {
                continue;
            }
            let Some((k, v)) = line.split_once('=') else {
                return Err(format!("config line {}: expected key = value", line_no + 1));
            };
            let key = k.trim();
            let val = unquote(v.trim());
            match key {
                "latitude" => {
                    cfg.latitude = Some(
                        val.parse::<f64>()
                            .map_err(|_| format!("invalid latitude '{val}'"))?,
                    );
                }
                "longitude" => {
                    cfg.longitude = Some(
                        val.parse::<f64>()
                            .map_err(|_| format!("invalid longitude '{val}'"))?,
                    );
                }
                "daytime_k" => {
                    let n = val
                        .parse::<f64>()
                        .map_err(|_| format!("invalid daytime_k '{val}'"))?;
                    cfg.points.daytime = ColorPoints::clamped_kelvin(n);
                }
                "sunset_k" => {
                    let n = val
                        .parse::<f64>()
                        .map_err(|_| format!("invalid sunset_k '{val}'"))?;
                    cfg.points.sunset = ColorPoints::clamped_kelvin(n);
                }
                "bedtime_k" => {
                    let n = val
                        .parse::<f64>()
                        .map_err(|_| format!("invalid bedtime_k '{val}'"))?;
                    cfg.points.bedtime = ColorPoints::clamped_kelvin(n);
                }
                "wake" => {
                    cfg.wake_minutes = parse_hhmm(val)
                        .ok_or_else(|| format!("invalid wake time '{val}' (expected HH:MM)"))?;
                }
                "warm_not_before" => {
                    cfg.warm_not_before_minutes = parse_hhmm(val).ok_or_else(|| {
                        format!("invalid warm_not_before '{val}' (expected HH:MM)")
                    })?;
                }
                "backend" => {
                    cfg.backend = BackendKind::parse(val)
                        .ok_or_else(|| format!("unknown backend '{val}'"))?;
                }
                "warm_led" => {
                    if !val.is_empty() {
                        cfg.warm_led = Some(PathBuf::from(val));
                    }
                }
                "cool_led" => {
                    if !val.is_empty() {
                        cfg.cool_led = Some(PathBuf::from(val));
                    }
                }
                _ => {}
            }
        }
        Ok(cfg)
    }

    pub fn save(&self, path: &Path) -> Result<(), String> {
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent)
                .map_err(|e| format!("create config dir {}: {e}", parent.display()))?;
        }
        let mut out = String::from("# Daylight Linux configuration\n");
        if let (Some(lat), Some(lon)) = (self.latitude, self.longitude) {
            out.push_str(&format!("latitude = {lat:.4}\n"));
            out.push_str(&format!("longitude = {lon:.4}\n"));
        }
        out.push_str(&format!("daytime_k = {}\n", self.points.daytime as u32));
        out.push_str(&format!("sunset_k = {}\n", self.points.sunset as u32));
        out.push_str(&format!("bedtime_k = {}\n", self.points.bedtime as u32));
        out.push_str(&format!("wake = \"{}\"\n", format_hhmm(self.wake_minutes)));
        out.push_str(&format!(
            "warm_not_before = \"{}\"\n",
            format_hhmm(self.warm_not_before_minutes)
        ));
        out.push_str(&format!("backend = \"{}\"\n", self.backend.as_str()));
        if let Some(ref p) = self.warm_led {
            out.push_str(&format!("warm_led = \"{}\"\n", p.display()));
        }
        if let Some(ref p) = self.cool_led {
            out.push_str(&format!("cool_led = \"{}\"\n", p.display()));
        }
        fs::write(path, out).map_err(|e| format!("write config {}: {e}", path.display()))
    }
}

pub fn parse_hhmm(s: &str) -> Option<u32> {
    let (h, m) = s.trim().split_once(':')?;
    let hour: u32 = h.parse().ok()?;
    let min: u32 = m.parse().ok()?;
    if hour < 24 && min < 60 {
        Some(hour * 60 + min)
    } else {
        None
    }
}

pub fn format_hhmm(minutes: u32) -> String {
    format!("{:02}:{:02}", (minutes / 60) % 24, minutes % 60)
}

fn unquote(s: &str) -> &str {
    if s.len() >= 2
        && ((s.starts_with('"') && s.ends_with('"')) || (s.starts_with('\'') && s.ends_with('\'')))
    {
        &s[1..s.len() - 1]
    } else {
        s
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn round_trips_config() {
        let input = r#"
            # Sample config
            latitude = 43.65
            longitude = -79.38
            daytime_k = 6500
            sunset_k = 3400
            bedtime_k = 2300
            wake = "07:30"
            warm_not_before = "17:00"
            backend = "sysfs"
            warm_led = "/sys/class/backlight/warm"
            cool_led = "/sys/class/backlight/cool"
        "#;
        let cfg = Config::parse(input).unwrap();
        assert_eq!(cfg.latitude, Some(43.65));
        assert_eq!(cfg.longitude, Some(-79.38));
        assert_eq!(cfg.wake_minutes, 7 * 60 + 30);
        assert_eq!(cfg.backend, BackendKind::Sysfs);
        assert_eq!(
            cfg.warm_led.as_deref(),
            Some(Path::new("/sys/class/backlight/warm"))
        );
    }
}
