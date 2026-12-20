use std::mem::MaybeUninit;
use std::time::{SystemTime, UNIX_EPOCH};

/// Civil date in a local or fixed timezone.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct CivilDate {
    pub year: i32,
    pub month: u32,
    pub day: u32,
}

impl CivilDate {
    pub fn add_days(self, delta: i64) -> Self {
        let days = days_from_civil(self.year, self.month, self.day) + delta;
        civil_from_days(days)
    }
}

/// Timezone source: either the system's local timezone (via POSIX `localtime_r`/`mktime`)
/// or a fixed UTC offset in seconds (useful for deterministic unit tests).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TimeZone {
    Local,
    FixedOffsetSeconds(i64),
}

impl TimeZone {
    pub fn civil_date(self, unix_secs: f64) -> CivilDate {
        let secs = unix_secs.floor() as i64;
        match self {
            TimeZone::Local => {
                let tm = local_tm(secs);
                CivilDate {
                    year: tm.tm_year + 1900,
                    month: (tm.tm_mon + 1) as u32,
                    day: tm.tm_mday as u32,
                }
            }
            TimeZone::FixedOffsetSeconds(off) => {
                let local = secs + off;
                let days = local.div_euclid(86_400);
                civil_from_days(days)
            }
        }
    }

    pub fn offset_seconds(self, unix_secs: f64) -> i64 {
        let secs = unix_secs.floor() as i64;
        match self {
            TimeZone::Local => local_tm(secs).tm_gmtoff as i64,
            TimeZone::FixedOffsetSeconds(off) => off,
        }
    }

    /// Unix timestamp for `date` at `hour:minute:00` in this timezone (DST-safe for Local).
    pub fn timestamp(self, date: CivilDate, hour: u32, minute: u32) -> f64 {
        match self {
            TimeZone::Local => {
                let mut tm = Tm::zeroed();
                tm.tm_year = date.year - 1900;
                tm.tm_mon = (date.month as i32) - 1;
                tm.tm_mday = date.day as i32;
                tm.tm_hour = hour as i32;
                tm.tm_min = minute as i32;
                tm.tm_sec = 0;
                tm.tm_isdst = -1;
                let t = unsafe { mktime(&mut tm) };
                t as f64
            }
            TimeZone::FixedOffsetSeconds(off) => {
                let days = days_from_civil(date.year, date.month, date.day);
                let local_secs = days * 86_400 + (hour as i64) * 3600 + (minute as i64) * 60;
                (local_secs - off) as f64
            }
        }
    }

    pub fn format_hhmm(self, unix_secs: f64) -> String {
        let secs = unix_secs.round() as i64;
        match self {
            TimeZone::Local => {
                let tm = local_tm(secs);
                format!("{:02}:{:02}", tm.tm_hour, tm.tm_min)
            }
            TimeZone::FixedOffsetSeconds(off) => {
                let local = (secs + off).rem_euclid(86_400);
                let hour = local / 3600;
                let min = (local % 3600) / 60;
                format!("{:02}:{:02}", hour, min)
            }
        }
    }
}

pub fn now_unix() -> f64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs_f64())
        .unwrap_or(0.0)
}

/// Howard Hinnant's civil-to-days algorithm (days since 1970-01-01).
fn days_from_civil(y: i32, m: u32, d: u32) -> i64 {
    let y = y as i64 - if m <= 2 { 1 } else { 0 };
    let era = y.div_euclid(400);
    let yoe = (y - era * 400) as u64;
    let m = m as u64;
    let d = d as u64;
    let doy = (153 * (if m > 2 { m - 3 } else { m + 9 }) + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146_097 + (doe as i64) - 719_468
}

/// Howard Hinnant's days-to-civil algorithm.
fn civil_from_days(z: i64) -> CivilDate {
    let z = z + 719_468;
    let era = z.div_euclid(146_097);
    let doe = (z - era * 146_097) as u64;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let y = (yoe as i64) + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = y + if m <= 2 { 1 } else { 0 };
    CivilDate {
        year: y as i32,
        month: m as u32,
        day: d as u32,
    }
}

#[repr(C)]
#[derive(Clone, Copy)]
struct Tm {
    tm_sec: i32,
    tm_min: i32,
    tm_hour: i32,
    tm_mday: i32,
    tm_mon: i32,
    tm_year: i32,
    tm_wday: i32,
    tm_yday: i32,
    tm_isdst: i32,
    tm_gmtoff: isize,
    tm_zone: *const i8,
}

impl Tm {
    fn zeroed() -> Self {
        unsafe { MaybeUninit::zeroed().assume_init() }
    }
}

extern "C" {
    fn localtime_r(timep: *const isize, result: *mut Tm) -> *mut Tm;
    fn mktime(tm: *mut Tm) -> isize;
}

fn local_tm(secs: i64) -> Tm {
    let t = secs as isize;
    let mut out = Tm::zeroed();
    unsafe {
        localtime_r(&t, &mut out);
    }
    out
}
