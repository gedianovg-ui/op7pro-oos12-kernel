#!/system/bin/sh
# Restore stock throttling and remove the app and runtime state on module removal.
MODDIR=${0%/*}
[ -x "$MODDIR/bin/titan-tuned" ] && "$MODDIR/bin/titan-tuned" off >/dev/null 2>&1
pm uninstall com.titan.tune >/dev/null 2>&1
rm -rf /data/adb/titantune /data/local/tmp/titantune /data/local/tmp/titantune.log
