#!/usr/bin/env bash
#
# Read-only post-flash verification for OnePlus 7 Pro (guacamole) over adb.
# Nothing on the device is modified.
#
# Note: on user builds dmesg is restricted; if the dmesg sections are empty,
# grant root to the shell once and re-run with `adb shell su -c dmesg` manually
# (or set ADB="adb" and use a root shell).
#
# Usage:
#   scripts/verify-device.sh [config-reference]
#
#   config-reference  optional path to config-<stage>.config from the build
#                     artifact; if given, /proc/config.gz from the device is
#                     compared against it.
#
set -euo pipefail

ADB="${ADB:-adb}"
CONFIG_REF="${1:-}"

command -v "$ADB" >/dev/null 2>&1 || { echo "adb not found in PATH (set ADB=/path/to/adb)"; exit 1; }
"$ADB" get-state >/dev/null 2>&1 || { echo "No device/emulator visible to adb"; exit 1; }

section() { printf '\n===== %s =====\n' "$*"; }

section "Device / build"
"$ADB" shell 'getprop ro.product.device; getprop ro.build.display.id; getprop ro.build.version.release; getprop ro.build.version.oxygenos' | tr -d '\r'

section "Kernel"
"$ADB" shell 'uname -a; cat /proc/version' | tr -d '\r'

section "Kernel config (from /proc/config.gz)"
"$ADB" shell 'zcat /proc/config.gz 2>/dev/null | grep -E "^CONFIG_LOCALVERSION=|^CONFIG_KSU=|^# CONFIG_KSU|^CONFIG_KSU_SUSFS=|^# CONFIG_KSU_SUSFS|^CONFIG_KPM=|^# CONFIG_KPM|^CONFIG_THREAD_INFO_IN_TASK=|^CONFIG_KALLSYMS_ALL=|^CONFIG_MODULE_SIG_FORCE=|^# CONFIG_MODULE_SIG_FORCE|^CONFIG_DEBUG_FS=|^# CONFIG_DEBUG_FS|^CONFIG_PAGE_OWNER=|^# CONFIG_PAGE_OWNER|^# CONFIG_MSM_IDLE_STATS|^CONFIG_IPA_UT="' | tr -d '\r' || echo "(/proc/config.gz unavailable)"

section "Module / vermagic / signature complaints in dmesg"
"$ADB" shell 'dmesg 2>/dev/null | grep -iE "verification failed|unsigned module is rejected|disagrees about version|no symbol version|Unknown symbol|module.*(sig|verif)|vermagic" | head -n 40' | tr -d '\r' || true

section "Loaded modules (/proc/modules)"
"$ADB" shell 'cat /proc/modules 2>/dev/null | head -n 30' | tr -d '\r' || true

section "Vendor modules on disk"
"$ADB" shell 'ls -l /vendor/lib/modules 2>/dev/null | head -n 30' | tr -d '\r' || true

section "SukiSU / SUSFS traces in dmesg"
"$ADB" shell 'dmesg 2>/dev/null | grep -iE "SukiSU|KernelSU|susfs|ksu" | head -n 40' | tr -d '\r' || true

section "SELinux / root"
"$ADB" shell 'getenforce 2>/dev/null; ls -ld /data/adb/ksu /data/adb/ksu/bin /data/adb/ksu/bin/ksud 2>/dev/null' | tr -d '\r' || true

if [ -n "$CONFIG_REF" ]; then
  section "Config diff: device /proc/config.gz vs $CONFIG_REF"
  [ -f "$CONFIG_REF" ] || { echo "Reference config not found: $CONFIG_REF"; exit 1; }
  tmp="$(mktemp)"
  "$ADB" shell 'zcat /proc/config.gz' | tr -d '\r' > "$tmp"
  if diff -u "$CONFIG_REF" "$tmp" > /tmp/op7pro-config.diff; then
    echo "Configs are identical"
  else
    echo "Configs differ ($(grep -c '^[+-][^+-]' /tmp/op7pro-config.diff) changed lines); full diff: /tmp/op7pro-config.diff"
    head -n 40 /tmp/op7pro-config.diff
  fi
  rm -f "$tmp"
fi

section "Manual checks (not automatable)"
cat <<'EOF'
- Wi-Fi, SIM/calls/data, sound, cameras, fingerprint, vibration, display
- Deep sleep: leave the phone idle for 10+ minutes, check `dumpsys batterystats` / battery drain
- Reboot twice and confirm it still boots (A/B slot fallback is not triggered)
EOF
