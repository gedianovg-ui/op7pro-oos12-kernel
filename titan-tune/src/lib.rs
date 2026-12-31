//! TitanTune — thermal throttling control for the OnePlus 7 Pro (guacamole)
//! on stock OxygenOS 12.1 / Linux 4.14.
//!
//! Strategy: keep battery/charger/BCL thermal protection untouched; disable
//! every other thermal mitigation path that is reachable from userspace:
//!   * non-battery thermal zones: mode=disabled (falls back to raising trips)
//!   * msm_thermal module parameter (if present)
//!   * core_ctl hotplugging + bring all CPUs online
//!   * cpufreq scaling_max_freq -> cpuinfo_max_freq for every policy
//!   * KGSL thermal_pwrlevel=0, max_pwrlevel=0, min_pwrlevel=num-1
//!   * stop thermal-engine / thermal userspace services, kill leftovers
//! Hardware-only limits (LMH, XPU/TZ) are not controllable from the AP and
//! are reported as such.
//!
//! All changes are backed up per boot and restored on `off`.

pub mod throttle;
pub mod jni;
