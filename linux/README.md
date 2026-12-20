# Daylight for Linux

A zero-dependency Rust port of Daylight designed for Arch Linux, Wayland compositors, and minimalist/mobile hardware (including dual-LED E-Ink frontlights).

## Architecture

- **`daylightd`**: Single-threaded `poll()` daemon (~1–3 MB RSS, 0% idle CPU). Sleeps for hours between solar transitions and wakes immediately on `daylightctl` commands or `SIGINT`/`SIGTERM` (restoring original display colors on exit).
- **`daylightctl`**: CLI client talking to `daylightd` over `$XDG_RUNTIME_DIR/daylight.sock` (including `--json` and Waybar `--waybar` output).

## Output Backends

| Backend | Target | Notes |
| --- | --- | --- |
| `wayland` | wlroots compositors (Sway, Hyprland, Phosh/phoc, River, Labwc, COSMIC) | Pure-Rust `zwlr_gamma_control_manager_v1` client over `$WAYLAND_DISPLAY` |
| `x11` | X11 desktops | Dynamically loads `libX11.so.6` + `libXrandr.so.2` via `dlopen` (no compile-time X11 headers) |
| `sysfs` | E-Ink dual warm/cool frontlights | Auto-discovers `*warm*`/`*cool*` LEDs under `/sys/class/backlight` or `/sys/class/leds` (or explicit `warm_led` / `cool_led`), preserving total brightness |
| `dry-run` | Headless testing | Logs color temperature & RGB gains without touching hardware |

`backend = "auto"` checks explicit `warm_led`/`cool_led`, then `WAYLAND_DISPLAY`, then `DISPLAY`, then auto-discovered dual `sysfs` frontlights, and finally falls back to `dry-run`.

## Build & Install on Arch Linux

```bash
cd linux
makepkg -si
```

Or build directly with Cargo (works completely offline):

```bash
cd linux
cargo test
cargo build --release
```

Enable the `systemd --user` service:

```bash
mkdir -p ~/.config/daylight
cp linux/config.example.toml ~/.config/daylight/config.toml
# Edit latitude/longitude in ~/.config/daylight/config.toml
systemctl --user enable --now daylightd.service
```

## Usage

```bash
daylightctl status
daylightctl status --waybar
daylightctl pause 1h          # or: pause sunrise | pause wake | pause 30m
daylightctl resume
daylightctl nudge -100        # warmer by 100 K until wake
daylightctl nudge reset
daylightctl preview 2300      # live preview; `daylightctl preview off` to end
daylightctl preset candlelight
daylightctl set location 43.65 -79.38
daylightctl set wake 07:30
daylightctl set warm-after 17:00
```
