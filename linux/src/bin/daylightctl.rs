use daylight::ipc::{default_socket_path, send_command};
use std::path::PathBuf;

fn print_help() {
    println!(
        "daylightctl — control a running daylightd daemon\n\n\
         USAGE:\n  daylightctl [--socket <path>] <COMMAND>\n\n\
         COMMANDS:\n  \
           status [--json | --waybar]                  Show current state and color temperature\n  \
           pause [1h | 30m | sunrise | wake]           Pause color shifting\n  \
           resume                                      Resume color shifting\n  \
           nudge <+50 | -50 | reset>                   Nudge temperature until next wake\n  \
           preview <kelvin | off>                      Temporarily preview a color temperature\n  \
           preset <recommended|halogen|candlelight|ember>\n  \
           set <daytime|sunset|bedtime> <kelvin>\n  \
           set <wake|warm-after> <HH:MM>\n  \
           set location <lat> <lon>\n  \
           reload                                      Reload config.toml\n  \
           quit                                        Stop daylightd and restore display"
    );
}

fn main() {
    let mut socket_path = default_socket_path();
    let raw: Vec<String> = std::env::args().skip(1).collect();
    let mut cmd_args: Vec<String> = Vec::new();
    let mut i = 0;
    while i < raw.len() {
        match raw[i].as_str() {
            "--help" | "-h" if cmd_args.is_empty() => {
                print_help();
                return;
            }
            "--socket" if i + 1 < raw.len() && cmd_args.is_empty() => {
                socket_path = PathBuf::from(&raw[i + 1]);
                i += 2;
            }
            _ => {
                cmd_args.push(raw[i].clone());
                i += 1;
            }
        }
    }

    if cmd_args.is_empty() {
        cmd_args.push("status".into());
    }

    let command = cmd_args.join(" ");
    match send_command(&socket_path, &command) {
        Ok(body) => {
            if !body.is_empty() {
                print!("{body}");
            }
        }
        Err(err) => {
            eprintln!("error: {err}");
            std::process::exit(1);
        }
    }
}
