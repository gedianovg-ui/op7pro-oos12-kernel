#!/system/bin/sh
# Titan Hybrid Kernel — runtime tunables applied at boot (KernelSU service.d)
# All values can be changed live; delete this file to return to OOS defaults.

# Sequential read throughput on /data,/system,/vendor: 512 -> 2048 KiB
# (measured on run42: dd 300 MiB with drop_caches, dm-2 512=835 MB/s, 1024=1043 MB/s, 2048=1195 MB/s)
for d in dm-0 dm-1 dm-2 dm-3; do
  [ -e /sys/block/$d/queue/read_ahead_kb ] && echo 2048 > /sys/block/$d/queue/read_ahead_kb
done

# OPLUS_MULTI_KSWAPD: two kswapd threads instead of one
[ -e /proc/sys/vm/kswapd_threads ] && echo 2 > /proc/sys/vm/kswapd_threads

# Wake kswapd slightly earlier (low/high watermark +~1.5k pages on Normal zone)
[ -e /proc/sys/vm/watermark_scale_factor ] && echo 10 > /proc/sys/vm/watermark_scale_factor
