#!/system/bin/sh
# Titan Hybrid Kernel — runtime tunables (KernelSU service.d)
# Must run AFTER sys.boot_completed: init.qcom.rc resets dm-*/queue/read_ahead_kb
# to 512 in its "on property:sys.boot_completed=1" action, and
# /vendor/bin/init.qcom.post_boot.sh writes watermark_scale_factor=1 at boot.

export PATH=/system/bin:/system/xbin:/vendor/bin:$PATH
LOG=/data/local/tmp/99-titan-tunables.log

apply() {
  for d in dm-0 dm-1 dm-2 dm-3; do
    [ -e /sys/block/$d/queue/read_ahead_kb ] && echo 2048 > /sys/block/$d/queue/read_ahead_kb
  done
  [ -e /proc/sys/vm/kswapd_threads ] && echo 2 > /proc/sys/vm/kswapd_threads
  [ -e /proc/sys/vm/watermark_scale_factor ] && echo 10 > /proc/sys/vm/watermark_scale_factor
  echo "$(date) applied: dm0=$(cat /sys/block/dm-0/queue/read_ahead_kb) dm1=$(cat /sys/block/dm-1/queue/read_ahead_kb) dm2=$(cat /sys/block/dm-2/queue/read_ahead_kb) dm3=$(cat /sys/block/dm-3/queue/read_ahead_kb) kswapd=$(cat /proc/sys/vm/kswapd_threads) wsf=$(cat /proc/sys/vm/watermark_scale_factor)" >> $LOG
}

(
  i=0
  while [ "$(getprop sys.boot_completed)" != "1" ] && [ $i -lt 180 ]; do
    sleep 1
    i=$((i+1))
  done
  sleep 15
  apply
  sleep 45
  apply
) &
