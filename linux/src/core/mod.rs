pub mod schedule;
pub mod solar;
pub mod tz;
pub mod white_point;

#[cfg(test)]
mod tests {
    use super::schedule::{ColorPoints, Schedule, SkyPhase};
    use super::solar;
    use super::tz::{CivilDate, TimeZone};
    use super::white_point;

    fn near(value: f64, target: f64, tol: f64, label: &str) {
        assert!(
            (value - target).abs() <= tol,
            "{label}: got {value}, expected {target} (±{tol})"
        );
    }

    #[test]
    fn toronto_september_solar_and_schedule_match_macos_checks() {
        // America/Toronto EDT (UTC-4) on 2026-09-26
        let edt = TimeZone::FixedOffsetSeconds(-4 * 3600);
        let sep26 = CivilDate {
            year: 2026,
            month: 9,
            day: 26,
        };
        let m = solar::moment(43.65, -79.38, sep26, edt);
        let rise = m.sunrise.expect("sunrise");
        let set = m.sunset.expect("sunset");
        let midnight = edt.timestamp(sep26, 0, 0);
        near((rise - midnight) / 60.0, (7 * 60 + 8) as f64, 4.0, "sunrise");
        near((set - midnight) / 60.0, (19 * 60 + 9) as f64, 4.0, "sunset");
        near(m.daylight_seconds() / 3600.0, 12.0, 0.15, "daylight");

        let sched = Schedule::new(ColorPoints::RECOMMENDED, 8 * 60, 17 * 60, 43.65, -79.38, edt);
        near(sched.kelvin_at(edt.timestamp(sep26, 14, 0)), 6500.0, 1.0, "afternoon");
        near(sched.kelvin_at(edt.timestamp(sep26, 8, 0)), 6500.0, 1.0, "wake");
        let at_sunset = sched.kelvin_at(set);
        assert!(at_sunset > 3400.0 && at_sunset < 6500.0, "sunset ramp {at_sunset}");
        near(sched.kelvin_at(edt.timestamp(sep26, 23, 30)), 2300.0, 1.0, "late");
        let before_wake = sched.kelvin_at(edt.timestamp(sep26, 7, 30));
        assert!(before_wake > 2300.0 && before_wake < 6500.0, "morning ramp {before_wake}");

        assert!(!sched.is_ramping(edt.timestamp(sep26, 14, 0)));
        assert!(sched.is_ramping(set));
        assert!(sched.is_ramping(edt.timestamp(sep26, 7, 30)));
        assert_eq!(sched.phase(rise - 50.0 * 60.0), SkyPhase::Night);
        assert_eq!(sched.phase(rise - 40.0 * 60.0), SkyPhase::Rising);
        assert_eq!(sched.phase(rise + 40.0 * 60.0), SkyPhase::Day);
        assert_eq!(sched.phase(set - 30.0 * 60.0), SkyPhase::Setting);
        assert_eq!(sched.phase(set + 20.0 * 60.0), SkyPhase::Night);
    }

    #[test]
    fn white_point_neutral_and_warm_order() {
        let neutral = white_point::gains(6500.0);
        near(neutral.red, 1.0, 0.001, "red");
        near(neutral.green, 1.0, 0.001, "green");
        near(neutral.blue, 1.0, 0.001, "blue");

        let warm = white_point::gains(1900.0);
        assert!(warm.red > warm.green && warm.green > warm.blue);
    }

    #[test]
    fn winter_floor_and_polar_extremes() {
        let est = TimeZone::FixedOffsetSeconds(-5 * 3600);
        let dec21 = CivilDate {
            year: 2026,
            month: 12,
            day: 21,
        };
        let winter_sun = solar::moment(43.65, -79.38, dec21, est);
        let set = winter_sun.sunset.expect("winter sunset");
        let floor = est.timestamp(dec21, 17, 0);
        assert!(set < floor);

        let held = Schedule::new(ColorPoints::RECOMMENDED, 8 * 60, 17 * 60, 43.65, -79.38, est);
        let open = Schedule::new(ColorPoints::RECOMMENDED, 8 * 60, 0, 43.65, -79.38, est);
        let natural = set - 20.0 * 60.0;
        near(held.kelvin_at(natural), 6500.0, 1.0, "winter floor");
        assert!(open.kelvin_at(natural) < 6400.0);
        assert!(!held.is_ramping(natural));
        assert!(held.is_ramping(floor + 10.0 * 60.0));

        let utc = TimeZone::FixedOffsetSeconds(0);
        let jun21 = CivilDate {
            year: 2026,
            month: 6,
            day: 21,
        };
        assert!(solar::moment(78.22, 15.65, jun21, utc).always_up);
        assert!(solar::moment(78.22, 15.65, dec21, utc).always_down);
    }
}
