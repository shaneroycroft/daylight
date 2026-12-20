use super::solar::{self, SolarMoment};
use super::tz::{CivilDate, TimeZone};
use std::collections::HashMap;

pub const MINIMUM_KELVIN: f64 = 1900.0;
pub const MAXIMUM_KELVIN: f64 = 6500.0;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ColorPoints {
    pub daytime: f64,
    pub sunset: f64,
    pub bedtime: f64,
}

impl ColorPoints {
    pub const RECOMMENDED: Self = Self {
        daytime: 6500.0,
        sunset: 3400.0,
        bedtime: 2300.0,
    };
    pub const HALOGEN: Self = Self {
        daytime: 6500.0,
        sunset: 4000.0,
        bedtime: 2700.0,
    };
    pub const CANDLELIGHT: Self = Self {
        daytime: 6500.0,
        sunset: 2300.0,
        bedtime: 1900.0,
    };
    pub const EMBER: Self = Self {
        daytime: 5500.0,
        sunset: 1900.0,
        bedtime: 1900.0,
    };

    pub fn preset(name: &str) -> Option<Self> {
        match name.to_ascii_lowercase().as_str() {
            "recommended" => Some(Self::RECOMMENDED),
            "halogen" => Some(Self::HALOGEN),
            "candlelight" => Some(Self::CANDLELIGHT),
            "ember" => Some(Self::EMBER),
            _ => None,
        }
    }

    pub fn preset_name(&self) -> &'static str {
        if *self == Self::RECOMMENDED {
            "Recommended"
        } else if *self == Self::HALOGEN {
            "Halogen"
        } else if *self == Self::CANDLELIGHT {
            "Candlelight"
        } else if *self == Self::EMBER {
            "Ember"
        } else {
            "Custom"
        }
    }

    pub fn clamped_kelvin(value: f64) -> f64 {
        let stepped = (value.clamp(MINIMUM_KELVIN, MAXIMUM_KELVIN) / 50.0).round() * 50.0;
        stepped.clamp(MINIMUM_KELVIN, MAXIMUM_KELVIN)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SkyPhase {
    Night,
    Rising,
    Day,
    Setting,
}

impl SkyPhase {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Night => "night",
            Self::Rising => "rising",
            Self::Day => "day",
            Self::Setting => "setting",
        }
    }

    pub fn icon(self) -> &'static str {
        match self {
            Self::Night => "☾",
            Self::Rising => "🌅",
            Self::Day => "☀",
            Self::Setting => "🌇",
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct UpcomingChange {
    pub timestamp: f64,
    pub label: &'static str,
}

#[derive(Debug, Clone, Copy)]
pub struct Schedule {
    pub points: ColorPoints,
    pub wake_minutes: u32,
    pub warm_not_before_minutes: u32,
    pub latitude: f64,
    pub longitude: f64,
    pub tz: TimeZone,
}

#[derive(Clone, Copy)]
struct DayInfo {
    moment: SolarMoment,
    wake: f64,
    color_sunset: Option<f64>,
}

impl Schedule {
    pub fn new(
        points: ColorPoints,
        wake_minutes: u32,
        warm_not_before_minutes: u32,
        latitude: f64,
        longitude: f64,
        tz: TimeZone,
    ) -> Self {
        Self {
            points,
            wake_minutes: wake_minutes.min(23 * 60 + 59),
            warm_not_before_minutes: warm_not_before_minutes.min(23 * 60 + 59),
            latitude,
            longitude,
            tz,
        }
    }

    pub fn kelvin_at(&self, now: f64) -> f64 {
        let mut cache = HashMap::new();
        self.kelvin_cached(now, &mut cache)
    }

    pub fn is_ramping(&self, now: f64) -> bool {
        let mut cache = HashMap::new();
        let today_date = self.tz.civil_date(now);
        let today = self.day_info(today_date, &mut cache);
        if today.moment.always_up || today.moment.always_down {
            return false;
        }
        if in_evening_ramp(now, today.color_sunset) {
            return true;
        }
        let yesterday = self.day_info(today_date.add_days(-1), &mut cache);
        if in_evening_ramp(now, yesterday.color_sunset) {
            return true;
        }
        now >= today.wake - 3600.0 && now < today.wake
    }

    pub fn next_sunrise(&self, after: f64) -> Option<f64> {
        let base = self.tz.civil_date(after);
        for offset in 0..=2 {
            let m = solar::moment(self.latitude, self.longitude, base.add_days(offset), self.tz);
            if let Some(rise) = m.sunrise {
                if rise > after {
                    return Some(rise);
                }
            }
        }
        None
    }

    pub fn next_wake(&self, after: f64) -> f64 {
        let base = self.tz.civil_date(after);
        let today_wake = self.wake_on(base);
        if today_wake > after {
            today_wake
        } else {
            self.wake_on(base.add_days(1))
        }
    }

    pub fn upcoming_change(&self, after: f64) -> Option<UpcomingChange> {
        let mut cache = HashMap::new();
        let base = self.tz.civil_date(after);
        let mut best: Option<UpcomingChange> = None;
        for offset in -1..=1 {
            let info = self.day_info(base.add_days(offset), &mut cache);
            if info.moment.always_up || info.moment.always_down {
                continue;
            }
            if let Some(sunset) = info.color_sunset {
                consider_change(sunset + 1800.0, "sunset", after, &mut best);
                consider_change(sunset + 7200.0, "bedtime", after, &mut best);
            }
            consider_change(info.wake, "daytime", after, &mut best);
        }
        best
    }

    pub fn next_event(&self, after: f64) -> f64 {
        let mut cache = HashMap::new();
        let base = self.tz.civil_date(after);
        let mut best: Option<f64> = None;
        let mut consider = |candidate: Option<f64>| {
            if let Some(c) = candidate {
                if c > after && best.map_or(true, |b| c < b) {
                    best = Some(c);
                }
            }
        };
        for offset in -1..=1 {
            let info = self.day_info(base.add_days(offset), &mut cache);
            let m = info.moment;
            consider(m.sunrise);
            consider(m.sunset);
            if let Some(rise) = m.sunrise {
                consider(Some(rise - 45.0 * 60.0));
                consider(Some(rise + 30.0 * 60.0));
            }
            if let Some(set) = m.sunset {
                consider(Some(set - 60.0 * 60.0));
            }
            if let Some(color) = info.color_sunset {
                consider(Some(color - 30.0 * 60.0));
                consider(Some(color + 30.0 * 60.0));
                consider(Some(color + 120.0 * 60.0));
            }
            consider(Some(info.wake));
            consider(Some(info.wake - 60.0 * 60.0));
        }
        best.unwrap_or(after + 15.0 * 60.0)
    }

    pub fn phase(&self, now: f64) -> SkyPhase {
        let base = self.tz.civil_date(now);
        let today = solar::moment(self.latitude, self.longitude, base, self.tz);
        if today.always_up {
            return SkyPhase::Day;
        }
        if today.always_down {
            return SkyPhase::Night;
        }
        let tomorrow = solar::moment(self.latitude, self.longitude, base.add_days(1), self.tz);
        let yesterday = solar::moment(self.latitude, self.longitude, base.add_days(-1), self.tz);

        if is_setting(now, today.sunset) || is_setting(now, tomorrow.sunset) {
            return SkyPhase::Setting;
        }
        if is_rising(now, yesterday.sunrise)
            || is_rising(now, today.sunrise)
            || is_rising(now, tomorrow.sunrise)
        {
            return SkyPhase::Rising;
        }
        if is_up(now, today) {
            SkyPhase::Day
        } else {
            SkyPhase::Night
        }
    }

    fn day_info(&self, date: CivilDate, cache: &mut HashMap<CivilDate, DayInfo>) -> DayInfo {
        if let Some(&info) = cache.get(&date) {
            return info;
        }
        let m = solar::moment(self.latitude, self.longitude, date, self.tz);
        let wake = self.wake_on(date);
        let color_sunset = m.sunset.map(|sunset| {
            let sunset_date = self.tz.civil_date(sunset);
            let earliest_start = self.tz.timestamp(
                sunset_date,
                self.warm_not_before_minutes / 60,
                self.warm_not_before_minutes % 60,
            );
            let earliest_sunset = earliest_start + 30.0 * 60.0;
            if sunset >= earliest_sunset {
                sunset
            } else {
                earliest_sunset
            }
        });
        let info = DayInfo {
            moment: m,
            wake,
            color_sunset,
        };
        cache.insert(date, info);
        info
    }

    fn kelvin_cached(&self, now: f64, cache: &mut HashMap<CivilDate, DayInfo>) -> f64 {
        let today_date = self.tz.civil_date(now);
        let today = self.day_info(today_date, cache);
        if today.moment.always_up {
            return self.points.daytime;
        }
        if today.moment.always_down {
            return self.points.bedtime;
        }

        let wake_today = today.wake;
        let sunset = today.color_sunset;

        if let Some(set) = sunset {
            if now >= set {
                let next_wake = self.day_info(today_date.add_days(1), cache).wake;
                return self.night(now, set, next_wake);
            }
        }
        if let Some(rise) = today.moment.sunrise {
            if now < rise {
                let yesterday = self.day_info(today_date.add_days(-1), cache);
                if let Some(set) = yesterday.color_sunset {
                    return self.night(now, set, wake_today);
                }
                return self.points.bedtime;
            }
        }
        if now < wake_today {
            return self.morning(now, wake_today);
        }
        if let Some(set) = sunset {
            let ramp_start = set - 30.0 * 60.0;
            if now < ramp_start {
                return self.points.daytime;
            }
            let t = (now - ramp_start) / 3600.0;
            return lerp(self.points.daytime, self.points.sunset, t);
        }
        self.points.daytime
    }

    fn wake_on(&self, date: CivilDate) -> f64 {
        self.tz
            .timestamp(date, self.wake_minutes / 60, self.wake_minutes % 60)
    }

    fn night(&self, now: f64, sunset: f64, next_wake: f64) -> f64 {
        let to_sunset = sunset + 30.0 * 60.0;
        let to_bed = sunset + 120.0 * 60.0;
        let morning_start = next_wake - 60.0 * 60.0;

        if now < to_sunset {
            let start = sunset - 30.0 * 60.0;
            let t = (now - start) / (to_sunset - start);
            return lerp(self.points.daytime, self.points.sunset, t);
        }
        if now < to_bed {
            let t = (now - to_sunset) / (to_bed - to_sunset);
            return lerp(self.points.sunset, self.points.bedtime, t);
        }
        if now < morning_start || morning_start <= to_bed {
            return self.points.bedtime;
        }
        if now < next_wake {
            let t = (now - morning_start) / (next_wake - morning_start);
            return lerp(self.points.bedtime, self.points.daytime, t);
        }
        self.points.daytime
    }

    fn morning(&self, now: f64, wake: f64) -> f64 {
        let start = wake - 60.0 * 60.0;
        if now < start {
            return self.points.bedtime;
        }
        let t = (now - start) / (wake - start);
        lerp(self.points.bedtime, self.points.daytime, t)
    }
}

fn in_evening_ramp(now: f64, sunset: Option<f64>) -> bool {
    match sunset {
        Some(set) => now >= set - 30.0 * 60.0 && now < set + 120.0 * 60.0,
        None => false,
    }
}

fn consider_change(
    when: f64,
    label: &'static str,
    after: f64,
    best: &mut Option<UpcomingChange>,
) {
    if when <= after {
        return;
    }
    if best.as_ref().map_or(true, |b| when < b.timestamp) {
        *best = Some(UpcomingChange {
            timestamp: when,
            label,
        });
    }
}

fn is_setting(now: f64, sunset: Option<f64>) -> bool {
    sunset.map_or(false, |s| now < s && (s - now) < 3600.0)
}

fn is_rising(now: f64, sunrise: Option<f64>) -> bool {
    sunrise.map_or(false, |r| now >= r - 45.0 * 60.0 && now < r + 30.0 * 60.0)
}

fn is_up(now: f64, m: SolarMoment) -> bool {
    match (m.sunrise, m.sunset) {
        (Some(rise), Some(set)) if rise <= set => now >= rise && now < set,
        (Some(rise), Some(set)) => now >= rise || now < set,
        _ => false,
    }
}

fn lerp(a: f64, b: f64, t: f64) -> f64 {
    a + (b - a) * t.clamp(0.0, 1.0)
}
