use titan_tune::throttle;

fn main() {
    let cmd = std::env::args().nth(1).unwrap_or_else(|| "status".to_string());
    match cmd.as_str() {
        "on" => throttle::cmd_on(),
        "off" => throttle::cmd_off(),
        "daemon" => throttle::cmd_daemon(),
        "status" => throttle::cmd_status(),
        "sync" => throttle::cmd_sync(),
        other => {
            eprintln!("usage: titan-tuned on|off|daemon|status|sync (got {})", other);
            std::process::exit(2);
        }
    }
}
