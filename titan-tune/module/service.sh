#!/system/bin/sh
# TitanTune KernelSU module service script.
#  * applies the Titan Hybrid runtime tunables (read_ahead, kswapd_threads, watermark)
#  * auto-installs the bundled TitanTune app (Rust core + minimal Android shell)
#  * restarts the throttle daemon when throttle state is ON

MODDIR=${0%/*}
# KernelSU extracts zip files without exec bits; restore them before use.
chmod 755 "$MODDIR/bin/titan-tuned" "$MODDIR/service.sh" "$MODDIR/uninstall.sh" 2>/dev/null
DATA=/data/adb/titantune
PUB=/data/local/tmp/titantune
LOG=/data/local/tmp/titantune.log
HELPER="$MODDIR/bin/titan-tuned"
PKG=com.titan.tune
WANT_VER=2

export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH

mkdir -p "$DATA" "$PUB"
chmod 755 "$DATA" "$PUB"

wait_boot() {
  i=0
  while [ "$(getprop sys.boot_completed)" != "1" ] && [ $i -lt 240 ]; do
    sleep 1
    i=$((i+1))
  done
}

apply_tunables() {
  for d in dm-0 dm-1 dm-2 dm-3; do
    [ -e /sys/block/$d/queue/read_ahead_kb ] && echo 2048 > /sys/block/$d/queue/read_ahead_kb
  done
  [ -e /proc/sys/vm/kswapd_threads ] && echo 2 > /proc/sys/vm/kswapd_threads
  [ -e /proc/sys/vm/watermark_scale_factor ] && echo 10 > /proc/sys/vm/watermark_scale_factor
}

install_apk() {
  APK="$MODDIR/app/TitanTune.apk"
  [ -f "$APK" ] || return
  inst=$(dumpsys package "$PKG" 2>/dev/null | grep -m1 "versionCode=" | sed 's/.*versionCode=\([0-9]*\).*/\1/')
  if [ "$inst" != "$WANT_VER" ]; then
    pm install -r -g "$APK" >/dev/null 2>&1 || pm install -r "$APK" >/dev/null 2>&1
  fi
}

(
  wait_boot
  sleep 10
  apply_tunables
  install_apk
  STATE=$(cat "$DATA/state" 2>/dev/null)
  if [ "$STATE" = "on" ]; then
    # fresh boot: sysfs holds stock values, reset backup for correct restore
    rm -f "$DATA/backup.tsv"
    "$HELPER" daemon &
  else
    "$HELPER" off >/dev/null 2>&1
  fi
  echo "$(date) boot: state=${STATE:-off} apk=$(pm list packages 2>/dev/null | grep -c "$PKG")" >> "$LOG"
  sleep 45
  apply_tunables
) &
