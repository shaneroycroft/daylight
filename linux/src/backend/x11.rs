use super::OutputBackend;
use crate::core::white_point::{self, RgbGains};
use std::collections::HashMap;
use std::ffi::{c_char, c_int, c_ulong, c_void};

type Display = c_void;
type Window = c_ulong;
type RrCrtc = c_ulong;

#[repr(C)]
struct XrrScreenResources {
    timestamp: c_ulong,
    config_timestamp: c_ulong,
    ncrtc: c_int,
    crtcs: *mut RrCrtc,
    noutput: c_int,
    outputs: *mut c_ulong,
    nmode: c_int,
    modes: *mut c_void,
}

#[repr(C)]
struct XrrCrtcGamma {
    size: c_int,
    red: *mut u16,
    green: *mut u16,
    blue: *mut u16,
}

struct SavedGamma {
    red: Vec<u16>,
    green: Vec<u16>,
    blue: Vec<u16>,
}

struct X11Api {
    _x11_handle: *mut c_void,
    _xrandr_handle: *mut c_void,
    x_open_display: unsafe extern "C" fn(*const c_char) -> *mut Display,
    x_close_display: unsafe extern "C" fn(*mut Display) -> c_int,
    x_default_root_window: unsafe extern "C" fn(*mut Display) -> Window,
    x_flush: unsafe extern "C" fn(*mut Display) -> c_int,
    xrr_get_screen_resources_current: unsafe extern "C" fn(*mut Display, Window) -> *mut XrrScreenResources,
    xrr_free_screen_resources: unsafe extern "C" fn(*mut XrrScreenResources),
    xrr_get_crtc_gamma_size: unsafe extern "C" fn(*mut Display, RrCrtc) -> c_int,
    xrr_get_crtc_gamma: unsafe extern "C" fn(*mut Display, RrCrtc) -> *mut XrrCrtcGamma,
    xrr_alloc_gamma: unsafe extern "C" fn(c_int) -> *mut XrrCrtcGamma,
    xrr_free_gamma: unsafe extern "C" fn(*mut XrrCrtcGamma),
    xrr_set_crtc_gamma: unsafe extern "C" fn(*mut Display, RrCrtc, *mut XrrCrtcGamma),
}

/// Dynamic XRandR gamma backend loaded via `dlopen` (zero compile-time X11 dev header dependency).
pub struct X11GammaBackend {
    api: X11Api,
    display: *mut Display,
    root: Window,
    originals: HashMap<RrCrtc, SavedGamma>,
    last_gains: Option<RgbGains>,
}

impl X11GammaBackend {
    pub fn connect() -> Result<Self, String> {
        let api = X11Api::load()?;
        let display = unsafe { (api.x_open_display)(std::ptr::null()) };
        if display.is_null() {
            return Err("XOpenDisplay failed (is DISPLAY set?)".into());
        }
        let root = unsafe { (api.x_default_root_window)(display) };
        Ok(Self {
            api,
            display,
            root,
            originals: HashMap::new(),
            last_gains: None,
        })
    }

    fn active_crtcs(&self) -> Vec<RrCrtc> {
        let res = unsafe { (self.api.xrr_get_screen_resources_current)(self.display, self.root) };
        if res.is_null() {
            return Vec::new();
        }
        let crtcs = unsafe {
            let slice = std::slice::from_raw_parts((*res).crtcs, (*res).ncrtc.max(0) as usize);
            slice.to_vec()
        };
        unsafe { (self.api.xrr_free_screen_resources)(res) };
        crtcs
    }

    fn ensure_original(&mut self, crtc: RrCrtc) -> Option<&SavedGamma> {
        if !self.originals.contains_key(&crtc) {
            let size = unsafe { (self.api.xrr_get_crtc_gamma_size)(self.display, crtc) };
            if size <= 1 {
                return None;
            }
            let gamma = unsafe { (self.api.xrr_get_crtc_gamma)(self.display, crtc) };
            if gamma.is_null() {
                return None;
            }
            let saved = unsafe {
                let n = (*gamma).size.max(0) as usize;
                SavedGamma {
                    red: std::slice::from_raw_parts((*gamma).red, n).to_vec(),
                    green: std::slice::from_raw_parts((*gamma).green, n).to_vec(),
                    blue: std::slice::from_raw_parts((*gamma).blue, n).to_vec(),
                }
            };
            unsafe { (self.api.xrr_free_gamma)(gamma) };
            self.originals.insert(crtc, saved);
        }
        self.originals.get(&crtc)
    }

    fn write_crtc(&self, crtc: RrCrtc, r: &[u16], g: &[u16], b: &[u16]) {
        let n = r.len();
        let gamma = unsafe { (self.api.xrr_alloc_gamma)(n as c_int) };
        if gamma.is_null() {
            return;
        }
        unsafe {
            std::ptr::copy_nonoverlapping(r.as_ptr(), (*gamma).red, n);
            std::ptr::copy_nonoverlapping(g.as_ptr(), (*gamma).green, n);
            std::ptr::copy_nonoverlapping(b.as_ptr(), (*gamma).blue, n);
            (self.api.xrr_set_crtc_gamma)(self.display, crtc, gamma);
            (self.api.xrr_free_gamma)(gamma);
        }
    }
}

impl OutputBackend for X11GammaBackend {
    fn name(&self) -> &'static str {
        "x11"
    }

    fn apply_kelvin(&mut self, kelvin: f64) -> Result<(), String> {
        let gains = white_point::gains(kelvin);
        if self.last_gains == Some(gains) {
            return Ok(());
        }
        let crtcs = self.active_crtcs();
        for crtc in crtcs {
            let Some(orig) = self.ensure_original(crtc) else {
                continue;
            };
            let red: Vec<u16> = orig
                .red
                .iter()
                .map(|&v| ((v as f64) * gains.red).round().clamp(0.0, 65535.0) as u16)
                .collect();
            let green: Vec<u16> = orig
                .green
                .iter()
                .map(|&v| ((v as f64) * gains.green).round().clamp(0.0, 65535.0) as u16)
                .collect();
            let blue: Vec<u16> = orig
                .blue
                .iter()
                .map(|&v| ((v as f64) * gains.blue).round().clamp(0.0, 65535.0) as u16)
                .collect();
            self.write_crtc(crtc, &red, &green, &blue);
        }
        unsafe {
            (self.api.x_flush)(self.display);
        }
        self.last_gains = Some(gains);
        Ok(())
    }

    fn restore(&mut self) -> Result<(), String> {
        let crtcs: Vec<RrCrtc> = self.originals.keys().copied().collect();
        for crtc in crtcs {
            if let Some(orig) = self.originals.get(&crtc) {
                self.write_crtc(crtc, &orig.red, &orig.green, &orig.blue);
            }
        }
        unsafe {
            (self.api.x_flush)(self.display);
        }
        self.last_gains = None;
        Ok(())
    }
}

impl Drop for X11GammaBackend {
    fn drop(&mut self) {
        let _ = self.restore();
        unsafe {
            (self.api.x_close_display)(self.display);
        }
    }
}

impl X11Api {
    fn load() -> Result<Self, String> {
        let x11 = unsafe { dlopen(b"libX11.so.6\0".as_ptr() as *const c_char, RTLD_LAZY) };
        if x11.is_null() {
            return Err("libX11.so.6 not found".into());
        }
        let xrandr = unsafe { dlopen(b"libXrandr.so.2\0".as_ptr() as *const c_char, RTLD_LAZY) };
        if xrandr.is_null() {
            return Err("libXrandr.so.2 not found".into());
        }
        unsafe {
            Ok(Self {
                _x11_handle: x11,
                _xrandr_handle: xrandr,
                x_open_display: sym(x11, b"XOpenDisplay\0")?,
                x_close_display: sym(x11, b"XCloseDisplay\0")?,
                x_default_root_window: sym(x11, b"XDefaultRootWindow\0")?,
                x_flush: sym(x11, b"XFlush\0")?,
                xrr_get_screen_resources_current: sym(xrandr, b"XRRGetScreenResourcesCurrent\0")?,
                xrr_free_screen_resources: sym(xrandr, b"XRRFreeScreenResources\0")?,
                xrr_get_crtc_gamma_size: sym(xrandr, b"XRRGetCrtcGammaSize\0")?,
                xrr_get_crtc_gamma: sym(xrandr, b"XRRGetCrtcGamma\0")?,
                xrr_alloc_gamma: sym(xrandr, b"XRRAllocGamma\0")?,
                xrr_free_gamma: sym(xrandr, b"XRRFreeGamma\0")?,
                xrr_set_crtc_gamma: sym(xrandr, b"XRRSetCrtcGamma\0")?,
            })
        }
    }
}

unsafe fn sym<T: Copy>(handle: *mut c_void, name: &[u8]) -> Result<T, String> {
    let ptr = dlsym(handle, name.as_ptr() as *const c_char);
    if ptr.is_null() {
        let s = std::str::from_utf8(&name[..name.len() - 1]).unwrap_or("symbol");
        return Err(format!("missing X11/XRandR symbol {s}"));
    }
    Ok(std::mem::transmute_copy(&ptr))
}

const RTLD_LAZY: c_int = 1;

extern "C" {
    fn dlopen(filename: *const c_char, flags: c_int) -> *mut c_void;
    fn dlsym(handle: *mut c_void, symbol: *const c_char) -> *mut c_void;
}
