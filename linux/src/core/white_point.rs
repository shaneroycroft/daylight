/// Normalized RGB channel multipliers in `[0.0, 1.0]`.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct RgbGains {
    pub red: f64,
    pub green: f64,
    pub blue: f64,
}

impl RgbGains {
    pub const IDENTITY: Self = Self {
        red: 1.0,
        green: 1.0,
        blue: 1.0,
    };
}

/// Channel gains relative to 6500 K, so a 6500 K target leaves the display untouched.
/// Uses the Tanner Helland black-body approximation (matching DaylightCore/WhitePoint.swift).
pub fn gains(kelvin: f64) -> RgbGains {
    let raw = helland(kelvin);
    let reference = helland(6500.0);
    RgbGains {
        red: clamp01(raw.red / reference.red),
        green: clamp01(raw.green / reference.green),
        blue: clamp01(raw.blue / reference.blue),
    }
}

fn helland(kelvin: f64) -> RgbGains {
    let temperature = kelvin.clamp(1_000.0, 40_000.0) / 100.0;
    let (red, green, blue) = if temperature <= 66.0 {
        let r = 1.0;
        let g = 0.3900815787690196 * temperature.ln() - 0.6318414437883094;
        let b = if temperature <= 19.0 {
            0.0
        } else {
            0.5432067891101961 * (temperature - 10.0).ln() - 1.19625408914
        };
        (r, g, b)
    } else {
        let r = 1.2929361860627451 * (temperature - 60.0).powf(-0.1332047592);
        let g = 1.1298908608952941 * (temperature - 60.0).powf(-0.0755148492);
        let b = 1.0;
        (r, g, b)
    };
    RgbGains {
        red: clamp01(red),
        green: clamp01(green),
        blue: clamp01(blue),
    }
}

fn clamp01(v: f64) -> f64 {
    v.clamp(0.0, 1.0)
}
