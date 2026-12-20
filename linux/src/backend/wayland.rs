use super::OutputBackend;
use crate::core::white_point::{self, RgbGains};
use std::collections::HashMap;
use std::io::{Read, Write};
use std::os::fd::{AsRawFd, FromRawFd, OwnedFd, RawFd};
use std::os::unix::net::UnixStream;
use std::path::PathBuf;

/// Pure-Rust Wayland client speaking `zwlr_gamma_control_manager_v1`.
/// Works on wlroots-based compositors (Sway, Hyprland, Phosh/phoc, River, Labwc, COSMIC).
pub struct WaylandGammaBackend {
    stream: UnixStream,
    next_id: u32,
    manager_id: u32,
    outputs: Vec<u32>,
    controls: HashMap<u32, GammaControl>,
    last_gains: Option<RgbGains>,
}

struct GammaControl {
    control_id: u32,
    gamma_size: u32,
    failed: bool,
}

const WL_DISPLAY_ID: u32 = 1;
const WL_DISPLAY_SYNC: u16 = 0;
const WL_DISPLAY_GET_REGISTRY: u16 = 1;
const WL_DISPLAY_ERROR_EVT: u16 = 0;

const WL_REGISTRY_BIND: u16 = 0;
const WL_REGISTRY_GLOBAL_EVT: u16 = 0;

const WLR_MANAGER_GET_GAMMA_CONTROL: u16 = 0;
const WLR_CONTROL_SET_GAMMA: u16 = 0;
const WLR_CONTROL_DESTROY: u16 = 1;
const WLR_CONTROL_GAMMA_SIZE_EVT: u16 = 0;
const WLR_CONTROL_FAILED_EVT: u16 = 1;

impl WaylandGammaBackend {
    pub fn connect() -> Result<Self, String> {
        let socket_path = wayland_socket_path()?;
        let stream = UnixStream::connect(&socket_path)
            .map_err(|e| format!("connect Wayland socket {}: {e}", socket_path.display()))?;

        let mut backend = Self {
            stream,
            next_id: 2,
            manager_id: 0,
            outputs: Vec::new(),
            controls: HashMap::new(),
            last_gains: None,
        };
        backend.discover_globals()?;
        if backend.manager_id == 0 {
            return Err("Wayland compositor does not advertise zwlr_gamma_control_manager_v1".into());
        }
        if backend.outputs.is_empty() {
            return Err("no wl_output globals advertised by Wayland compositor".into());
        }
        backend.bind_gamma_controls()?;
        Ok(backend)
    }

    fn alloc_id(&mut self) -> u32 {
        let id = self.next_id;
        self.next_id += 1;
        id
    }

    fn discover_globals(&mut self) -> Result<(), String> {
        let registry_id = self.alloc_id();
        self.send_msg(WL_DISPLAY_ID, WL_DISPLAY_GET_REGISTRY, &registry_id.to_ne_bytes(), None)?;
        let callback_id = self.alloc_id();
        self.send_msg(WL_DISPLAY_ID, WL_DISPLAY_SYNC, &callback_id.to_ne_bytes(), None)?;

        let mut pending_manager: Option<(u32, u32)> = None;
        let mut pending_outputs: Vec<(u32, u32)> = Vec::new();

        self.read_until_callback(callback_id, |obj, opcode, payload| {
            if obj == registry_id && opcode == WL_REGISTRY_GLOBAL_EVT {
                if let Some((name, iface, version)) = parse_registry_global(payload) {
                    if iface == "zwlr_gamma_control_manager_v1" {
                        pending_manager = Some((name, version.min(1)));
                    } else if iface == "wl_output" {
                        pending_outputs.push((name, version.min(4)));
                    }
                }
            }
        })?;

        if let Some((name, version)) = pending_manager {
            let id = self.alloc_id();
            let payload = encode_registry_bind(name, "zwlr_gamma_control_manager_v1", version, id);
            self.send_msg(registry_id, WL_REGISTRY_BIND, &payload, None)?;
            self.manager_id = id;
        }
        for (name, version) in pending_outputs {
            let id = self.alloc_id();
            let payload = encode_registry_bind(name, "wl_output", version, id);
            self.send_msg(registry_id, WL_REGISTRY_BIND, &payload, None)?;
            self.outputs.push(id);
        }
        Ok(())
    }

    fn bind_gamma_controls(&mut self) -> Result<(), String> {
        let outputs = self.outputs.clone();
        let mut ctrl_to_output = HashMap::new();
        for output_id in outputs {
            let control_id = self.alloc_id();
            let mut payload = [0u8; 8];
            payload[0..4].copy_from_slice(&control_id.to_ne_bytes());
            payload[4..8].copy_from_slice(&output_id.to_ne_bytes());
            self.send_msg(self.manager_id, WLR_MANAGER_GET_GAMMA_CONTROL, &payload, None)?;
            self.controls.insert(
                output_id,
                GammaControl {
                    control_id,
                    gamma_size: 0,
                    failed: false,
                },
            );
            ctrl_to_output.insert(control_id, output_id);
        }
        let callback_id = self.alloc_id();
        self.send_msg(WL_DISPLAY_ID, WL_DISPLAY_SYNC, &callback_id.to_ne_bytes(), None)?;

        let mut sizes: HashMap<u32, u32> = HashMap::new();
        let mut failed: Vec<u32> = Vec::new();
        self.read_until_callback(callback_id, |obj, opcode, payload| {
            if let Some(&output_id) = ctrl_to_output.get(&obj) {
                if opcode == WLR_CONTROL_GAMMA_SIZE_EVT && payload.len() >= 4 {
                    let size = u32::from_ne_bytes(payload[0..4].try_into().unwrap());
                    sizes.insert(output_id, size);
                } else if opcode == WLR_CONTROL_FAILED_EVT {
                    failed.push(output_id);
                }
            }
        })?;

        for (output_id, size) in sizes {
            if let Some(ctrl) = self.controls.get_mut(&output_id) {
                ctrl.gamma_size = size;
            }
        }
        for output_id in failed {
            if let Some(ctrl) = self.controls.get_mut(&output_id) {
                ctrl.failed = true;
            }
        }
        if self.controls.values().all(|c| c.failed || c.gamma_size == 0) {
            return Err("Wayland compositor denied gamma control on all outputs".into());
        }
        Ok(())
    }

    fn send_msg(&mut self, obj_id: u32, opcode: u16, payload: &[u8], fd: Option<RawFd>) -> Result<(), String> {
        let total_size = (8 + payload.len()) as u16;
        let size_op = ((total_size as u32) << 16) | (opcode as u32);
        let mut buf = Vec::with_capacity(total_size as usize);
        buf.extend_from_slice(&obj_id.to_ne_bytes());
        buf.extend_from_slice(&size_op.to_ne_bytes());
        buf.extend_from_slice(payload);
        if let Some(raw_fd) = fd {
            send_with_fd(self.stream.as_raw_fd(), &buf, raw_fd)
        } else {
            self.stream
                .write_all(&buf)
                .map_err(|e| format!("wayland write: {e}"))
        }
    }

    fn read_until_callback<F>(&mut self, callback_id: u32, mut on_event: F) -> Result<(), String>
    where
        F: FnMut(u32, u16, &[u8]),
    {
        let mut header = [0u8; 8];
        loop {
            self.stream
                .read_exact(&mut header)
                .map_err(|e| format!("wayland read: {e}"))?;
            let obj = u32::from_ne_bytes(header[0..4].try_into().unwrap());
            let size_op = u32::from_ne_bytes(header[4..8].try_into().unwrap());
            let size = (size_op >> 16) as usize;
            let opcode = (size_op & 0xffff) as u16;
            if size < 8 {
                return Err("malformed Wayland message header".into());
            }
            let mut payload = vec![0u8; size - 8];
            if !payload.is_empty() {
                self.stream
                    .read_exact(&mut payload)
                    .map_err(|e| format!("wayland read payload: {e}"))?;
            }
            if obj == WL_DISPLAY_ID && opcode == WL_DISPLAY_ERROR_EVT {
                return Err("Wayland protocol error from compositor".into());
            }
            if obj == callback_id {
                return Ok(());
            }
            on_event(obj, opcode, &payload);
        }
    }
}

impl OutputBackend for WaylandGammaBackend {
    fn name(&self) -> &'static str {
        "wayland"
    }

    fn apply_kelvin(&mut self, kelvin: f64) -> Result<(), String> {
        let gains = white_point::gains(kelvin);
        if self.last_gains == Some(gains) {
            return Ok(());
        }
        if self.controls.is_empty() {
            self.bind_gamma_controls()?;
        }
        let targets: Vec<(u32, u32)> = self
            .controls
            .values()
            .filter(|c| !c.failed && c.gamma_size > 1)
            .map(|c| (c.control_id, c.gamma_size))
            .collect();

        for (control_id, size) in targets {
            let table = build_gamma_bytes(size as usize, gains);
            let memfd = create_memfd(&table)?;
            self.send_msg(control_id, WLR_CONTROL_SET_GAMMA, &[], Some(memfd.as_raw_fd()))?;
        }
        let callback_id = self.alloc_id();
        self.send_msg(WL_DISPLAY_ID, WL_DISPLAY_SYNC, &callback_id.to_ne_bytes(), None)?;
        self.read_until_callback(callback_id, |_, _, _| {})?;
        self.last_gains = Some(gains);
        Ok(())
    }

    fn restore(&mut self) -> Result<(), String> {
        let ids: Vec<u32> = self.controls.values().map(|c| c.control_id).collect();
        for control_id in ids {
            let _ = self.send_msg(control_id, WLR_CONTROL_DESTROY, &[], None);
        }
        self.controls.clear();
        self.last_gains = None;
        let callback_id = self.alloc_id();
        if self
            .send_msg(WL_DISPLAY_ID, WL_DISPLAY_SYNC, &callback_id.to_ne_bytes(), None)
            .is_ok()
        {
            let _ = self.read_until_callback(callback_id, |_, _, _| {});
        }
        Ok(())
    }
}

fn wayland_socket_path() -> Result<PathBuf, String> {
    let display = std::env::var("WAYLAND_DISPLAY").map_err(|_| "WAYLAND_DISPLAY is not set")?;
    let path = PathBuf::from(&display);
    if path.is_absolute() {
        return Ok(path);
    }
    let runtime = std::env::var("XDG_RUNTIME_DIR").map_err(|_| "XDG_RUNTIME_DIR is not set")?;
    Ok(PathBuf::from(runtime).join(path))
}

fn parse_registry_global(payload: &[u8]) -> Option<(u32, String, u32)> {
    if payload.len() < 12 {
        return None;
    }
    let name = u32::from_ne_bytes(payload[0..4].try_into().ok()?);
    let str_len = u32::from_ne_bytes(payload[4..8].try_into().ok()?) as usize;
    if str_len == 0 {
        return None;
    }
    let padded = (str_len + 3) & !3;
    if payload.len() < 8 + padded + 4 {
        return None;
    }
    let iface = String::from_utf8(payload[8..8 + str_len - 1].to_vec()).ok()?;
    let version = u32::from_ne_bytes(payload[8 + padded..12 + padded].try_into().ok()?);
    Some((name, iface, version))
}

fn encode_registry_bind(name: u32, iface: &str, version: u32, new_id: u32) -> Vec<u8> {
    let str_len = (iface.len() + 1) as u32;
    let padded = ((str_len as usize) + 3) & !3;
    let mut out = Vec::with_capacity(16 + padded);
    out.extend_from_slice(&name.to_ne_bytes());
    out.extend_from_slice(&str_len.to_ne_bytes());
    out.extend_from_slice(iface.as_bytes());
    out.push(0);
    while out.len() % 4 != 0 {
        out.push(0);
    }
    out.extend_from_slice(&version.to_ne_bytes());
    out.extend_from_slice(&new_id.to_ne_bytes());
    out
}

fn build_gamma_bytes(size: usize, gains: RgbGains) -> Vec<u8> {
    let mut out = Vec::with_capacity(size * 3 * 2);
    let denom = (size - 1).max(1) as f64;
    for gain in [gains.red, gains.green, gains.blue] {
        for i in 0..size {
            let v = ((i as f64 / denom) * gain).clamp(0.0, 1.0);
            let sample = (v * 65535.0).round() as u16;
            out.extend_from_slice(&sample.to_ne_bytes());
        }
    }
    out
}

fn create_memfd(bytes: &[u8]) -> Result<OwnedFd, String> {
    let name = b"daylight-gamma\0";
    let fd = unsafe { memfd_create(name.as_ptr() as *const i8, MFD_CLOEXEC) };
    if fd < 0 {
        return Err("memfd_create failed".into());
    }
    let owned = unsafe { OwnedFd::from_raw_fd(fd) };
    let mut written = 0;
    while written < bytes.len() {
        let n = unsafe {
            write(
                owned.as_raw_fd(),
                bytes[written..].as_ptr() as *const std::ffi::c_void,
                bytes.len() - written,
            )
        };
        if n <= 0 {
            return Err("write memfd failed".into());
        }
        written += n as usize;
    }
    unsafe {
        lseek(owned.as_raw_fd(), 0, 0);
    }
    Ok(owned)
}

fn send_with_fd(sock: RawFd, data: &[u8], fd: RawFd) -> Result<(), String> {
    let mut iov = IoVec {
        iov_base: data.as_ptr() as *mut std::ffi::c_void,
        iov_len: data.len(),
    };
    #[repr(C, align(8))]
    struct ControlBuf([u8; 32]);
    let mut cbuf = ControlBuf([0u8; 32]);
    let cmsg_len = cmsg_len(std::mem::size_of::<RawFd>());
    let cmsg_space = cmsg_space(std::mem::size_of::<RawFd>());

    unsafe {
        let hdr = cbuf.0.as_mut_ptr() as *mut CmsgHdr;
        (*hdr).cmsg_len = cmsg_len;
        (*hdr).cmsg_level = SOL_SOCKET;
        (*hdr).cmsg_type = SCM_RIGHTS;
        let data_ptr = cbuf.0.as_mut_ptr().add(cmsg_align(std::mem::size_of::<CmsgHdr>()));
        std::ptr::copy_nonoverlapping(&fd as *const RawFd as *const u8, data_ptr, std::mem::size_of::<RawFd>());
    }

    let msg = MsgHdr {
        msg_name: std::ptr::null_mut(),
        msg_namelen: 0,
        msg_iov: &mut iov,
        msg_iovlen: 1,
        msg_control: cbuf.0.as_mut_ptr() as *mut std::ffi::c_void,
        msg_controllen: cmsg_space,
        msg_flags: 0,
    };
    let sent = unsafe { sendmsg(sock, &msg, MSG_NOSIGNAL) };
    if sent < 0 {
        Err("Wayland sendmsg with fd failed".into())
    } else {
        Ok(())
    }
}

const MFD_CLOEXEC: u32 = 0x0001;
const SOL_SOCKET: i32 = 1;
const SCM_RIGHTS: i32 = 1;
const MSG_NOSIGNAL: i32 = 0x4000;

fn cmsg_align(len: usize) -> usize {
    let align = std::mem::size_of::<usize>();
    (len + align - 1) & !(align - 1)
}

fn cmsg_len(len: usize) -> usize {
    cmsg_align(std::mem::size_of::<CmsgHdr>()) + len
}

fn cmsg_space(len: usize) -> usize {
    cmsg_align(std::mem::size_of::<CmsgHdr>()) + cmsg_align(len)
}

#[repr(C)]
struct IoVec {
    iov_base: *mut std::ffi::c_void,
    iov_len: usize,
}

#[repr(C)]
struct MsgHdr {
    msg_name: *mut std::ffi::c_void,
    msg_namelen: u32,
    msg_iov: *mut IoVec,
    msg_iovlen: usize,
    msg_control: *mut std::ffi::c_void,
    msg_controllen: usize,
    msg_flags: i32,
}

#[repr(C)]
struct CmsgHdr {
    cmsg_len: usize,
    cmsg_level: i32,
    cmsg_type: i32,
}

extern "C" {
    fn memfd_create(name: *const i8, flags: u32) -> i32;
    fn write(fd: i32, buf: *const std::ffi::c_void, count: usize) -> isize;
    fn lseek(fd: i32, offset: isize, whence: i32) -> isize;
    fn sendmsg(sockfd: i32, msg: *const MsgHdr, flags: i32) -> isize;
}
