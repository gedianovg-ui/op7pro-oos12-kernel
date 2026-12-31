//! Thermal throttling control implementation.

use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::thread;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

pub const DATA_DIR: &str = "/data/adb/titantune";
pub const PUBLIC_DIR: &str = "/data/local/tmp/titantune";
const STATE_FILE: &str = "/data/adb/titantune/state";
const BACKUP_FILE: &str = "/data/adb/titantune/backup.tsv";
const STATUS_FILE: &str = "/data/adb/titantune/status.txt";
const PID_FILE: &str = "/data/adb/titantune/daemon.pid";
const APP_FILES_DIR: &str = "/data/user/0/com.titan.tune/files";

const VERSION: &str = "1.1";

extern "C" {
    fn kill(pid: i32, sig: i32) -> i32;
}

const SIGTERM: i32 = 15;

// ---------------------------------------------------------------------------
// small fs helpers

fn read_trim(p: &Path) -> Option<String> {
    fs::read_to_string(p).ok().map(|s| s.trim().to_string())
}

fn write_raw(p: &Path, v: &str) -> bool {
    fs::write(p, format!("{}\n", v)).is_ok()
}

fn list_dirs(dir: &str, prefix: &str) -> Vec<PathBuf> {
    let mut out = Vec::new();
    if let Ok(rd) = fs::read_dir(dir) {
        for e in rd.flatten() {
            let name = e.file_name().to_string_lossy().to_string();
            let p = e.path();
            if p.is_dir() && name.starts_with(prefix) {
                out.push(p);
            }
        }
    }
    out.sort();
    out
}

fn list_cpu_dirs() -> Vec<PathBuf> {
    let mut out = Vec::new();
    if let Ok(rd) = fs::read_dir("/sys/devices/system/cpu") {
        for e in rd.flatten() {
            let name = e.file_name().to_string_lossy().to_string();
            if let Some(rest) = name.strip_prefix("cpu") {
                if !rest.is_empty() && rest.chars().all(|c| c.is_ascii_digit()) {
                    out.push(e.path());
                }
            }
        }
    }
    out.sort();
    out
}

fn ensure_dirs() {
    let _ = fs::create_dir_all(DATA_DIR);
    let _ = fs::set_permissions(DATA_DIR, fs::Permissions::from_mode(0o755));
    let _ = fs::create_dir_all(PUBLIC_DIR);
    let _ = fs::set_permissions(PUBLIC_DIR, fs::Permissions::from_mode(0o755));
}

fn read_state() -> String {
    read_trim(Path::new(STATE_FILE)).unwrap_or_else(|| "off".to_string())
}

fn write_mirror(name: &str, text: &str) {
    // App-private mirror: readable by the app without root.
    let dir = Path::new(APP_FILES_DIR);
    if dir.is_dir() {
        let p = dir.join(name);
        let _ = fs::write(&p, text);
        let _ = fs::set_permissions(&p, fs::Permissions::from_mode(0o644));
    }
    // Public mirror (shell / debugging).
    let p = Path::new(PUBLIC_DIR).join(name);
    let _ = fs::write(&p, text);
    let _ = fs::set_permissions(&p, fs::Permissions::from_mode(0o644));
}

fn set_state(s: &str) {
    ensure_dirs();
    let text = format!("{}\n", s);
    let _ = fs::write(STATE_FILE, &text);
    let _ = fs::set_permissions(STATE_FILE, fs::Permissions::from_mode(0o644));
    write_mirror("state", &text);
}

fn write_status(text: &str) {
    ensure_dirs();
    let _ = fs::write(STATUS_FILE, text);
    let _ = fs::set_permissions(STATUS_FILE, fs::Permissions::from_mode(0o644));
    write_mirror("status.txt", text);
}

// ---------------------------------------------------------------------------
// backup of original sysfs values

pub struct Backup {
    entries: Vec<(String, String)>,
}

impl Backup {
    fn load() -> Backup {
        let mut entries = Vec::new();
        if let Ok(txt) = fs::read_to_string(BACKUP_FILE) {
            for line in txt.lines() {
                if let Some((p, v)) = line.split_once('\t') {
                    entries.push((p.to_string(), v.to_string()));
                }
            }
        }
        Backup { entries }
    }

    fn save(&self) {
        let mut s = String::new();
        for (p, v) in &self.entries {
            s.push_str(p);
            s.push('\t');
            s.push_str(v);
            s.push('\n');
        }
        let _ = fs::write(BACKUP_FILE, s);
        let _ = fs::set_permissions(BACKUP_FILE, fs::Permissions::from_mode(0o600));
    }

    fn record(&mut self, p: &Path, orig: &str) {
        let ps = p.to_string_lossy().to_string();
        if !self.entries.iter().any(|(q, _)| *q == ps) {
            self.entries.push((ps, orig.to_string()));
        }
    }
}

/// Write sysfs value, recording the original value once.
fn set_sysfs(p: &Path, val: &str, backup: &mut Backup) -> bool {
    if !p.exists() {
        return false;
    }
    let orig = match read_trim(p) {
        Some(v) => v,
        None => return false,
    };
    if orig == val {
        backup.record(p, &orig);
        return true;
    }
    if !write_raw(p, val) {
        return false;
    }
    backup.record(p, &orig);
    true
}

// ---------------------------------------------------------------------------
// thermal zones

fn is_battery_type(t: &str) -> bool {
    let l = t.to_lowercase();
    if l == "soc" {
        return true;
    }
    [
        "batt", "charg", "bcl", "pm8150", "ibat", "vbat", "bms", "usb", "wp-therm",
    ]
    .iter()
    .any(|k| l.contains(k))
}

struct ZoneResult {
    disabled: usize,
    trips: usize,
    battery: usize,
    unsupported: usize,
}

fn apply_zones(backup: &mut Backup) -> ZoneResult {
    let mut res = ZoneResult {
        disabled: 0,
        trips: 0,
        battery: 0,
        unsupported: 0,
    };
    for z in list_dirs("/sys/class/thermal", "thermal_zone") {
        let typ = read_trim(&z.join("type")).unwrap_or_default();
        if is_battery_type(&typ) {
            res.battery += 1;
            continue;
        }
        // 1) try to switch the zone off completely
        let mode = z.join("mode");
        let mut done = false;
        if let Some(orig) = read_trim(&mode) {
            if orig == "disabled"
                || (write_raw(&mode, "disabled")
                    && read_trim(&mode).as_deref() == Some("disabled"))
            {
                backup.record(&mode, &orig);
                res.disabled += 1;
                done = true;
            }
        }
        if done {
            continue;
        }
        // 2) fallback: raise every trip point
        let mut trips: Vec<(u32, PathBuf)> = Vec::new();
        if let Ok(rd) = fs::read_dir(&z) {
            for e in rd.flatten() {
                let name = e.file_name().to_string_lossy().to_string();
                if let Some(rest) = name.strip_prefix("trip_point_") {
                    if let Some(idx) = rest.strip_suffix("_temp") {
                        if let Ok(n) = idx.parse::<u32>() {
                            trips.push((n, e.path()));
                        }
                    }
                }
            }
        }
        trips.sort();
        let mut any = false;
        for (idx, p) in trips {
            let cur = match read_trim(&p).and_then(|s| s.parse::<i64>().ok()) {
                Some(v) => v,
                None => continue,
            };
            let ty = read_trim(&z.join(format!("trip_point_{}_type", idx)))
                .unwrap_or_default();
            let desired: i64 = if ty.trim() == "critical" {
                120000
            } else {
                110000
            };
            if cur >= desired {
                any = true;
                continue;
            }
            if write_raw(&p, &desired.to_string())
                && read_trim(&p)
                    .and_then(|s| s.parse::<i64>().ok())
                    .map(|v| v >= desired)
                    .unwrap_or(false)
            {
                backup.record(&p, &cur.to_string());
                res.trips += 1;
                any = true;
            }
        }
        if !any {
            res.unsupported += 1;
        }
    }
    res
}

// ---------------------------------------------------------------------------
// msm_thermal / core_ctl / cpufreq / kgsl

fn apply_msm_thermal(backup: &mut Backup) -> String {
    let p = Path::new("/sys/module/msm_thermal/parameters/enabled");
    if !p.exists() {
        return "not present".to_string();
    }
    if set_sysfs(p, "N", backup) || set_sysfs(p, "0", backup) {
        "disabled".to_string()
    } else {
        "present, write failed".to_string()
    }
}

fn apply_core_ctl(backup: &mut Backup) -> (usize, usize, usize) {
    let mut disabled = 0;
    let mut online_fixed = 0;
    let mut total_online = 0;
    for cpu in list_cpu_dirs() {
        let en = cpu.join("core_ctl/enable");
        if en.exists() && set_sysfs(&en, "0", backup) {
            disabled += 1;
        }
        let online = cpu.join("online");
        if online.exists() {
            let cur = read_trim(&online).unwrap_or_default();
            if cur == "0" {
                if set_sysfs(&online, "1", backup) {
                    online_fixed += 1;
                }
            }
            if read_trim(&online).as_deref() == Some("1") {
                total_online += 1;
            }
        } else {
            // boot CPU has no online attribute, it is always online
            total_online += 1;
        }
    }
    (disabled, online_fixed, total_online)
}

fn apply_cpufreq(backup: &mut Backup) -> (usize, usize) {
    let mut total = 0;
    let mut unlocked = 0;
    for pol in list_dirs("/sys/devices/system/cpu/cpufreq", "policy") {
        let max = match read_trim(&pol.join("cpuinfo_max_freq")) {
            Some(v) => v,
            None => continue,
        };
        total += 1;
        if set_sysfs(&pol.join("scaling_max_freq"), &max, backup) {
            unlocked += 1;
        }
    }
    (total, unlocked)
}

fn apply_gpu(backup: &mut Backup) -> String {
    let g = Path::new("/sys/class/kgsl/kgsl-3d0");
    if !g.exists() {
        return "kgsl not found".to_string();
    }
    let mut parts = Vec::new();
    if set_sysfs(&g.join("thermal_pwrlevel"), "0", backup) {
        parts.push("thermal_pwrlevel=0".to_string());
    } else {
        parts.push("thermal_pwrlevel=fail".to_string());
    }
    if set_sysfs(&g.join("max_pwrlevel"), "0", backup) {
        parts.push("max_pwrlevel=0".to_string());
    }
    if let Some(n) = read_trim(&g.join("num_pwrlevels")).and_then(|s| s.parse::<i32>().ok()) {
        if n > 0 {
            let v = (n - 1).to_string();
            if set_sysfs(&g.join("min_pwrlevel"), &v, backup) {
                parts.push(format!("min_pwrlevel={}", v));
            }
        }
    }
    parts.join(", ")
}

// ---------------------------------------------------------------------------
// userspace thermal services

fn scan_rc_dir(dir: &Path, out: &mut Vec<(String, String)>, depth: usize) {
    if depth > 3 {
        return;
    }
    let rd = match fs::read_dir(dir) {
        Ok(r) => r,
        Err(_) => return,
    };
    for e in rd.flatten() {
        let p = e.path();
        if p.is_dir() {
            scan_rc_dir(&p, out, depth + 1);
        } else if p.extension().and_then(|s| s.to_str()) == Some("rc") {
            if let Ok(txt) = fs::read_to_string(&p) {
                for line in txt.lines() {
                    let l = line.trim();
                    if let Some(rest) = l.strip_prefix("service ") {
                        let mut it = rest.split_whitespace();
                        if let (Some(name), Some(path)) = (it.next(), it.next()) {
                            let lname = name.to_lowercase();
                            let lpath = path.to_lowercase();
                            // Stop thermal-engine / thermal_top / OPlus thermal
                            // managers, but keep Thermal HAL services (they only
                            // report temperatures to the framework).
                            let is_hal = lname.contains("hal") || lpath.contains("/bin/hw/");
                            if (lname.contains("thermal") || lpath.contains("thermal"))
                                && !is_hal
                                && name != "titantune"
                                && !out.iter().any(|(n, _)| n == name)
                            {
                                out.push((name.to_string(), path.to_string()));
                            }
                        }
                    }
                }
            }
        }
    }
}

fn find_thermal_services() -> Vec<(String, String)> {
    let mut out = Vec::new();
    for d in [
        "/system/etc/init",
        "/system_ext/etc/init",
        "/vendor/etc/init",
        "/odm/etc/init",
        "/product/etc/init",
    ] {
        scan_rc_dir(Path::new(d), &mut out, 0);
    }
    out
}

fn ctl(action: &str, name: &str) {
    let bin = format!("/system/bin/{}", action);
    let _ = Command::new(&bin)
        .arg(name)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
}

fn kill_procs(substrs: &[&str]) -> usize {
    let mut killed = 0;
    let me = std::process::id() as i32;
    if let Ok(rd) = fs::read_dir("/proc") {
        for e in rd.flatten() {
            let name = e.file_name().to_string_lossy().to_string();
            let pid: i32 = match name.parse() {
                Ok(p) => p,
                Err(_) => continue,
            };
            if pid == me {
                continue;
            }
            if let Ok(raw) = fs::read(e.path().join("cmdline")) {
                let cmd = String::from_utf8_lossy(&raw).replace('\0', " ").to_lowercase();
                if cmd.is_empty() {
                    continue;
                }
                if substrs.iter().any(|s| cmd.contains(s)) {
                    unsafe {
                        if kill(pid, SIGTERM) == 0 {
                            killed += 1;
                        }
                    }
                }
            }
        }
    }
    killed
}

fn stop_thermal_services() -> Vec<String> {
    let svcs = find_thermal_services();
    let mut names = Vec::new();
    for (name, _) in &svcs {
        ctl("stop", name);
        names.push(name.clone());
    }
    // fallback for engines that init keeps alive or has no service entry
    let _ = kill_procs(&[
        "thermal-engine",
        "thermal_manager",
        "thermald",
        "oplus_thermal",
        "qti_thermal",
        "thermal_top",
        "autochmod.sh thermal",
    ]);
    names
}

fn start_thermal_services() {
    for (name, _) in find_thermal_services() {
        ctl("start", &name);
    }
}

// ---------------------------------------------------------------------------
// apply / restore / status

fn apply_all(backup: &mut Backup) -> String {
    ensure_dirs();
    let zr = apply_zones(backup);
    let msm = apply_msm_thermal(backup);
    let (cc_dis, _online_fixed, online_total) = apply_core_ctl(backup);
    let (pol_total, pol_ok) = apply_cpufreq(backup);
    let gpu = apply_gpu(backup);
    let services = stop_thermal_services();

    let svc_line = if services.is_empty() {
        "none found".to_string()
    } else {
        services.join(", ")
    };
    let ts = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    let text = format!(
        "TitanTune {ver}\n\
STATE: ON\n\
updated: {ts}\n\
---\n\
thermal zones: disabled={dis}, trips_raised={trip}, battery_kept={bat}, unsupported={unsup}\n\
msm_thermal: {msm}\n\
core_ctl: disabled={cc}\n\
cpu max freq: {pok}/{ptot} policies unlocked\n\
cpus online: {online}\n\
gpu: {gpu}\n\
thermal services stopped: {svc}\n\
lmh: hardware-managed (not controllable from userspace)\n\
battery/charger throttling: stock (kept)\n",
        ver = VERSION,
        ts = ts,
        dis = zr.disabled,
        trip = zr.trips,
        bat = zr.battery,
        unsup = zr.unsupported,
        msm = msm,
        cc = cc_dis,
        pok = pol_ok,
        ptot = pol_total,
        online = online_total,
        gpu = gpu,
        svc = svc_line,
    );
    write_status(&text);
    text
}

fn restore_all(backup: &Backup) {
    for (p, v) in backup.entries.iter().rev() {
        let path = Path::new(p);
        if path.exists() {
            let _ = write_raw(path, v);
        }
    }
    start_thermal_services();
}

fn off_status() -> String {
    format!(
        "TitanTune {ver}\n\
STATE: OFF\n\
---\n\
stock throttling active; all changes reverted\n",
        ver = VERSION
    )
}

// ---------------------------------------------------------------------------
// daemon / commands

fn daemon_alive() -> bool {
    if let Some(pid) = read_trim(Path::new(PID_FILE)).and_then(|s| s.parse::<i32>().ok()) {
        if pid > 0 {
            return unsafe { kill(pid, 0) == 0 };
        }
    }
    false
}

fn spawn_daemon() {
    if daemon_alive() {
        return;
    }
    if let Ok(exe) = std::env::current_exe() {
        let _ = Command::new(exe)
            .arg("daemon")
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn();
    }
}

fn kill_daemon() {
    if let Some(pid) = read_trim(Path::new(PID_FILE)).and_then(|s| s.parse::<i32>().ok()) {
        if pid > 0 && pid != std::process::id() as i32 {
            unsafe {
                kill(pid, SIGTERM);
            }
            thread::sleep(Duration::from_millis(300));
            unsafe {
                kill(pid, 9);
            }
        }
    }
    let _ = fs::remove_file(PID_FILE);
}

pub fn cmd_on() {
    ensure_dirs();
    let was = read_state();
    if was != "on" {
        let _ = fs::remove_file(BACKUP_FILE);
    }
    let mut backup = if was == "on" {
        Backup::load()
    } else {
        Backup { entries: Vec::new() }
    };
    set_state("on");
    let _ = apply_all(&mut backup);
    backup.save();
    spawn_daemon();
}

pub fn cmd_off() {
    set_state("off");
    kill_daemon();
    let backup = Backup::load();
    restore_all(&backup);
    let _ = fs::remove_file(BACKUP_FILE);
    write_status(&off_status());
}

/// Refresh the app-visible mirrors without changing state.
pub fn cmd_sync() {
    ensure_dirs();
    let st = read_state();
    if st == "on" {
        let existing = read_trim(Path::new(STATUS_FILE)).unwrap_or_default();
        if existing.is_empty() {
            let mut backup = Backup::load();
            let _ = apply_all(&mut backup);
            backup.save();
        } else {
            write_status(&existing);
            set_state("on");
        }
    } else {
        write_status(&off_status());
        set_state("off");
    }
}

pub fn cmd_status() {
    if let Some(txt) = read_trim(Path::new(STATUS_FILE)) {
        println!("{}", txt);
    } else {
        println!("TitanTune {}\nSTATE: {}\nno status yet", VERSION, read_state());
    }
}

pub fn cmd_daemon() {
    ensure_dirs();
    let _ = fs::write(PID_FILE, format!("{}\n", std::process::id()));
    let _ = fs::set_permissions(PID_FILE, fs::Permissions::from_mode(0o644));
    if read_state() != "on" {
        return;
    }
    let mut backup = Backup::load();
    loop {
        if read_state() != "on" {
            break;
        }
        let _ = apply_all(&mut backup);
        backup.save();
        for _ in 0..15 {
            thread::sleep(Duration::from_secs(1));
            if read_state() != "on" {
                break;
            }
        }
    }
    let _ = fs::remove_file(PID_FILE);
}
