use std::io::{BufRead, BufReader, Read, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::time::Duration;

pub fn default_socket_path() -> PathBuf {
    if let Ok(runtime) = std::env::var("XDG_RUNTIME_DIR") {
        if !runtime.is_empty() {
            return PathBuf::from(runtime).join("daylight.sock");
        }
    }
    let uid = unsafe { getuid() };
    PathBuf::from(format!("/tmp/daylight-{uid}.sock"))
}

pub fn send_command(socket_path: &Path, command: &str) -> Result<String, String> {
    let mut stream = UnixStream::connect(socket_path).map_err(|e| {
        format!(
            "cannot connect to daylightd at {}: {e}\n(is daylightd running?)",
            socket_path.display()
        )
    })?;
    let _ = stream.set_read_timeout(Some(Duration::from_secs(5)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(5)));
    stream
        .write_all(format!("{}\n", command.trim()).as_bytes())
        .map_err(|e| format!("send command: {e}"))?;
    let _ = stream.shutdown(std::net::Shutdown::Write);

    let mut response = String::new();
    stream
        .read_to_string(&mut response)
        .map_err(|e| format!("read response: {e}"))?;

    if let Some(rest) = response.strip_prefix("OK\n") {
        Ok(rest.to_string())
    } else if response.trim() == "OK" {
        Ok(String::new())
    } else if let Some(err) = response.strip_prefix("ERR ") {
        Err(err.trim().to_string())
    } else {
        Err(format!("unexpected response: {}", response.trim()))
    }
}

pub fn read_command(stream: &UnixStream) -> Result<String, String> {
    let mut reader = BufReader::new(stream);
    let mut line = String::new();
    reader
        .read_line(&mut line)
        .map_err(|e| format!("read client line: {e}"))?;
    Ok(line.trim().to_string())
}

pub fn write_ok(stream: &mut UnixStream, body: &str) {
    let payload = if body.is_empty() {
        "OK\n".to_string()
    } else if body.ends_with('\n') {
        format!("OK\n{body}")
    } else {
        format!("OK\n{body}\n")
    };
    let _ = stream.write_all(payload.as_bytes());
}

pub fn write_err(stream: &mut UnixStream, msg: &str) {
    let _ = stream.write_all(format!("ERR {msg}\n").as_bytes());
}

extern "C" {
    fn getuid() -> u32;
}
