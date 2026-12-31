//! Minimal JNI bridge for the Android app shell.
//! The app has no Java-side logic beyond the single toggle; all root work is
//! delegated to the module helper binary through `su -c`.

use std::ffi::c_void;
use std::process::Command;

const HELPER: &str = "/data/adb/modules/titantune/bin/titan-tuned";

/// Returns 0 on success, non-zero otherwise (negative = could not run su).
#[no_mangle]
pub extern "system" fn Java_com_titan_tune_MainActivity_nativeSetEnabled(
    _env: *mut c_void,
    _cls: *mut c_void,
    enable: u8,
) -> i32 {
    run_helper(if enable != 0 { "on" } else { "off" })
}

/// Refresh the app-visible status mirror (runs the helper through su).
#[no_mangle]
pub extern "system" fn Java_com_titan_tune_MainActivity_nativeSync(
    _env: *mut c_void,
    _cls: *mut c_void,
) -> i32 {
    run_helper("sync")
}

fn run_helper(arg: &str) -> i32 {
    // KernelSU may extract module files without the exec bit, so make the
    // helper executable first (we are already running through su here).
    let cmd = format!("chmod 755 {} 2>/dev/null; {} {}", HELPER, HELPER, arg);
    let su = if std::path::Path::new("/system/bin/su").exists() {
        "/system/bin/su"
    } else {
        "su"
    };
    match Command::new(su).arg("-c").arg(&cmd).status() {
        Ok(status) => {
            if status.success() {
                0
            } else {
                status.code().unwrap_or(-1)
            }
        }
        Err(_) => -2,
    }
}

/// Quick check whether the module helper exists (no root needed).
#[no_mangle]
pub extern "system" fn Java_com_titan_tune_MainActivity_nativeModulePresent(
    _env: *mut c_void,
    _cls: *mut c_void,
) -> u8 {
    if std::path::Path::new(HELPER).exists() {
        1
    } else {
        0
    }
}
