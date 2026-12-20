use super::tz::{CivilDate, TimeZone};
use std::f64::consts::PI;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SolarMoment {
    pub sunrise: Option<f64>,
    pub sunset: Option<f64>,
    pub always_up: bool,
    pub always_down: bool,
}

impl SolarMoment {
    pub fn daylight_seconds(&self) -> f64 {
        match (self.sunrise, self.sunset) {
            (Some(rise), Some(set)) => set - rise,
            _ if self.always_up => 86_400.0,
            _ => 0.0,
        }
    }
}

enum Event {
    Hours(f64),
    AlwaysUp,
    AlwaysDown,
}

/// Sunrise and sunset for `date` in `tz`. Official zenith is 90.833°.
/// Direct port of DaylightCore/Solar.swift.
pub fn moment(latitude: f64, longitude: f64, date: CivilDate, tz: TimeZone) -> SolarMoment {
    let doy = day_number(date.year, date.month, date.day);
    let lng_hour = longitude / 15.0;

    let rising = event(doy, lng_hour, latitude, true);
    let setting = event(doy, lng_hour, latitude, false);

    match (rising, setting) {
        (Event::AlwaysUp, _) | (_, Event::AlwaysUp) => SolarMoment {
            sunrise: None,
            sunset: None,
            always_up: true,
            always_down: false,
        },
        (Event::AlwaysDown, _) | (_, Event::AlwaysDown) => SolarMoment {
            sunrise: None,
            sunset: None,
            always_up: false,
            always_down: true,
        },
        (Event::Hours(rise), Event::Hours(set)) => SolarMoment {
            sunrise: Some(resolve_date(date, rise, tz)),
            sunset: Some(resolve_date(date, set, tz)),
            always_up: false,
            always_down: false,
        },
    }
}

fn event(day_of_year: f64, lng_hour: f64, latitude: f64, rising: bool) -> Event {
    let approximate = if rising {
        day_of_year + ((6.0 - lng_hour) / 24.0)
    } else {
        day_of_year + ((18.0 - lng_hour) / 24.0)
    };
    let anomaly = (0.9856 * approximate) - 3.289;
    let mut longitude = anomaly
        + (1.916 * sin_deg(anomaly))
        + (0.020 * sin_deg(2.0 * anomaly))
        + 282.634;
    longitude = wrap(longitude, 360.0);

    let mut right_ascension = (0.91764 * tan_deg(longitude)).atan() * 180.0 / PI;
    right_ascension = wrap(right_ascension, 360.0);
    let longitude_quadrant = (longitude / 90.0).floor() * 90.0;
    let ascension_quadrant = (right_ascension / 90.0).floor() * 90.0;
    right_ascension = (right_ascension + (longitude_quadrant - ascension_quadrant)) / 15.0;

    let sin_declination = 0.39782 * sin_deg(longitude);
    let cos_declination = sin_declination.asin().cos();
    let cos_hour = (cos_deg(90.833) - (sin_declination * sin_deg(latitude)))
        / (cos_declination * cos_deg(latitude));
    if cos_hour > 1.0 {
        return Event::AlwaysDown;
    }
    if cos_hour < -1.0 {
        return Event::AlwaysUp;
    }

    let mut hour_angle = cos_hour.acos() * 180.0 / PI;
    if rising {
        hour_angle = 360.0 - hour_angle;
    }
    hour_angle /= 15.0;

    let mut universal = hour_angle + right_ascension - (0.06571 * approximate) - 6.622;
    universal -= lng_hour;
    Event::Hours(universal)
}

fn day_number(year: i32, month: u32, day: u32) -> f64 {
    let n1 = (275.0 * (month as f64) / 9.0).floor();
    let n2 = (((month + 9) as f64) / 12.0).floor();
    let n3 = 1.0 + (((year as f64) - 4.0 * ((year as f64) / 4.0).floor() + 2.0) / 3.0).floor();
    n1 - (n2 * n3) + (day as f64) - 30.0
}

fn resolve_date(date: CivilDate, universal_hours: f64, tz: TimeZone) -> f64 {
    let noon = tz.timestamp(date, 12, 0);
    let offset_hours = (tz.offset_seconds(noon) as f64) / 3600.0;
    let mut local = wrap(universal_hours, 24.0) + offset_hours;
    let mut shift = 0i32;
    while local < 0.0 {
        local += 24.0;
        shift -= 1;
    }
    while local >= 24.0 {
        local -= 24.0;
        shift += 1;
    }
    let midnight = tz.timestamp(date, 0, 0);
    midnight + ((shift as f64) * 24.0 + local) * 3600.0
}

fn wrap(value: f64, modulus: f64) -> f64 {
    let rem = value % modulus;
    if rem < 0.0 {
        rem + modulus
    } else {
        rem
    }
}

fn sin_deg(d: f64) -> f64 {
    (d * PI / 180.0).sin()
}

fn cos_deg(d: f64) -> f64 {
    (d * PI / 180.0).cos()
}

fn tan_deg(d: f64) -> f64 {
    (d * PI / 180.0).tan()
}
