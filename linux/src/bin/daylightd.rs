use daylight::backend::{open_backend, BackendKind, OutputBackend};
use daylight::config::{format_hhmm, parse_hhmm, Config};
use daylight::core::schedule::{ColorPoints, Schedule, SkyPhase, MAXIMUM_KELVIN, MINIMUM_KELVIN};
use daylight::core::tz::{now_unix, TimeZone};
use daylight::ipc::{default_socket_path, read_command, write_err, write_ok};
use std::fs;
use std::os::fd::AsRawFd;
use std::os::unix::net::UnixListener;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};

static STOP: AtomicBool = AtomicBool::new(false);

extern "C" fn handle_signal(_sig: i32) {
    STOP.store(true, Ordering::SeqCst);
}

struct Daemon {
    config_path: PathBuf,
    config: Config,
    backend: Box<dyn OutputBackend>,
    paused_until: Option<f64>,
    nudge_offset: f64,
    nudge_until: Option<f64>,
    preview_kelvin: Option<f64>,
    applied_kelvin: i32,
    phase: SkyPhase,
    last_error: Option<String>,
    should_quit: bool,
}

impl Daemon {
    fn schedule(&self) -> Option<Schedule> {
        let (lat, lon) = (self.config.latitude?, self.config.longitude?);
        Some(Schedule::new(
            self.config.points,
            self.config.wake_minutes,
            self.config.warm_not_before_minutes,
            lat,
            lon,
            TimeZone::Local,
        ))
    }

    fn is_paused(&self, now: f64) -> bool {
        self.paused_until.map_or(false, |until| until > now)
    }

    fn tick(&mut self) -> i32 {
        let now = now_unix();
        if self.paused_until.map_or(false, |u| u <= now) {
            self.paused_until = None;
        }
        if self.nudge_until.map_or(false, |u| now >= u) {
            self.nudge_offset = 0.0;
            self.nudge_until = None;
        }

        let Some(sched) = self.schedule() else {
            self.phase = SkyPhase::Night;
            self.applied_kelvin = 6500;
            if let Some(preview) = self.preview_kelvin {
                self.apply_or_record(preview);
            } else {
                let _ = self.backend.restore();
            }
            return 60_000;
        };

        let scheduled = (sched.kelvin_at(now) + self.nudge_offset)
            .clamp(MINIMUM_KELVIN, MAXIMUM_KELVIN);
        self.applied_kelvin = scheduled.round() as i32;
        self.phase = sched.phase(now);

        if self.is_paused(now) {
            if let Err(e) = self.backend.restore() {
                self.last_error = Some(e);
            } else {
                self.last_error = None;
            }
        } else if let Some(preview) = self.preview_kelvin {
            self.apply_or_record(preview);
        } else {
            self.apply_or_record(scheduled);
        }

        let until_event = (sched.next_event(now) - now + 0.4).max(1.0);
        let secs = if let Some(until) = self.paused_until {
            if until > now {
                (until - now + 0.4).max(1.0).min(6.0 * 3600.0)
            } else {
                until_event.min(6.0 * 3600.0)
            }
        } else if sched.is_ramping(now) {
            until_event.min(30.0)
        } else {
            until_event.min(6.0 * 3600.0)
        };
        (secs * 1000.0).clamp(1000.0, 21_600_000.0) as i32
    }

    fn apply_or_record(&mut self, kelvin: f64) {
        match self.backend.apply_kelvin(kelvin) {
            Ok(()) => self.last_error = None,
            Err(e) => {
                eprintln!("daylightd: {e}");
                self.last_error = Some(e);
            }
        }
    }

    fn handle_command(&mut self, cmd: &str) -> Result<String, String> {
        let parts: Vec<&str> = cmd.split_whitespace().collect();
        if parts.is_empty() {
            return Err("empty command".into());
        }
        let now = now_unix();
        match parts[0] {
            "status" => {
                let mode = parts.get(1).copied().unwrap_or("");
                Ok(self.format_status(now, mode))
            }
            "pause" => {
                let arg = parts.get(1).copied().unwrap_or("1h");
                let until = match arg {
                    "sunrise" => self
                        .schedule()
                        .and_then(|s| s.next_sunrise(now))
                        .ok_or_else(|| "sunrise pause unavailable (check location)".to_string())?,
                    "wake" => self
                        .schedule()
                        .map(|s| s.next_wake(now))
                        .unwrap_or(now + 8.0 * 3600.0),
                    other => now + parse_duration_secs(other)?,
                };
                self.paused_until = Some(until);
                self.preview_kelvin = None;
                let _ = self.backend.restore();
                Ok(format!(
                    "Paused until {}",
                    TimeZone::Local.format_hhmm(until)
                ))
            }
            "resume" => {
                self.paused_until = None;
                Ok("Resumed".into())
            }
            "nudge" => {
                let arg = parts
                    .get(1)
                    .copied()
                    .ok_or_else(|| "usage: nudge <+50|-50|reset>".to_string())?;
                if arg == "reset" || arg == "0" {
                    self.nudge_offset = 0.0;
                    self.nudge_until = None;
                    return Ok("Nudge reset".into());
                }
                let delta: f64 = arg
                    .parse()
                    .map_err(|_| format!("invalid nudge delta '{arg}'"))?;
                let base = self
                    .schedule()
                    .map(|s| s.kelvin_at(now))
                    .unwrap_or(MAXIMUM_KELVIN);
                let target = (base + self.nudge_offset + delta).clamp(MINIMUM_KELVIN, MAXIMUM_KELVIN);
                let next_offset = (target - base).clamp(-2000.0, 2000.0);
                self.nudge_offset = if next_offset.abs() < 1.0 { 0.0 } else { next_offset };
                self.nudge_until = if self.nudge_offset == 0.0 {
                    None
                } else {
                    Some(
                        self.schedule()
                            .map(|s| s.next_wake(now))
                            .unwrap_or(now + 12.0 * 3600.0),
                    )
                };
                Ok(format!(
                    "Now {}K (nudge {:+.0}K)",
                    target.round() as i32,
                    self.nudge_offset
                ))
            }
            "preview" => {
                let arg = parts
                    .get(1)
                    .copied()
                    .ok_or_else(|| "usage: preview <kelvin|off>".to_string())?;
                if arg == "off" || arg == "stop" {
                    self.preview_kelvin = None;
                    Ok("Preview ended".into())
                } else {
                    let k: f64 = arg
                        .parse()
                        .map_err(|_| format!("invalid kelvin '{arg}'"))?;
                    let clamped = ColorPoints::clamped_kelvin(k);
                    self.preview_kelvin = Some(clamped);
                    Ok(format!("Previewing {}K", clamped as u32))
                }
            }
            "preset" => {
                let name = parts
                    .get(1)
                    .copied()
                    .ok_or_else(|| "usage: preset <recommended|halogen|candlelight|ember>".to_string())?;
                let pts = ColorPoints::preset(name)
                    .ok_or_else(|| format!("unknown preset '{name}'"))?;
                self.config.points = pts;
                let _ = self.config.save(&self.config_path);
                Ok(format!("Preset set to {}", pts.preset_name()))
            }
            "set" => self.handle_set(&parts[1..]),
            "reload" => {
                let reloaded = Config::load_or_default(&self.config_path)?;
                self.config = reloaded;
                Ok("Configuration reloaded".into())
            }
            "quit" => {
                self.should_quit = true;
                Ok("Shutting down daylightd".into())
            }
            other => Err(format!("unknown command '{other}'")),
        }
    }

    fn handle_set(&mut self, args: &[&str]) -> Result<String, String> {
        let Some(&field) = args.first() else {
            return Err("usage: set <daytime|sunset|bedtime|wake|warm-after|location> <value>".into());
        };
        match field {
            "daytime" | "sunset" | "bedtime" => {
                let raw = args.get(1).copied().ok_or("missing kelvin value")?;
                let k: f64 = raw.parse().map_err(|_| format!("invalid kelvin '{raw}'"))?;
                let stepped = ColorPoints::clamped_kelvin(k);
                match field {
                    "daytime" => self.config.points.daytime = stepped,
                    "sunset" => self.config.points.sunset = stepped,
                    _ => self.config.points.bedtime = stepped,
                }
                self.config.save(&self.config_path)?;
                Ok(format!("{field} set to {}K", stepped as u32))
            }
            "wake" => {
                let raw = args.get(1).copied().ok_or("missing HH:MM time")?;
                let mins = parse_hhmm(raw).ok_or_else(|| format!("invalid time '{raw}'"))?;
                self.config.wake_minutes = mins;
                self.config.save(&self.config_path)?;
                Ok(format!("wake set to {}", format_hhmm(mins)))
            }
            "warm-after" | "warm_not_before" => {
                let raw = args.get(1).copied().ok_or("missing HH:MM time")?;
                let mins = parse_hhmm(raw).ok_or_else(|| format!("invalid time '{raw}'"))?;
                self.config.warm_not_before_minutes = mins;
                self.config.save(&self.config_path)?;
                Ok(format!("warm_not_before set to {}", format_hhmm(mins)))
            }
            "location" => {
                let lat: f64 = args
                    .get(1)
                    .ok_or("usage: set location <lat> <lon>")?
                    .parse()
                    .map_err(|_| "invalid latitude")?;
                let lon: f64 = args
                    .get(2)
                    .ok_or("usage: set location <lat> <lon>")?
                    .parse()
                    .map_err(|_| "invalid longitude")?;
                self.config.latitude = Some(lat);
                self.config.longitude = Some(lon);
                self.config.save(&self.config_path)?;
                Ok(format!("location set to {lat:.4}, {lon:.4}"))
            }
            _ => Err(format!("unknown setting '{field}'")),
        }
    }

    fn format_status(&self, now: f64, mode: &str) -> String {
        let paused = self.is_paused(now);
        let state = if paused {
            "paused"
        } else if self.preview_kelvin.is_some() {
            "preview"
        } else if self.config.latitude.is_none() {
            "unconfigured"
        } else {
            "active"
        };
        let shown_k = self
            .preview_kelvin
            .map(|k| k.round() as i32)
            .unwrap_or(self.applied_kelvin);
        let next_change = self.schedule().and_then(|s| s.upcoming_change(now));

        if mode == "--waybar" {
            let text = if paused {
                "☾ paused".to_string()
            } else {
                format!("{} {}K", self.phase.icon(), shown_k)
            };
            let tooltip = match (&next_change, self.paused_until) {
                (_, Some(u)) if paused => {
                    format!("Daylight paused until {}", TimeZone::Local.format_hhmm(u))
                }
                (Some(c), _) => format!(
                    "Daylight {}K ({}) · {} at {}",
                    shown_k,
                    self.backend.name(),
                    c.label,
                    TimeZone::Local.format_hhmm(c.timestamp)
                ),
                _ => format!("Daylight {}K ({})", shown_k, self.backend.name()),
            };
            return format!(
                "{{\"text\":\"{}\",\"tooltip\":\"{}\",\"class\":\"{}\"}}",
                json_escape(&text),
                json_escape(&tooltip),
                state
            );
        }

        if mode == "--json" {
            let next_str = next_change
                .as_ref()
                .map(|c| {
                    format!(
                        "{{\"label\":\"{}\",\"at\":\"{}\"}}",
                        c.label,
                        TimeZone::Local.format_hhmm(c.timestamp)
                    )
                })
                .unwrap_or_else(|| "null".into());
            return format!(
                "{{\"state\":\"{}\",\"kelvin\":{},\"phase\":\"{}\",\"nudge\":{},\"preset\":\"{}\",\"backend\":\"{}\",\"next\":{}}}",
                state,
                shown_k,
                self.phase.as_str(),
                self.nudge_offset.round() as i32,
                self.config.points.preset_name(),
                self.backend.name(),
                next_str
            );
        }

        let mut lines = vec![
            format!("State:   {state} ({})", self.backend.name()),
            format!(
                "Color:   {}K (phase: {}, preset: {})",
                shown_k,
                self.phase.as_str(),
                self.config.points.preset_name()
            ),
        ];
        if self.nudge_offset != 0.0 {
            lines.push(format!("Nudge:   {:+.0}K", self.nudge_offset));
        }
        if let Some(until) = self.paused_until {
            if paused {
                lines.push(format!("Paused:  until {}", TimeZone::Local.format_hhmm(until)));
            }
        }
        if let Some(c) = next_change {
            lines.push(format!(
                "Next:    {} at {}",
                c.label,
                TimeZone::Local.format_hhmm(c.timestamp)
            ));
        }
        if let Some(ref err) = self.last_error {
            lines.push(format!("Warning: {err}"));
        }
        lines.join("\n")
    }
}

fn parse_duration_secs(s: &str) -> Result<f64, String> {
    if let Some(h) = s.strip_suffix('h') {
        let v: f64 = h.parse().map_err(|_| format!("invalid duration '{s}'"))?;
        return Ok((v * 3600.0).max(60.0));
    }
    if let Some(m) = s.strip_suffix('m') {
        let v: f64 = m.parse().map_err(|_| format!("invalid duration '{s}'"))?;
        return Ok((v * 60.0).max(60.0));
    }
    let mins: f64 = s.parse().map_err(|_| format!("invalid duration '{s}'"))?;
    Ok((mins * 60.0).max(60.0))
}

fn json_escape(s: &str) -> String {
    s.replace('\\', "\\\\").replace('"', "\\\"")
}

fn main() {
    let mut config_path = Config::default_path();
    let mut socket_path = default_socket_path();
    let mut backend_override: Option<BackendKind> = None;
    let mut warm_override: Option<PathBuf> = None;
    let mut cool_override: Option<PathBuf> = None;
    let mut lat_override: Option<f64> = None;
    let mut lon_override: Option<f64> = None;

    let args: Vec<String> = std::env::args().skip(1).collect();
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--help" | "-h" => {
                println!(
                    "daylightd — minimalist Linux display warmth daemon\n\n\
                     USAGE:\n  daylightd [OPTIONS]\n\n\
                     OPTIONS:\n  \
                       --config <path>      Config file (default: $XDG_CONFIG_HOME/daylight/config.toml)\n  \
                       --socket <path>      IPC socket (default: $XDG_RUNTIME_DIR/daylight.sock)\n  \
                       --backend <kind>     auto | wayland | x11 | sysfs | dry-run\n  \
                       --warm-led <path>    Sysfs directory for warm frontlight LED\n  \
                       --cool-led <path>    Sysfs directory for cool frontlight LED\n  \
                       --lat <deg>          Override latitude\n  \
                       --lon <deg>          Override longitude"
                );
                return;
            }
            "--config" if i + 1 < args.len() => {
                config_path = PathBuf::from(&args[i + 1]);
                i += 2;
            }
            "--socket" if i + 1 < args.len() => {
                socket_path = PathBuf::from(&args[i + 1]);
                i += 2;
            }
            "--backend" if i + 1 < args.len() => {
                backend_override = BackendKind::parse(&args[i + 1]);
                if backend_override.is_none() {
                    eprintln!("daylightd: unknown backend '{}'", args[i + 1]);
                    std::process::exit(2);
                }
                i += 2;
            }
            "--warm-led" if i + 1 < args.len() => {
                warm_override = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--cool-led" if i + 1 < args.len() => {
                cool_override = Some(PathBuf::from(&args[i + 1]));
                i += 2;
            }
            "--lat" if i + 1 < args.len() => {
                lat_override = args[i + 1].parse().ok();
                i += 2;
            }
            "--lon" if i + 1 < args.len() => {
                lon_override = args[i + 1].parse().ok();
                i += 2;
            }
            other => {
                eprintln!("daylightd: unknown argument '{other}'");
                std::process::exit(2);
            }
        }
    }

    let mut config = match Config::load_or_default(&config_path) {
        Ok(c) => c,
        Err(e) => {
            eprintln!("daylightd: {e}");
            std::process::exit(1);
        }
    };
    if let Some(b) = backend_override {
        config.backend = b;
    }
    if let Some(w) = warm_override {
        config.warm_led = Some(w);
    }
    if let Some(c) = cool_override {
        config.cool_led = Some(c);
    }
    if let Some(lat) = lat_override {
        config.latitude = Some(lat);
    }
    if let Some(lon) = lon_override {
        config.longitude = Some(lon);
    }

    let backend = match open_backend(&config.backend_config()) {
        Ok(b) => b,
        Err(e) => {
            eprintln!("daylightd: backend init failed: {e}");
            std::process::exit(1);
        }
    };

    if socket_path.exists() {
        let _ = fs::remove_file(&socket_path);
    }
    if let Some(parent) = socket_path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    let listener = match UnixListener::bind(&socket_path) {
        Ok(l) => l,
        Err(e) => {
            eprintln!("daylightd: bind {}: {e}", socket_path.display());
            std::process::exit(1);
        }
    };
    let _ = listener.set_nonblocking(true);

    unsafe {
        signal(SIGINT, handle_signal as *const () as usize);
        signal(SIGTERM, handle_signal as *const () as usize);
    }

    eprintln!(
        "daylightd: started (backend={}, socket={})",
        backend.name(),
        socket_path.display()
    );

    let mut daemon = Daemon {
        config_path,
        config,
        backend,
        paused_until: None,
        nudge_offset: 0.0,
        nudge_until: None,
        preview_kelvin: None,
        applied_kelvin: 6500,
        phase: SkyPhase::Night,
        last_error: None,
        should_quit: false,
    };

    while !STOP.load(Ordering::SeqCst) && !daemon.should_quit {
        let timeout_ms = daemon.tick();
        let mut pfd = PollFd {
            fd: listener.as_raw_fd(),
            events: POLLIN,
            revents: 0,
        };
        let ready = unsafe { poll(&mut pfd, 1, timeout_ms) };
        if ready > 0 && (pfd.revents & POLLIN) != 0 {
            while let Ok((mut stream, _)) = listener.accept() {
                let _ = stream.set_nonblocking(false);
                match read_command(&stream) {
                    Ok(cmd) => match daemon.handle_command(&cmd) {
                        Ok(resp) => write_ok(&mut stream, &resp),
                        Err(err) => write_err(&mut stream, &err),
                    },
                    Err(err) => write_err(&mut stream, &err),
                }
                if daemon.should_quit {
                    break;
                }
            }
        }
    }

    let _ = daemon.backend.restore();
    let _ = fs::remove_file(&socket_path);
}

const SIGINT: i32 = 2;
const SIGTERM: i32 = 15;
const POLLIN: i16 = 0x0001;

#[repr(C)]
struct PollFd {
    fd: i32,
    events: i16,
    revents: i16,
}

extern "C" {
    fn signal(sig: i32, handler: usize) -> usize;
    fn poll(fds: *mut PollFd, nfds: usize, timeout: i32) -> i32;
}
