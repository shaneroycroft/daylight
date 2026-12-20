use super::OutputBackend;
use crate::core::schedule::{MAXIMUM_KELVIN, MINIMUM_KELVIN};
use std::fs;
use std::path::{Path, PathBuf};

/// Dual warm/cool frontlight LED backend for E-Ink devices (e.g., Minimal Phone 2).
/// Preserves the user's current total frontlight brightness while shifting the
/// warm/cool LED ratio according to Daylight's Kelvin curve.
pub struct SysfsFrontlightBackend {
    warm_dir: PathBuf,
    cool_dir: PathBuf,
    warm_max: u64,
    cool_max: u64,
    saved_warm: Option<u64>,
    saved_cool: Option<u64>,
    last_written: Option<(u64, u64)>,
}

impl SysfsFrontlightBackend {
    pub fn open(warm: Option<&Path>, cool: Option<&Path>) -> Result<Self, String> {
        let (warm_dir, cool_dir) = match (warm, cool) {
            (Some(w), Some(c)) => (w.to_path_buf(), c.to_path_buf()),
            _ => discover_dual_frontlight()?,
        };
        let warm_max = read_u64(&warm_dir.join("max_brightness"))?;
        let cool_max = read_u64(&cool_dir.join("max_brightness"))?;
        if warm_max == 0 || cool_max == 0 {
            return Err("sysfs max_brightness must be > 0".into());
        }
        Ok(Self {
            warm_dir,
            cool_dir,
            warm_max,
            cool_max,
            saved_warm: None,
            saved_cool: None,
            last_written: None,
        })
    }

    fn read_current(&self) -> Result<(u64, u64), String> {
        let w = read_u64(&self.warm_dir.join("brightness"))?;
        let c = read_u64(&self.cool_dir.join("brightness"))?;
        Ok((w, c))
    }

    fn write_values(&mut self, warm: u64, cool: u64) -> Result<(), String> {
        if self.last_written == Some((warm, cool)) {
            return Ok(());
        }
        fs::write(self.warm_dir.join("brightness"), format!("{warm}\n"))
            .map_err(|e| format!("write warm brightness ({}): {e}", self.warm_dir.display()))?;
        fs::write(self.cool_dir.join("brightness"), format!("{cool}\n"))
            .map_err(|e| format!("write cool brightness ({}): {e}", self.cool_dir.display()))?;
        self.last_written = Some((warm, cool));
        Ok(())
    }
}

impl OutputBackend for SysfsFrontlightBackend {
    fn name(&self) -> &'static str {
        "sysfs"
    }

    fn apply_kelvin(&mut self, kelvin: f64) -> Result<(), String> {
        let (cur_w, cur_c) = self.read_current()?;
        if self.saved_warm.is_none() {
            self.saved_warm = Some(cur_w);
            self.saved_cool = Some(cur_c);
        }
        // Preserve user's current combined brightness level; never turn on a 0-brightness frontlight.
        let total = (cur_w as f64 / self.warm_max as f64) + (cur_c as f64 / self.cool_max as f64);
        if total <= 0.0 {
            return Ok(());
        }
        let level = total.clamp(0.0, 1.0);
        let warmth = ((MAXIMUM_KELVIN - kelvin.clamp(MINIMUM_KELVIN, MAXIMUM_KELVIN))
            / (MAXIMUM_KELVIN - MINIMUM_KELVIN))
            .clamp(0.0, 1.0);
        let target_w = ((level * warmth) * self.warm_max as f64).round() as u64;
        let target_c = ((level * (1.0 - warmth)) * self.cool_max as f64).round() as u64;
        self.write_values(target_w.min(self.warm_max), target_c.min(self.cool_max))
    }

    fn restore(&mut self) -> Result<(), String> {
        if let (Some(w), Some(c)) = (self.saved_warm.take(), self.saved_cool.take()) {
            self.last_written = None;
            self.write_values(w, c)?;
        }
        Ok(())
    }
}

fn read_u64(path: &Path) -> Result<u64, String> {
    let raw = fs::read_to_string(path).map_err(|e| format!("read {}: {e}", path.display()))?;
    raw.trim()
        .parse::<u64>()
        .map_err(|e| format!("parse {}: {e}", path.display()))
}

fn discover_dual_frontlight() -> Result<(PathBuf, PathBuf), String> {
    for base in ["/sys/class/backlight", "/sys/class/leds"] {
        let Ok(entries) = fs::read_dir(base) else {
            continue;
        };
        let mut warm: Option<PathBuf> = None;
        let mut cool: Option<PathBuf> = None;
        for entry in entries.flatten() {
            let name = entry.file_name().to_string_lossy().to_ascii_lowercase();
            let path = entry.path();
            if !path.join("brightness").exists() || !path.join("max_brightness").exists() {
                continue;
            }
            if warm.is_none() && (name.contains("warm") || name.contains("amber")) {
                warm = Some(path);
            } else if cool.is_none()
                && (name.contains("cool") || name.contains("cold") || name.contains("white"))
            {
                cool = Some(path);
            }
        }
        if let (Some(w), Some(c)) = (warm, cool) {
            return Ok((w, c));
        }
    }
    Err("no dual warm/cool sysfs frontlight devices found".into())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{SystemTime, UNIX_EPOCH};

    #[test]
    fn shifts_warm_cool_ratio_and_restores() {
        let stamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let root = std::env::temp_dir().join(format!("daylight_sysfs_test_{stamp}"));
        let warm = root.join("frontlight-warm");
        let cool = root.join("frontlight-cool");
        fs::create_dir_all(&warm).unwrap();
        fs::create_dir_all(&cool).unwrap();
        fs::write(warm.join("max_brightness"), "100\n").unwrap();
        fs::write(cool.join("max_brightness"), "100\n").unwrap();
        fs::write(warm.join("brightness"), "0\n").unwrap();
        fs::write(cool.join("brightness"), "80\n").unwrap();

        let mut backend = SysfsFrontlightBackend::open(Some(&warm), Some(&cool)).unwrap();
        backend.apply_kelvin(1900.0).unwrap();
        assert_eq!(read_u64(&warm.join("brightness")).unwrap(), 80);
        assert_eq!(read_u64(&cool.join("brightness")).unwrap(), 0);

        backend.apply_kelvin(4200.0).unwrap();
        let w = read_u64(&warm.join("brightness")).unwrap();
        let c = read_u64(&cool.join("brightness")).unwrap();
        assert_eq!(w + c, 80);
        assert!(w == 40 && c == 40);

        backend.restore().unwrap();
        assert_eq!(read_u64(&warm.join("brightness")).unwrap(), 0);
        assert_eq!(read_u64(&cool.join("brightness")).unwrap(), 80);

        let _ = fs::remove_dir_all(&root);
    }
}
