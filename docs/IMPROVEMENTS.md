# Что можно улучшить в ядре OnePlus 7 Pro (guacamole, OOS 12.1, Linux 4.14.180)

Сводный список по итогам исследования четырёх независимых субагентов:

1. **CPU / планировщик / питание / термалка / GPU**
2. **Память / VM / хранилище / файловые системы / I/O**
3. **Конфиг / сборка / безопасность / сеть / стабильность**
4. **Устройство: тач, дисплей, FOD, аудио, зарядка, вендорские модули (H.40 → H.41)**

Источники: исходники H.40 (`OnePlusOSS/android_kernel_oneplus_sm8150` @ `180d7876`), vendor-дерево
(`9934395`), текущий продовый конфиг (`stage3`: сток + SukiSU Nova + SUSFS v2.4.0), эталонный конфиг
стокового H.41, дамп `dmesg` стокового H.41, образ `Image` run26, DT/DTBO из `boot_stock.img`,
`modules.tar` (32 `.ko` из `/vendor/lib/modules`).

Обозначения:
- **Тип**: `[R]` — применяется на лету (sysfs/proc/cmdline/скрипт), без пересборки; `[B]` — нужна пересборка ядра.
- **Риск**: низкий / средний / высокий.
- **Статус**: «подтверждено» — видно в коде/конфиге/логе; «проверить» — нужно значение с устройства; «идея» — спекулятивно.

> Часть runtime-значений не снята: на момент сборки отчёта телефон был отключён. Команды для
> проверки — в разделе 7.
>
> Отметка **✅ run27** — пункт уже реализован в коммите перед сборкой run27.

---

## 0. Уже сделано (не предлагать повторно)

| Что | Где |
|---|---|
| Совместимость с вендорскими модулями H.41 (CRC/подпись, 11 обёрток `oppo_*`) | патч 0003 |
| Fallback DT-свойств `oplus,*` → `oppo,*` (90 Гц, тач, FOD/HBM) | патч 0004 |
| Фикс NULL-deref в `ion_heap_shrink_scan` (зависание после разблокировки) | патч 0006 |
| SukiSU Nova `builtin` 4bec532d (KSU 30201) + совместимость с 4.14 | патчи 0002/0007 |
| SUSFS v2.4.0 (перебазированный 4.14-порт + SUSFS-хуки KSU) | патчи 0008/0009 |
| Смена таблицы частот CPU через OSM LUT — **тупик**: регистры LUT защищены от записи со стороны AP (XPU/TZ), readback возвращает старые значения | проверено на устройстве, патчи 0010–0012 удалены |

---

## 1. CPU / планировщик / питание / термалка / GPU

### 1.1 Runtime-тюнинг (без пересборки)

- **A1. Губернатор cpufreq по умолчанию — `performance`** `[R]` риск низкий, подтверждено. **Проверено run28: на всех кластерах `schedutil` (OOS переключает сам) — не актуально.**
  В конфиге `CONFIG_CPU_FREQ_DEFAULT_GOV_PERFORMANCE=y`, `schedutil` собран, но не дефолт. OOS обычно
  сам переключает на `schedutil` при загрузке — **проверить** `scaling_governor` для cpu0/4/7. Если
  где-то остался `performance` — это главный источник расхода; вариант `[B]`:
  `CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL=y` (+ в allowlist parity).
- **A2. Тюнинг schedutil** `[R]` риск низкий, подтверждено. **Проверено run28: OOS уже ставит `pl=1`, `hispeed_load=90`, `hispeed_freq` 1209.6/1612.8 МГц, `up_rate_limit=0`, `down` 0/1000 — тюнинг минимальный.**
  По умолчанию `hispeed_freq=0`, `pl=0`, `up/down_rate_limit_us=1000` (из `LATENCY_MULTIPLIER`).
  Крутилки: `/sys/devices/system/cpu/cpufreq/policy{0,4,7}/schedutil/{up_rate_limit_us,down_rate_limit_us,hispeed_load,hispeed_freq,pl}`.
  Кандидаты: `pl=1` (WALT predicted load), `hispeed_load=85–90`, `hispeed_freq` ~1.8–2.0 ГГц на big,
  `down_rate_limit_us` 2000–5000 (батарея) / 1000 (отзывчивость). Тестировать A/B.
- **A3. Input boost `cpu-boost` собран, но выключен** `[R]` риск низкий, подтверждено.
  `CONFIG_CPU_BOOST=y`, но `input_boost_enabled=false`, `input_boost_freq` нули.
  Включение: `echo "0:0 1:0 2:0 3:0 4:1400000 5:1400000 6:1400000 7:1800000" > /sys/module/cpu_boost/parameters/input_boost_freq`,
  опционально `input_boost_ms=60–80`, `sched_boost_on_input=1`. Учитывать, что у OPlus есть свой
  input boost в `sched_assist` (A4) — не дублировать чрезмерно.
- **A4. OPlus `sched_assist`: input boost выключен по умолчанию, есть sysctl** `[R]` риск низкий, подтверждено.
  `sysctl_input_boost_enabled = 0`; узлы `/proc/sys/kernel/{input_boost_enabled,slide_boost_enabled,boost_task_threshold,frame_rate,sched_assist_scene}`.
  OOS обычно рулит `sched_assist_scene`/`input_boost_enabled` по касанию — **проверить**, не конфликтует ли.
- **A5. WALT-тюнинг (sysctl)** `[R]` риск средний, подтверждено.
  Дефолты: `sched_upmigrate=1078`, `sched_downmigrate=1205`, `sched_group_upmigrate=100`,
  `sched_group_downmigrate=95`, `sched_min_task_util_for_boost=51`, `sched_min_task_util_for_colocation=35`,
  `sched_conservative_pl=0`, `sched_walt_rotate_big_tasks=0`. Кандидаты: `sched_group_downmigrate` 85–95,
  `sched_min_task_util_for_boost` 40–60, `sched_walt_rotate_big_tasks=1`, `sched_conservative_pl=1`.
  `sched_boost` (-3..3) — для бенчей.
- **A6. `core_ctl`: пороги нулевые** `[R]` риск низкий, подтверждено. **Проверено run28: OOS настраивает big-кластеры (cpu4 min2/max3 60/30, cpu7 min0/max1 60/30); little `enable=0` — не актуально.**
  `busy_up_thres`/`busy_down_thres` по умолчанию нули → CPU всегда «занят» → нет изоляции ядер.
  **Проверить** `/sys/devices/system/cpu/cpu{0,4,7}/core_ctl/*`; если нули — попробовать
  `busy_up_thres="80 80 80"`, `busy_down_thres="60 60 60"`, `offline_delay_ms=100–200`.
- **A7. SchedTune / EAS: root boost = 0** `[R]` риск низкий, подтверждено.
  EAS и schedtune включены; `cat /dev/stune/top-app/boost`. Если OOS не ставит — попробовать 5–15
  (осторожно с sched_assist).
- **A8. GPU KGSL: уровни/idle_timer/devfreq** `[R]` риск низкий-средний, подтверждено.
  `initial-pwrlevel=5` (215 МГц), `idle-timeout=80 мс`, `qcom,no-nap`. Крутилки
  `/sys/class/kgsl/kgsl-3d0/{default_pwrlevel,min_pwrlevel,max_pwrlevel,idle_timer,force_no_nap,pmqos_active_latency}`,
  `devfreq/governor` (`msm-adreno-tz` / `simple_ondemand`). Кандидаты: `default_pwrlevel=4` (309 МГц),
  `idle_timer=150–200`, `pmqos_active_latency` 20–30. `adrenoboost` в этом KGSL **нет**.
- **A9. Термалка: `skin-therm` 52 °C, `msm-therm` 62 °C, трипы записываемые** `[R]` риск средний, подтверждено.
  `CONFIG_THERMAL_WRITABLE_TRIPS=y`, `step_wise`. В in-tree DTS: `skin-therm` 52/54 °C (CPU0→1036 МГц,
  CPU4→1056, CPU7→1171, GPU max-1), `msm-therm` 62/64/66. **Проверить живые значения** (dtbo не
  трогали). Поднять на 2–4 °C для игр (осторожно: LMH-DCVS аппаратно всё равно режет при перегреве, A10).
- **A10. LMH-DCVS — аппаратный предел, не отключать** — справочно, подтверждено.
  `CONFIG_QTI_THERMAL_LIMITS_DCVS=y`, лимиты 75/120 °C. При поднятии трипов помнить, что LMH всё равно
  ограничит частоту/напряжение по температуре кристалла.
- **A11. GPU thermal/power level и PM QoS** `[R]` риск низкий, подтверждено.
  `thermal_pwrlevel`, `max_pwrlevel`, `max_clock_mhz`, `pmqos_active_latency`.
- **A12. Devfreq DDR/L3 (`memlat`)** `[R]` риск низкий-средний, идея.
  `CONFIG_DEVFREQ_GOV_MEMLAT=y`, `QCOM_BIMC_BWMON=y`. Крутилки `mem_latency/{ratio_ceil,stall_floor}`
  (дефолт `ratio_ceil=10`). Проверить `/sys/class/devfreq/*/governor` (в in-tree DTS devbw —
  `performance`, в живом dtbo может отличаться).
- **A13. `msm_performance` clamps** `[R]` диагностика, подтверждено.
  `cat /sys/module/msm_performance/parameters/{cpu_min_freq,cpu_max_freq}` — видно, что навязывает perfd
  (объясняет, почему `scaling_min_freq` может «не держаться»).
- **A14. `lpm_levels` / cpuidle** `[R]` — губернатор `qcom` (rating 30) штатный, меню ниже; параметры
  `/sys/module/lpm_levels/parameters/*` (проверить имена). Ничего менять не нужно.
- **A21. `sched_autogroup_enabled=0`** `[R]` риск низкий, идея. Может убрать лишние wakeup-preemption
  аномалии; эффект мал.
- **A20. `wakelock_profiler`** `[R]` риск низкий, подтверждено. `OPLUS_WAKELOCK_PROFILER=y` печатает
  `wakelock_profile:` раз в ~60 с, пока держится wakelock (в стоковом логе есть). Можно отключить
  через его sysfs-узел (проверить `/sys/kernel/wakelock_profiler/`), если не нужен.

### 1.2 Пересборка

- **A15. `CONFIG_DEBUG_LIST=n`** `[B]` риск низкий — убрать проверки списков из горячих путей
  (scheduler/timers/workqueue); небольшой выигрыш, теряется list-hardening. Спорно — см. C12.
- **A16. `CONFIG_HZ` менять нельзя** — справочно: `HZ=100`, вендорские `.ko` собраны под 100 Гц
  (vermagic не кодирует HZ) — смена на 300/1000 молча утроит/удесятерит все таймауты в модулях.
- **A17. LTO/CFI** — см. C9: с GNU ld 2.27 нереально; только экспериментальный `ld.lld` после
  однострочного фикса genksyms. CFI/SCS несовместимы с готовыми вендорскими модулями.
- **A18. `KCFLAGS="-mtune=cortex-a76"`** `[B]` риск низкий, идея. **⚠ run29 → откатано в run31 (регрессия)**. Планировщик инструкций под
  A76 (gold), без новых ISA-фич (безопасно для A55). `-mcpu=cortex-a76` — рискованно.
- **A22. `CONFIG_CPU_FREQ_GOV_INTERACTIVE`** — включать не рекомендую (WALT+schedutil — штатная пара).
- **A23. `OPLUS_DRG` / `GKI_CPUFREQ_BOUNCING`** — не включать (GKI-ориентировано, на 4.14 выключено).
- **A24. `OPLUS_FEATURE_UIFIRST`** — не собрано (макрос не в `ALLOWED_MCROS`), дублирует sched_assist;
  информационно.

---

## 2. Память / VM / хранилище / ФС / I/O

### 2.1 Пересборка (код/константы/конфиг)

- **B1. ION system heap: пулы до ~800 МиБ на старте и пол 200 МиБ** `[B]` риск средний, подтверждено. **⚠ run29 → откатано в run31 (регрессия)** (пол 200→64 МиБ, bootup 400→128 МиБ, патч 0014; проверить камеру).
  `drivers/staging/android/ion/ion_system_heap.c`: `MIN_ION_POOL_PAGES=51200` (200 МиБ),
  `MIN_ION_POOL_PAGES_BOOTUP=102400` (400 МиБ); `fill_pool_kworkthread()` наполняет cached до 400 МиБ и
  uncached до суммарных 800 МиБ; `ion_system_heap_shrink()` не опускает ниже 200 МиБ.
  **Проверить** `grep IonTotalCache /proc/meminfo`. Уменьшение констант (напр. 50 МиБ пол / 100 МиБ
  фаза) — крупнейший рычаг по свободной памяти, но может поднять задержку запуска камеры и
  выделений высоких порядков (A/B обязателен).
- **B2. `CONFIG_ION_DEFER_FREE_NO_SCHED_IDLE=y`** `[B]` риск низкий-средний, подтверждено. **⚠ run29 → откатано в run31 (регрессия)**.
  `ion_heap_init_deferred_free()` переводит поток deferred-free в `SCHED_IDLE` — освобождение буферов
  может откладываться под нагрузкой. Включить опцию (в Kconfig help: «если не уверены — Y»).
- **B3. Учёт memleak-debug на горячем пути** `[B]` риск низкий, подтверждено. **⚠ run29 → откатано в run31 (регрессия)** (`DUMP_TASKS_MEM=n`, `KMALLOC_DEBUG=n`, `VMALLOC_DEBUG=n`).
  `CONFIG_DUMP_TASKS_MEM=y`, `CONFIG_KMALLOC_DEBUG=y`, `CONFIG_VMALLOC_DEBUG=y`: в `ion.c` каждый
  alloc/destroy буфера делает `get_task_struct`/`atomic64_add`; в `slab_common.c` — ветка в
  `kmalloc_slab()`. Отключение убирает накладные расходы (теряется диагностика утечек;
  `lowmem_dbg` может зависеть от `SLUB_DEBUG`).
- **B4. `CONFIG_PHYSICAL_ANTI_FRAGMENTATION=n` (A/B)** `[B]` риск средний, подтверждено.
  OPlus 4-бакетный buddy (`multi_freearea.c`, `FREE_AREA_COUNTS=4`, `list_sort_add()`/`page_to_flc()`
  в free/expand, 4-итерационные циклы в `__rmqueue_*`). Отключение вернёт апстримный аллокатор (меньше
  CPU в alloc/free), но возможна фрагментация для order-9 (камера/ION) — тестировать `buddyinfo`.
- **B5. zram: дефолтный компрессор `lzo`, init не может его сменить** `[B]/[R]` риск низкий, подтверждено. **Проверено run28: активен `zstd` (OOS успевает до swapon) — не актуально.**
  `default_compressor = "lzo"` в `zram_drv.c`; в стоковом логе `init.oplus.nandswap.sh` получает `-EBUSY`
  при попытке сменить `comp_algorithm`/`disksize` после инициализации zram. Варианты: поправить порядок
  в init (userspace) или дефолт `"lz4"` в драйвере. Выигрыш — скорость swap-in/меньше CPU.
- **B6. `CONFIG_ION_FORCE_DMA_SYNC` / `OPLUS_ION_BOOSTPOOL`** — оставить выключенными (не тратить память).

### 2.2 Runtime-тюнинг (без пересборки)

- **B7. `swappiness` split для zram** `[R]` риск низкий-средний, подтверждено. **Проверено run28: уже 160/60 (OOS применил) — не актуально.**
  `CONFIG_OPLUS_ZRAM_OPT=y`: `/proc/sys/vm/swappiness` (kswapd) и `/proc/sys/vm/direct_swappiness`
  (direct reclaim) разделены, оба 60. Vendor-замысел: 160/60. Попробовать `swappiness=120–160` при
  `direct_swappiness=60`, смотреть `pswpout`, `zram mm_stat`, LMK kills, плавность.
- **B8. `kswapd_threads`** `[R]` риск низкий-средний, подтверждено. `CONFIG_OPLUS_MULTI_KSWAPD=y`,
  дефолт 1; попробовать `echo 2..4 > /proc/sys/vm/kswapd_threads` под нагрузкой.
- **B9. `dirty_*` и watermarks** `[R]` риск низкий-средний, подтверждено.
  Дефолты: `dirty_ratio=20`, `dirty_background_ratio=10`, `dirty_writeback_interval=500` cs.
  Попробовать 10–15 / 5 или абсолютные `dirty_bytes≈256MiB`/`dirty_background_bytes≈64MiB`;
  `watermark_scale_factor` 15–20, `extra_free_kbytes` (OOS уже что-то ставит — проверить значение).
- **B10. zram `mem_limit` и `compact`** `[R]` риск средний/низкий, подтверждено.
  `echo 2G > /sys/block/zram0/mem_limit` (ограничить worst-case), `echo 1 > /sys/block/zram0/compact`
  в простое; смотреть `mm_stat` (pages_compacted).
- **B11. Readahead** `[R]` риск низкий, подтверждено. `/sys/block/sda/queue/read_ahead_kb` (дефолт
  128) → 256/512 A/B.
- **B12. `fg_io_opt`** `[R]` риск низкий, подтверждено. `OPLUS_FG_IO_OPT=y`, `/proc/sys/kernel/fg_io_opt=1`,
  `/sys/block/sda/queue/{fg_io_cnt_max=20,both_io_cnt_max=10}` — работает только на legacy-очереди (CFQ).
- **B13. `enable_lmk=0` (A/B)** `[R]` риск средний, подтверждено. В ядре есть свой LMK
  (`CONFIG_ANDROID_LOW_MEMORY_KILLER=y`, пороги 6/8/16/64 МиБ) и одновременно `lmkd` (PSI включён).
  Проверить, не конфликтуют ли; `echo 0 > /sys/module/lowmemorykiller/parameters/enable_lmk`.
- **B14. `async_discard` для `/data`** `[R]` риск низкий-средний, подтверждено.
  `CONFIG_OPLUS_FEATURE_EXT4_ASYNC_DISCARD=y` есть; проверить `/proc/mounts` — если discard нет,
  попробовать опцию `async_discard` (через init/fstab; не через ядро).
- **B15. `swapaccount=0` в cmdline** `[R]` риск средний, идея. `CONFIG_MEMCG_SWAP_ENABLED=y`;
  если memsw-лимиты не используются — убрать per-page учёт при активном zram-свопе.
- **B16. nandswap** `[R]` — проверить `/proc/swaps`, `/proc/nandswap/*`; в стоке `init.oplus.nandswap.sh`
  падает и `hal_performance_oplus` получает SELinux-отказ на `/proc/nandswap`. Либо починить
  (init+policy), либо признать мёртвой фичей (3 kthread + timer при `nandswap_enable=false`).

### 2.3 Хранилище / UFS

- **B17. UFS на legacy SCSI/CFQ, blk-mq выключен по умолчанию** `[R]/[B]` риск высокий, подтверждено. **Проверено run28: `sda` — `[cfq]` (legacy), `fg_io_opt=1`.**
  `# CONFIG_SCSI_MQ_DEFAULT is not set`, `CONFIG_DEFAULT_IOSCHED="cfq"`, `mq-deadline`/`kyber` собраны,
  но у `ufshcd` нет `force_blk_mq`. **Проверить** `/sys/block/sda/queue/scheduler`. Если `[cfq]` —
  эксперимент: cmdline `scsi_mod.use_blk_mq=1` (без пересборки) или `CONFIG_SCSI_MQ_DEFAULT=y` `[B]`.
  Важно: `OPLUS_FG_IO_OPT` работает только на legacy-очереди — при переходе на blk-mq он отключится.
  Риск: стабильность загрузки/хранилища.
- **B18. `CONFIG_BLK_DEV_THROTTLING` / WBT** — опционально позже, не в приоритете.

### 2.4 Бэкпорты stable 4.14.y (см. также C2)

- **B19. `mm/`**: фиксы swap/zram/zsmalloc/rmap/oom/memcg/page_alloc/compaction (4.14.181→336);
  конфликты с OPlus `nandswap`, `process_reclaim`, `multi_freearea`.
- **B20. `fs/`**: seq_file (CVE-2021-33909), ext4 xattr UAF (CVE-2022-1184), overlayfs и др.;
  конфликты с SUSFS (`fs/namei.c`, `namespace.c`, `stat.c`, `readdir.c`, `super.c`).
- **B21. `block/` + `drivers/scsi/ufs/`**: blk-mq/requeue/error-path, mq-deadline/CFQ/cgroup, UFS
  runtime-PM/error handling.
- **B22. `binder`, `ashmem`, `ion`**: транзакции/refcount/UAF/ioctl-фиксы после 4.14.180 (binder —
  критичный путь, тестировать загрузку/камеру/графику).

---

## 3. Конфиг / сборка / безопасность / сеть / стабильность

### 3.1 Сразу полезное

- **C1. KPTI: уже выключен загрузчиком** — справочно. В живом `/proc/cmdline` (снято с run25)
  загрузчик сам добавляет `kpti=off` (вместе с `rcupdate.rcu_expedited=1 rcu_nocbs=0-7 cgroup.memory=nokmem,nosocket`),
  поэтому «KASLR форсит KPTI» к нашему устройству не относится. **Проверить**
  `cat /sys/devices/system/cpu/vulnerabilities/meltdown` (ожидается «Not affected»/«Mitigation: none»).
  Патч `unmap_kernel_at_el0()` не нужен.
- **C2. Бэкпорт stable 4.14.y (4.14.181 → 4.14.336, затем OpenELA 4.14.337–357)** `[B]` риск
  средний-высокий, подтверждено. Дерево — 4.14.180 (май 2020), финальный 4.14.336 (янв 2024), далее
  OpenELA. `CONFIG_MODVERSIONS=y` + `same_magic()` игнорируют версию при наличии CRC, так что
  вендорские модули продолжат грузиться (CRC-дрейф уже допускает патч 0003). Делать инкрементально
  (ветками/батчами), а не одним патчем. Применимость CVE к нашему конфигу:
  - **Применимы**: CVE-2021-22555 (`x_tables` compat), CVE-2022-29581 (`cls_u32`), CVE-2022-27666
    (`esp6`), CVE-2022-42896 (Bluetooth L2CAP), BleedingTooth (CVE-2020-12351/12352), плюс
    binder/ashmem/ion/f2fs/ext4/keyring/futex/epoll/tty фиксы.
  - **Не применимы** (не собрано/слишком новые): nf_tables (выкл), cls_route/cls_tcindex (выкл),
    hfsc/qfq (выкл), Dirty Pipe (5.8+), OverlayFS CVE-2023-0386 (5.11+), fs_context/watch_queue
    (5.1/5.8+), io_uring (нет), CVE-2022-2585 (5.7+), CVE-2023-2163 (5.4+).
- **C3. Убрать `pr_info` на каждый exec в SUSFS-ветке SukiSU** `[B]` риск низкий, подтверждено. **✅ run27** (патч 0011: `pr_debug_ratelimited`).
  `feature/sucompat.c`, `ksu_handle_execveat_init()`: `pr_info("susfs: mark no sucompat checks for pid ...")`
  без гейта — в `dmesg` десятки строк на загрузку (`tombstoned`, `vdc`, `apexd`, ...). Заменить на
  `pr_debug_ratelimited`/убрать (патч в `apply_sukisu` после `fetch_sukisu()`).
- **C4. SUSFS log: выключить** `[R]/[B]` риск низкий, подтверждено. **✅ run27** (`KSU_SUSFS_ENABLE_LOG=n`). `CONFIG_KSU_SUSFS_ENABLE_LOG=y`
  по умолчанию; runtime `ksu_susfs enable_log 0`, либо `-d KSU_SUSFS_ENABLE_LOG` в сборке (ноль кода,
  нет `susfs:` строк в логе).
- **C5. Настоящий `path_umount()` в SUSFS-режиме** `[B]` риск низкий-средний, подтверждено. **✅ run27** (хунк добавлен в 0009).
  В этапе 2 патч 0002 добавляет нормальный `path_umount()` (`can_umount()`+`do_umount()`) в
  `fs/namespace.c`; в этапе 3 (0009) его нет — используется weak-шим из `kernel_compat.c`
  (`d_path()`+`set_fs`+`sys_umount`). Перенести хунк в общий патч (или в 0009), чтобы weak
  перекрылся настоящим. Тест: module mount/unmount у приложения с App Profile.
- **C6. Allowlist для осознанных дельт конфига** `[B]` риск низкий, подтверждено. **✅ run27** (`PRODUCTION_CONFIG_DELTAS`).
  `verify_config_parity()` в `scripts/build.sh` пропускает только `MODULE_SIG_FORCE|KSU|KPM|SUSFS`;
  любая новая `=y` опция валит сборку. Сделать data-driven список `PRODUCTION_CONFIG_DELTAS`
  (env/массив) для `apply_production_config` + parity + `build-info.txt`.
- **C7. `CONFIG_DEBUG_INFO` выключить/`DEBUG_INFO_REDUCED`** `[B]` риск низкий, подтверждено. **✅ run27** (`DEBUG_INFO=n`).
  На runtime не влияет; режет время сборки/размер `vmlinux` (BTF/pahole в 4.14 нет). Оставить
  отдельную debug-сборку для `addr2line`. `FRAME_POINTER` не трогать.
- **C8. `CONFIG_SECURITY_DMESG_RESTRICT=y`** `[B]` риск низкий-средний, подтверждено. **Проверено runtime: `logcat -b kernel` пуст в обоих режимах, non-root `dmesg` уже запрещён SELinux; при `=1` → EPERM. Безопасно. ✅ run29.** Сначала
  проверить runtime `sysctl -w kernel.dmesg_restrict=1` — не сломается ли `logcat -b kernel` (logd
  обычно имеет CAP_SYSLOG, но проверить).
- **C9. LTO: честная картина** — справочно, подтверждено.
  - Путь `CONFIG_LTO_CLANG` с GNU gold 2.27 в этом окружении нерабочий: нет алиаса
    `aarch64-linux-androidkernel-ld.gold`, gold 2.27 не понимает `--thinlto-cache-dir`, плагин
    LLVMgold от clang 13 не гарантирован.
  - `ld.lld` 13 падает на `R_AARCH64_ABS32` против weak `__crc_gsi_write_channel_scratch`; причина —
    `union __packed gsi_channel_scratch` в прототипах `include/linux/msm_gsi.h` (строки ~1405/1456),
    которые genksyms не парсит; в определении союз уже `__packed` (`:989`), в других прототипах —
    `union gsi_channel_scratch`. Однострочный фикс прототипов может открыть экспериментальный
    `CONFIG_LTO_CLANG=y` + `CONFIG_THINLTO=y` + `LD=ld.lld` (только ветка эксперимента).
  - `CONFIG_CFI_CLANG` и `CONFIG_SHADOW_CALL_STACK` — тупик: 32 готовых вендорских `.ko` не
    инструментированы (CFI cross-DSO и x18 несовместимы).
- **C10. `LLVM=1 LLVM_IAS=1` в `build.sh` — no-op** `[B]` риск низкий, подтверждено. **⚠ run29 → откатано в run31 (регрессия)** (убраны из make_args). Makefile 4.14
  эти переменные не обрабатывает (реально используются GNU as/ld 2.27 из GCC 4.9 prebuilt).
  Убрать/задокументировать, чтобы не путать при планировании LTO.
- **C11. BBR + FQ** `[B]` риск низкий-средний, подтверждено. **✅ run27** (собраны, дефолт cubic; включение runtime). Сейчас только `cubic`, `FQ` выкл.
  Включить `CONFIG_TCP_CONG_ADVANCED=y`, `CONFIG_TCP_CONG_BBR=y`, `CONFIG_NET_SCH_FQ=y`, оставить
  `DEFAULT_TCP_CONG="cubic"`; включать runtime: `sysctl -w net.ipv4.tcp_congestion_control=bbr`,
  `net.core.default_qdisc=fq`. 4.14 — BBRv1.
- **C12. `CONFIG_BUG_ON_DATA_CORRUPTION=y`** `[B]` риск низкий-средний, подтверждено. **⚠ run29 → откатано в run31 (регрессия)**. List corruption
  → `BUG()` (перезагрузка через watchdog) вместо WARN+продолжение. `DEBUG_LIST=y` уже есть.
- **C13. `CONFIG_SOFTLOCKUP_DETECTOR=y` + `CONFIG_WQ_WATCHDOG=y` в прод** `[B]` риск низкий,
  подтверждено. **✅ run27**. Сейчас только в diag-сборках; в прод дадут стектрейсы залипаний без diag-пересборки.
- **C14. `CONFIG_SCHED_STACK_END_CHECK=y`** `[B]` риск низкий, подтверждено. **⚠ run29 → откатано в run31 (регрессия)**. Минимальные накладные,
  ловит переполнение стека при `schedule()`.
- **C15. `CONFIG_ARM64_LSE_ATOMICS=y`** `[B]` риск низкий-средний, идея. **⚠ run29/30 → откатано в run31 (регрессия)** (+ патч 0016: в дереве OPlus из `arch_spin_trylock` выкинут `prfm pstl1strm`, из-за чего LL/SC-ветка 6 инструкций против 7 в LSE — `.org` в alternative.h падал; вернули `prfm` как в upstream). as 2.27 поддерживает,
  A76/A55 имеют ARMv8.1 LSE; заменяет `ldxr/stxr`-циклы на `ldadd/cas`. Проверить стабильность.
- **C16. pstore/ramoops: узла нет в обычном DTB** `[B]` риск средний, подтверждено.
  Конфиг `PSTORE*` полон, но в 25 FDT из `dtb/recovery_dtbo` нет узла `ramoops` (в diag-драйвере
  регион брался принудительно: `0xa9800000 + 0x400000`). Идея: production-safe драйвер/платформа,
  регистрирующая ramoops на этот регион (без SELinux-байпаса и дампа в `/data`), либо DTBO-оверлей.
  Даст `console-ramoops`/`dmesg-ramoops` после падений штатным путём.
- **C17. `CONFIG_DEBUG_LIST` — оставить** — hardening; выигрыш от отключения <1% (см. A15).
- **C18. Сеть: sysctl-тюнинг** `[R]` риск низкий, идея: `tcp_slow_start_after_idle=0`,
  `tcp_notsent_lowat=131072`, `tcp_mtu_probing=1`, `tcp_tw_reuse` — A/B по `iperf3`/`ss -ti`.
- **C19. Security runtime sysctls** `[R]` риск низкий, подтверждено: `kernel.unprivileged_bpf_disabled=1`,
  `kernel.kptr_restrict=2`, `kernel.dmesg_restrict=1` (после проверки C8), опционально
  `net.core.bpf_jit_harden=2` (осторожно с eBPF-нетворкингом).
- **C20. CI/воспроизводимость** `[B]` риск низкий, подтверждено. **✅ run27** (input `ksu_version=30201`, `CCACHE_MAXSIZE=4G`): закрепить `KSU_VERSION` (30201)
  input'ом вместо запроса к API `main` (версия может «уехать» между сборками); `CCACHE_MAXSIZE` 2G→4–5G;
  ключ кэша с учётом патчей/конфига; писать версии clang/ld в `build-info.txt`.
- **C21. Измерения** `[R]` — `perf_event_paranoid=3` из-за `SECURITY_PERF_EVENTS_RESTRICT`; для
  `simpleperf`/`perf`: `sysctl -w kernel.perf_event_paranoid=2`. Доступны PSI (`/proc/pressure/*`),
  `/proc/sched_debug`, tracefs (`mount -t tracefs nodev /sys/kernel/tracing`; `FUNCTION_TRACER` выкл,
  но event tracing есть), `/proc/interrupts`, `time_in_state`, `suspend_stats`.
- **C22. WireGuard** — в 4.14 нет (5.6+); модуль-совместимость возможна, но для single-Image
  не рекомендую (userspace `wireguard-go` работает). KSM/THP/zswap/zram-writeback — не включать
  (аргументы в отчёте субагента: CPU/память/дублирование с zram).
- **C23. `CONFIG_HZ=100` не менять** (см. A16).

---

## 4. Устройство: тач / дисплей / FOD / аудио / зарядка / модули

### 4.1 Тач (найдены реальные баги совместимости с H.41 DT)

- **D1. Переключение частоты сканирования тача 60/90 Гц — НЕ баг на этом устройстве** —
  проверено по `dmesg` run25: `sec-s6sy761: sec_refresh_switch: refresh_switch: 60/90 HZ success!`
  работает через прямой вызов `sec_refresh_switch()` из `dsi_display.c` (блок
  `OPLUS_BUG_STABILITY`), независимо от `lcd_tp_refresh_support`. Свойство
  `lcd_refresh_rate_switch` из H.41 DTBO не читается, но и не нужно; алиас
  сознательно НЕ добавляем: тогда заработал бы второй, workqueue-путь
  (`lcd_tp_refresh_switch`), и каждая смена частоты давала бы двойную команду
  в тач-контроллер (в стоковом H.41 логе — одиночные вызовы). Вывод субагента
  был основан на неполном сравнении логов.
- **D2. `charge_detect_support` не включает charge-mode узел** `[B]` риск низкий, подтверждено. **✅ run27** (патч 0010).
  `touchpanel_common_driver.c:6579` читает только `charger_pump_support`; в H.41 DTBO entry 10
  используется `charge_detect_support=1` (entry 0 — старое имя). `/proc/touchpanel/charge_detect`
  создаётся только при старом флаге (`:4668`); в стоковом логе health HAL пишет узел
  (`sec_enable_charge_mode`). Фикс: `charger_pump_support || charge_detect_support`.
- **D3. `touch_hold_support` (H.41 entry 10) не парсится** `[B]` риск низкий, проверить.
  В H.33-исходнике строки нет, touchhold всегда идёт через `SEC_CMD_TOUCHHOLD_SWITCH`.
  На живом оверлее (`Samsung_18821@48`, свойство отсутствует) в `dmesg` run25 есть
  `sec_enable_fingerprint_mode: touchhold_enable: 0` на инициализации; отдельно
  проверить FOD-разблокировку (`touchhold_enable: 1` при касании) — по логам run25
  FOD в том запуске не использовался. Драйвер S6SY761 встроен в ядро
  (`CONFIG_TOUCHPANEL_OPLUS=y`, `CONFIG_TOUCHPANEL_SAMSUNG_S6SY761=y`), не модуль.
- **D4. Edge limit / double tap / game mode / pen / grip** — по DT и коду гэпов нет (pen не нужен,
  `CONFIG_TOUCHPANEL_NT_PEN_SUPPORT` off; grip в DT не включён). Только D1–D3.

### 4.2 Дисплей / FOD

- **D5. ~70 DT-свойств команд панели H.41 не парсятся H.40** `[B]` риск средний, подтверждено.
  В `recovery_dtbo` (entry 10, узел панели `qcom,mdss_dsi_samsung_oneplus_dsc_cmd`) есть свойства,
  которых нет в H.40 `dsi_defs.h`/`cmd_set_prop_map`: night mode, customer P3/sRGB, DCI-P3 off,
  AOD-off варианты, HBM-on-1..5, hbm-off-aod-on, ESD longread, panel-id1..7, serial/production/stage
  info, `qcom,mdss-113mhz-osc-dsi-on-command`, `lm-split`, `mdss-dsc-encoders`, `mdss-bl-high2bit`,
  `mdss-brightness-default-val`, `platform-reset-gpio-tmo`. Реально используемые в стоковом логе
  команды (`seed`, `loading-effect`, `aod-hbm-on`, `hbm-off`, `pre/post on/off`, `timing-switch`,
  gamma switch) в H.40 уже есть. Порты: приоритет — night/P3/sRGB (если нужны режимы цвета), AOD/HBM
  альтернативы, ESD longread; panel ID/serial — только если нужно.
- **D6. FOD-тайминги (`oplus,fod-*`) отсутствуют в DT → все 0** `[B]` риск низкий-средний, идея.
  `oplus_onscreenfingerprint.c:429-530` читает `oplus,fod-{th-brightness,on-vblank,off-vblank,on-delay,off-delay}`
  и `_above_th`; в H.41 DT их нет, в лог идут `DSI_ERR not defined`, значения 0; для S6E3HC2 часть
  захардкожена (6500 мкс в `oplus_dc_diming.c:442-446`). Можно добавить дефолты для S6E3HC2 или
  свойства в DTBO; эффект (мерцание/тайминг) — проверить.
- **D7. Патч 0004: добавить `read_u64` в fallback-обёртки** `[B]` риск низкий, подтверждено. **⚠ run29 → откатано в run31 (регрессия)** (патч 0015).
  Сейчас обёрнуты `get_property/read_bool/u32/u32_array/string/find_property/count_u32_elems/get_named_gpio`,
  но не `.read_u64` (`dsi_parser.h`). Сейчас `read_u64` используется только для `qcom,mdss-dsi-panel-clockrate`
  (не `oplus,*`), так что влияния нет — задел на будущее.
- **D8. Лог-строки FOD/HBM/seed в H.40 уже есть** — подтверждено, ничего не делать.
  `notify fingerpress`, `fingerprint status`, `OnscreenFingerprint mode`, `do not config dimlayer at
  the fps switch`, `dsi_cmd hbm_brightness*`, seed и gamma switch в H.40 присутствуют; в стоковом H.41
  просто старые имена `oppo_*` (косметика). `panel_ioctl no function nr = 0x29/0x53` есть и в стоке.

### 4.3 Аудио / зарядка / модули

- **D9. `audio_max98937.ko` импортирует 8 `afe_dsm_*`, которых нет в ядре** `[B]` риск низкий,
  подтверждено. **Подтверждено на устройстве (run28): `max98937_dlkm: Unknown symbol afe_dsm_*` ×8, модуль не загружается (из 32 `.ko` грузятся 25). ✅ run29** (патч 0012: стабы в `oos12_h41_compat.c`). `afe_dsm_get_calib`, `_post_calib`, `_pre_calib`, `_ramp_dn_cfg`, `_rx_get_params`,
  `_rx_set_params`, `_set_calib`, `_set_status` — экспортируются в vendor `q6afe.c`, но `q6afe.o` не в
  стоковом `audio_q6.ko`. На OP7Pro используется `tfa9894` (nxp), так что влияние низкое; можно
  добавить стабы в `oos12_h41_compat.c`.
- **D10. Зарядка: H.41-свойства `ibatmax-*`, `max_chg_time_sec`, `overtemp_bat_decidegc` не парсятся**
  `[B]` риск средний, идея. В H.41 DT `qpnp-smb5` есть `ibatmax-normal/pre-normal/little-cool/cool-thr/
  little-cold-ma`, `qcom,max_chg_time_sec`, `qcom,overtemp_bat_decidegc`; в H.40 их никто не читает
  (используются другие свойства/логика). Порт даст паритет термоограничения зарядки; обычная зарядка
  работает и так.
- **D11. `qcom,vooc-normal-to-little-cool-current` не парсится** `[B]` риск низкий, идея.
  Есть в DT `stm8s_fastcg@26`, в `oplus_vooc_fw.c` обработки нет.
- **D12. Аудио: `oplus,speaker-pa` в vendor-исходнике vs `oppo,speaker-pa` в H.41 DT** — влияет только
  если пересобирать аудио-модули; текущие стоковые H.41 `.ko` уже содержат `oppo,speaker-pa`
  (бинарно подтверждено). Ничего не делать для Image-only сборки.
- **D13. Вендорские модули: 32 `.ko`, vermagic совпадает, подписи чужие (ок через 0003),** из 969
  импортируемых символов отсутствуют только 8 `afe_dsm_*` (D9). `oppo_*` обёртки из 0003 этим набором
  не используются (безвредны). Wi-Fi/BT/modem/камера/сенсоры/мотор/три-стейт/haptics/зарядка —
  символы и DT-совместимости сходятся; отдельных гэпов не найдено. Камера в стоковом логе не
  упражнялась — проверить на устройстве.

---

## 5. Что нельзя / не стоит

| Идея | Почему |
|---|---|
| Разгон/undervolt CPU через OSM LUT | Регистры LUT защищены от записи (XPU/TZ), readback старый и на старте, и в рантайме |
| `CONFIG_HZ` 100 → 300/1000 | Вендорские `.ko` собраны под HZ=100; vermagic не кодирует HZ — таймауты в модулях поедут |
| LTO через GNU gold 2.27 | Нет алиаса `aarch64-linux-androidkernel-ld.gold`, gold не понимает ThinLTO-опции, плагин LLVMgold от clang 13 не гарантирован |
| CFI / Shadow Call Stack | 32 готовых вендорских `.ko` не инструментированы |
| `CONFIG_TRIM_UNUSED_KSYMS=y` | Отрежет символы, нужные вендорским `.ko` (скрытие SUSFS и так в `scripts/kallsyms.c`) |
| `CONFIG_LD_DEAD_CODE_DATA_ELIMINATION` | Скрытый символ без prompt, arm64 его не селектит; одного `--gc-sections` мало |
| `CONFIG_CPU_FREQ_GOV_INTERACTIVE` как основной | WALT + schedutil — штатная пара для SM8150 |
| KSM / THP / zswap / zram writeback | CPU/память/дублирование с zram и nandswap; на 8 ГиБ выгоды нет |
| `CONFIG_SECURITY_SELINUX_DEVELOP` / permissive | Уже выключено, безопасность |
| Убирать `CONFIG_DEBUG_LIST` / `FRAME_POINTER` / `SCHED_DEBUG` | Hardening/стектрейсы/доступ к `/proc/sys/kernel/sched_*` |
| `CONFIG_DEBUG_INFO` в проде | Только время сборки/размер `vmlinux` — выключить (C7) |
| WireGuard в ядро | В 4.14 нет; ради одного модуля менять single-Image смысла нет |
| `KPTI`-патч | `kpti=off` уже приходит от загрузчика (C1) |

---

## 6. Приоритетный план

**Сначала — без пересборки (проверить на устройстве, 10 минут):**
1. A1 — `scaling_governor` (не `performance` ли где-то).
2. A2 — schedutil (`pl`, `hispeed_*`, rate limits).
3. A3/A4 — input boost (`cpu_boost` и `sched_assist`), проверить, что не дублируется.
4. A6 — `core_ctl` пороги (нули → изоляция не работает).
5. A8 — GPU `default_pwrlevel`/`idle_timer`.
6. B7 — `swappiness=120–160` при `direct_swappiness=60`; B8 `kswapd_threads`; B17 — какой планировщик у `sda`.
7. B5 — `comp_algorithm` zram; B1 — `IonTotalCache`.
8. D3 — есть ли `/proc/touchpanel/{fp_enable,charge_detect}`.

**Первая пересборка (run27) — безопасные и полезные:** ✅ реализовано (D1 снят как не-баг — см. выше; D2 включён)
- ~~D1 + D2~~ → только D2 (тач: charge-detect алиас);
- C3 (убрать `pr_info`-спам SUSFS), C4 (`KSU_SUSFS_ENABLE_LOG` off или runtime), C5 (настоящий `path_umount`);
- C7 (`DEBUG_INFO` off), C13 (`SOFTLOCKUP_DETECTOR`+`WQ_WATCHDOG`), C6 (allowlist дельт);
- C11 (BBR+FQ), C8 (`DMESG_RESTRICT` — после проверки logcat), C14, C20 (пин KSU_VERSION).

**Вторая пересборка (run28) — память/производительность:**
- B1 (ION pool), B2 (`ION_DEFER_FREE_NO_SCHED_IDLE`), B3 (memleak debug off), B4 (A/B anti-fragmentation),
  B5 (zram lz4 default), A18 (`-mtune=cortex-a76`), C15 (`ARM64_LSE_ATOMICS`), D9 (`afe_dsm_*` стабы).

**Крупные этапы (отдельные ветки):**
- C2 — инкрементальный бэкпорт stable 4.14.181→336→OpenELA 357 (с приоритетом по CVE-матрице).
- C16 — production-safe ramoops/pstore (нативный сбор логов падений).
- C9 — эксперимент ThinLTO после фикса `msm_gsi.h` (только ветка).
- D5/D6/D10/D11 — паритет H.41-фич дисплея/зарядки по мере необходимости.

---

## 7. Команды для снятия runtime-значений (root)

```bash
# CPU / планировщик / GPU
for c in 0 4 7; do echo -n "cpu$c gov: "; cat /sys/devices/system/cpu/cpu$c/cpufreq/scaling_governor; done
for p in policy0 policy4 policy7; do echo -n "$p: "; cat /sys/devices/system/cpu/cpufreq/$p/schedutil/{up_rate_limit_us,down_rate_limit_us,hispeed_load,hispeed_freq,pl} | tr '\n' ' '; echo; done
for c in 0 4 7; do echo -n "cpu$c core_ctl: "; cat /sys/devices/system/cpu/cpu$c/core_ctl/{min_cpus,max_cpus,busy_up_thres,busy_down_thres,enable} | tr '\n' ' '; echo; done
cat /sys/module/cpu_boost/parameters/input_boost_freq; cat /proc/sys/kernel/input_boost_enabled /proc/sys/kernel/slide_boost_enabled 2>/dev/null
cat /sys/class/kgsl/kgsl-3d0/{default_pwrlevel,min_pwrlevel,max_pwrlevel,idle_timer,force_no_nap,pmqos_active_latency} 2>/dev/null
cat /sys/devices/system/cpu/vulnerabilities/meltdown
for z in /sys/class/thermal/thermal_zone*; do echo -n "$(cat $z/type): "; cat $z/temp; done

# Память / VM / хранилище
grep -E 'MemTotal|MemFree|MemAvailable|Cached|IonTotalCache|CmaTotal' /proc/meminfo
cat /sys/block/zram0/comp_algorithm /sys/block/zram0/disksize; cat /proc/swaps
cat /sys/block/sda/queue/scheduler /sys/block/sda/queue/read_ahead_kb /sys/block/sda/queue/fg_io_cnt_max /sys/block/sda/queue/both_io_cnt_max; cat /proc/sys/kernel/fg_io_opt
for f in swappiness direct_swappiness kswapd_threads extra_free_kbytes min_free_kbytes watermark_scale_factor dirty_ratio dirty_background_ratio; do echo -n "$f="; cat /proc/sys/vm/$f; done
cat /sys/module/lowmemorykiller/parameters/{enable_lmk,minfree,adj} 2>/dev/null
grep ' /data ' /proc/mounts

# Сеть / безопасность
cat /proc/sys/net/ipv4/tcp_available_congestion_control /proc/sys/net/ipv4/tcp_congestion_control
cat /proc/sys/kernel/unprivileged_bpf_disabled /proc/sys/kernel/perf_event_paranoid /proc/sys/kernel/kptr_restrict

# Устройство
ls /proc/touchpanel/
```

---

## 8. Проверка run28 на устройстве (26.12.2026)

Что подтверждено:
- **C3/C4**: в `dmesg` 0 строк `susfs: mark no sucompat checks` и 0 строк `susfs` — спам убран, лог SUSFS выключен.
- **C5**: `path_umount` в `/proc/kallsyms` (настоящая реализация, не weak-шим).
- **C11**: `tcp_available_congestion_control` = `cubic reno bbr`, текущий `cubic`.
- **C13**: `watchdog=1`, `watchdog_thresh=10`, `softlockup_all_cpu_backtrace`/`soft_watchdog` присутствуют.
- **C20**: сборка с закреплённым `KSU_VERSION=30201`.
- Ошибок/варнингов ядра в dmesg нет (нет soft lockup, workqueue stall, WARNING, BUG, Oops). `wglink_dlkm: module verification failed` — ожидаемо (`MODULE_SIG_FORCE=n`).
- **D9 подтверждён**: `max98937_dlkm` не грузится (8 × `Unknown symbol afe_dsm_*`); загружено 25 из 32 модулей.
- **Гэп (stealth), исправлен в run29**: в `/proc/kallsyms` были видны 89 символов `ksu_*` и 1 `susfs_*`
  (адреса нулевые), т.к. SUSFS-скрытие в `scripts/kallsyms.c` сравнивало имена **точно** со списком
  `ksu_susfs_prefixes[]` от старой версии KSU. **⚠ run29 → откатано в run31 (регрессия)**: патч 0013 добавляет скрытие по префиксам
  `ksu_`, `__ksu_`, `susfs_`, `kernelsu`.

Базовые runtime-значения (для планирования, снято на run28):
- governor: `schedutil` (все кластеры); schedutil: `pl=1`, `hispeed_load=90`, `hispeed_freq` 1209600/1612800/1612800, `up_rate_limit=0`, `down` 0/1000/1000.
- core_ctl: cpu0 `enable=0`; cpu4 min2/max3 up60/down30; cpu7 min0/max1 up60/down30.
- mem: MemTotal 7.64 ГиБ, MemAvailable ~4.25 ГиБ, `IonTotalCache` ~197 МиБ (на полу 200 МиБ), CMA 296 МиБ.
- zram: `[zstd]`, 4 ГиБ, занято ~0.9 ГиБ; `/proc/swaps` priority 32758 (nandswap).
- VM: `swappiness=160`, `direct_swappiness=60`, `kswapd_threads=1`, `extra_free_kbytes=62191`, `min_free_kbytes=10816`, `watermark_scale_factor=1`, `dirty_ratio=20`, `dirty_background_ratio=5`.
- UFS: `sda` — `[cfq]` (legacy), `read_ahead_kb=128`, `fg_io_cnt_max=20`, `both_io_cnt_max=10`, `fg_io_opt=1`.
- LMK: `enable_lmk=1`; `process_reclaim=1`.
- GPU: `default_pwrlevel=4`, `min_pwrlevel=4`, `max_pwrlevel=0`, `idle_timer=80`, `force_no_nap=1`, `pmqos_active_latency=44`.
- sysctl: `kptr_restrict=2`, `perf_event_paranoid=-1` (OOS), `unprivileged_bpf_disabled=0`, `dmesg_restrict=0`.
- touch: `sec_refresh_switch` 60/90 Гц работает; `sec_enable_fingerprint_mode: touchhold_enable: 0` при инициализации.

---

## 9. Регрессия run29/run30 и откат (27.12.2026)

После прошивки run30 вернулся старый симптом: долгая загрузка, нет обоев, нет
навигации жестами, adb не поднимается (system_server, вероятно, в цикле падений),
перезагрузка через некоторое время. Снять логи не удалось (adb недоступен), поэтому
в run31 откачена вся партия run29/30 (патчи 0012–0016 и 8 конфиг-дельт + `-mtune`),
ядро приведено к проверенному состоянию run28. Подозреваемые для повторного
тестирования по одному: `ARM64_LSE_ATOMICS` (+0016), ION pool 64 МиБ (0014),
`ION_DEFER_FREE_NO_SCHED_IDLE`, отключение memleak-debug, `-mtune=cortex-a76`,
`SCHED_STACK_END_CHECK`/`BUG_ON_DATA_CORRUPTION`/`SECURITY_DMESG_RESTRICT`,
патчи 0012 (стабы `afe_dsm`), 0013 (скрытие kallsyms), 0015 (`read_u64`).

Ход возврата: run31 = откат к run28 (работает); **run32/run33 = партия A**: только
патчи 0012/0013/0015 (без конфига и кодогена). Далее по одной партии за сборку:
B — память (memleak-debug off, `ION_DEFER_FREE_NO_SCHED_IDLE`, ION pool 64 МиБ),
C — `ARM64_LSE_ATOMICS` (+0016), D — `SCHED_STACK_END_CHECK` + `BUG_ON_DATA_CORRUPTION`
+ `SECURITY_DMESG_RESTRICT`, E — `-mtune=cortex-a76`.

### 9.1. Результат run33 (партия A) — 29.12.2026
Прошито, проверено по adb: `4.14.180-perf+ #1 SMP PREEMPT Tue Dec 29 15:05:54 UTC
2026`; `/proc/modules` — 26 модулей, `max98937_dlkm` `Live`; в dmesg 0 строк
`Unknown symbol` / `disagrees about version` / `Loading of unsigned module is
rejected` (0012); в `/proc/kallsyms` под root 0 записей `ksu_`/`__ksu_`/`susfs_`/
`kernelsu` (0013); MemAvailable ~4.1 ГиБ; `sys.boot_completed=1`. Регрессии нет.

### 9.2. Найденный попутно баг NFC (не связан с партиями) — 29.12.2026
`com.android.nfc` в вечном crash-loop (`NoSuchElementException`, `Could not find
'android.hardware.nfc@1.2::INfc/default'`), в run28 ровно то же — баг старый.
I2C-устройство 4-0028 (`pn5xx@28`, compatible `nxp,pn544`) без драйвера,
`/dev/pn553` нет. Причина: `pn544_probe` → `CHECK_NFC_CHIP(PN557)` →
`is_support_chip()` из `drivers/nfc/oplus_nfc/oplus_nfc.c` требует, чтобы
`oplus_nfc` спрогался по compatible `oplus-nfc-chipset`, а DTB H.41 содержит узел
`nfc_chipset` с compatible **`oppo-nfc-chipset`** и свойствами `chipset-18821 =
"NQ330"` (`/proc/oplusVersion/prjName` = 18821). Драйвер не матчится → флаг
`support_nfc=false` → `probe` возвращает `-ENOMEM` (без defer) → HAL не поднимается.
Фикс: патч `0017` — добавить `{.compatible = "oppo-nfc-chipset"}` в `onc[]`.

### 9.3. run34 = партия B (память) + фикс NFC
- `0014`: `MIN_ION_POOL_PAGES` 51200→16384 (200→64 МиБ), `MIN_ION_POOL_PAGES_BOOTUP`
  102400→32768 (400→128 МиБ на фазу bootup).
- конфиг: `ION_DEFER_FREE_NO_SCHED_IDLE=y`; `DUMP_TASKS_MEM=n`, `KMALLOC_DEBUG=n`,
  `VMALLOC_DEBUG=n` (отладочная memleak-бухгалтерия OPlus).
- `0017`: алиас `oppo-nfc-chipset` (фикс NFC, см. 9.2).
- Ожидаемая проверка на устройстве: `IonTotalCache` ~64–70 МиБ вместо ~197 МиБ,
  MemAvailable выше, запуск камеры без деградации; `/dev/pn553` есть, `com.android.nfc`
  не падает, `service list | grep nfc` показывает `android.hardware.nfc@1.2::INfc`.

### 9.4. run34/run35 бутлуп: диагностика через diag-драйвер — 29.12.2026
run34 (партия B: 0014 + `ION_DEFER_FREE_NO_SCHED_IDLE=y` + memleak-debug off +
0017 NFC) дал бутлуп. Собрана diag-копия run35 (`diag_dump=1`, тот же код):
`/data/local/tmp/oos_kmsg_0/1.txt` + `_prev_0/1.txt` (по ~33 с на загрузку) и
`oos_diag_info.txt`. Что видно в логах:
- **Паники/oops ядра нет** (ramoops-снапшот пуст, kmsg без исключений): ядро и
  `init`/zygote/system_server живы, `bootanim` стартует.
- PHOENIX-стадии доходят до `ANDROID_PMS_READY`, после чего **система
  останавливается**: `AMS_READY`/`SYSTEMSERVER_READY`/`BOOT_COMPLETED` не
  наступают; `bootanim` не завершается (в норме 22.6 с, здесь жив до 26.4 с).
- В dropbox `system_server_wtf` от 19:10:51: system_server внутри
  `startOtherServices` → `WifiService` → OPlus WifiInjector (WTF «Manager
  wrapper not available: wifi», доброкачественный шум), затем тишина.
- Ровно через ~16.5 с после `PMS_READY` (26.0–26.3 с после старта bootanim,
  детерминированно в обеих загрузках) `init` получает
  `sys.powerctl='reboot,shell' from pid ... (reboot)`. Это **phoenix**:
  `libphoenix_native.so` содержит `phx_try_to_recovery` /
  `phx_is_bootup_critical_service` (список критичных сервисов: zygote,
  surfaceflinger, servicemanager, netd, graphics.allocator/composer и т.п.) и
  запускает `/system/bin/reboot`. Т.е. userspace-watchdog фиксирует зависание
  загрузки и перезагружает устройство → бутлуп.
- Критичные сервисы (zygote, surfaceflinger, netd, composer, allocator) в
  окне лога не падали; вероятная точка зависания — старт `NfcService` сразу
  после Wifi-сервисов: с патчем 0017 впервые появляется рабочий
  `INfc/default` + `/dev/pn553`, и system_server/приложение NFC уходит в
  вызов HAL, который не отвечает (драйвер pn553/HAL на H.41). В run28/31/33
  без 0017 HAL не регистрируется, `com.android.nfc` падает в своём процессе, а
  система грузится.
- **Решение:** временно убрать 0017 из сборки (патч остаётся в `patches/4.14/`,
  в `build.sh` отключён с комментарием); **run36 = только память** (0014 +
  4 конфиг-дельты). Если run36 загрузится — партия B принята, а виновник
  бутлупа — 0017; если снова бутлуп — делим память (0014 отдельно от конфига).

### 9.5. run36 (партия B без 0017) — тот же бутлуп; бисекция памяти
run36 (0014 + `ION_DEFER_FREE_NO_SCHED_IDLE=y` + memleak-debug off, без 0017)
дал такой же бутлуп, как run34/35 → **0017 (NFC) не виноват**, виновник в
партии памяти. Патч 0017 остаётся в `patches/4.14/` (отключён в `build.sh`,
можно вернуть после того, как разберёмся с памятью; он чинит `pn553`/NFC).
Следующий шаг бисекции — **run37 = только конфиг-дельты** (`ION_DEFER_FREE_NO_SCHED_IDLE=y`,
`DUMP_TASKS_MEM/KMALLOC_DEBUG/VMALLOC_DEBUG=n`), **без 0014** (патч 0014
отключён в `build.sh`, файл оставлен):
- если run37 загрузится → виновник 0014 (ION pool 64 МиБ), конфиг-дельты
  приняты; 0014 можно потом попробовать в более мягком варианте;
- если run37 снова бутлуп → виновник в конфиг-дельтах, делим дальше
  (`ION_DEFER_FREE_NO_SCHED_IDLE` vs отключение memleak-debug).

### 9.6. run37 (только конфиг-дельты) — бутлуп; бисекция конфига
run37 (без 0014 и 0017; `ION_DEFER_FREE_NO_SCHED_IDLE=y`, `DUMP_TASKS_MEM=n`,
`KMALLOC_DEBUG=n`, `VMALLOC_DEBUG=n`) дал **тот же бутлуп** → виновник в
конфиг-дельтах (4 символа). Дальше делим: **run38 = только
`ION_DEFER_FREE_NO_SCHED_IDLE=y`**, memleak-debug возвращён в стоковое `=y`
(0014 и 0017 по-прежнему отключены):
- если run38 загрузится → виновник — отключение memleak-debug
  (`DUMP_TASKS_MEM`/`KMALLOC_DEBUG`/`VMALLOC_DEBUG`), `ION_DEFER_FREE` принят;
- если run38 снова бутлуп → виновник — `ION_DEFER_FREE_NO_SCHED_IDLE`,
  отключаем и его (конфиг возвращается к рабочему run33), затем переходим к
  партиям C/D/E.

### 9.7. run38 загрузился: виновник — отключение memleak-debug
run38 (`ION_DEFER_FREE_NO_SCHED_IDLE=y` единственная дельта от стока, 0014/0017
отключены, 1917 опций, паритет OK) **загрузился штатно**: `4.14.180-perf+ #1 SMP
PREEMPT Wed Dec 30 14:35:35 UTC 2026`, `sys.boot_completed=1`, 26 модулей,
`max98937_dlkm` Live, kallsyms скрыт (0), MemAvailable ~4.3 ГиБ, dmesg без
`Unknown symbol`/`Oops`/`BUG`, в crash-буфере только пре-существующий
`com.android.nfc` (0017 отключён). Вывод: бутлуп run34–37 вызывало **отключение
memleak-debug** (`DUMP_TASKS_MEM/KMALLOC_DEBUG/VMALLOC_DEBUG=n`), а не 0014 и не
0017. `ION_DEFER_FREE_NO_SCHED_IDLE=y` принят.
**run39 = база run38 + 0014 (ION pool 64 МиБ) + 0017 (NFC-совместимость)** —
проверяем, что 0014 и 0017 сами по себе безопасны. memleak-debug остаётся `=y`.

### 9.8. run39 загрузился: 0014 + 0017 приняты; run40 = партия C (LSE)
run39 (база run38 + 0014 + 0017) загрузился и проверен: `4.14.180-perf+ #1 SMP
PREEMPT Wed Dec 30 15:06:37 UTC 2026`, `boot_completed=1`, 26 модулей,
`max98937_dlkm` Live, kallsyms скрыт, dmesg без ошибок/`Oops`/`BUG`, MemAvailable
4.27 ГиБ, `IonTotalCache` ~157 МиБ (пол 64 МиБ работает под давлением, на
холостом ходу пул не сжимается), load average 0.56 (crash-loop NFC исчез).
NFC: `/dev/pn553`, `/proc/oplus_nfc/chipset` = `NQ330`, `pn544_dev_open/ioctl`
от `nfc@1.2-service`, `com.android.nfc` живой, `android.nfc.INfcAdapter` в
service list, падений NFC в crash-буфере нет. 0014 и 0017 приняты.

**run40 = партия C:** `ARM64_LSE_ATOMICS=y` + патч `0016`
(`prfm pstl1strm, %2` в LL/SC-ветке `arch_spin_trylock`, иначе Clang 13 падает
с `attempt to move .org backwards`). Всё остальное — как в run39.

### 9.9. run40 загрузился (партия C принята); run41 = партия D (hardening)
run40 (`ARM64_LSE_ATOMICS=y` + 0016) загрузился и проверен: `4.14.180-perf+ #1
SMP PREEMPT Wed Dec 30 15:28:10 UTC 2026`, `boot_completed=1`, 26 модулей,
kallsyms скрыт, `CONFIG_ARM64_LSE_ATOMICS=y` в `/proc/config.gz`, dmesg 0
ошибок/`Oops`/`BUG`, MemAvailable 4.41 ГиБ, `IonTotalCache` ~69 МиБ (пол 64 МиБ
работает: пул сжался под давлением), NFC (`/dev/pn553`, `NQ330`,
`com.android.nfc` жив), в crash-буфере только шум загрузки `init`.
**run41 = партия D:** `SCHED_STACK_END_CHECK=y` (проверка переполнения стека в
`schedule()`), `BUG_ON_DATA_CORRUPTION=y` (порча связных списков → BUG, при
`DEBUG_LIST=y`), `SECURITY_DMESG_RESTRICT=y` (чтение kmsg без CAP_SYSLOG
запрещено; root/su по-прежнему читает). Остальное — как в run40.

### 9.10. run41 загрузился (партия D принята); run42 = партия E (-mtune)
run41 (`SCHED_STACK_END_CHECK=y`, `BUG_ON_DATA_CORRUPTION=y`,
`SECURITY_DMESG_RESTRICT=y`) загрузился и проверен: `4.14.180-perf+ #1 SMP
PREEMPT Wed Dec 30 15:45:13 UTC 2026`, `boot_completed=1`, 26 модулей,
`max98937_dlkm` Live, kallsyms скрыт, dmesg (под root) 0 ошибок/`Oops`/`BUG`,
`dmesg_restrict=1` — `adb shell dmesg` без root → `Operation not permitted`,
под `su` читается; NFC (`/dev/pn553`, `NQ330`, `com.android.nfc` жив);
`MemAvailable` 4.32 ГиБ, `IonTotalCache` ~63 МиБ.
**run42 = партия E:** `KCFLAGS="-mtune=cortex-a76"` в `make_args` (тюнинг
планирования инструкций под Kryo 485 big cores / Cortex-A76; новых ISA-фич не
добавляет, A55-кластер не затрагивает). Конфиг и патчи — как в run41.

### 9.11. run42 загрузился (партия E принята) — серия A–E завершена
run42 (`KCFLAGS=-mtune=cortex-a76`) загрузился и проверен: `4.14.180-perf+ #1
SMP PREEMPT Wed Dec 30 16:06:56 UTC 2026`, `boot_completed=1`, 26 модулей,
`max98937_dlkm` Live, kallsyms скрыт, dmesg (root) 0 ошибок/`Oops`/`BUG`,
`dmesg_restrict=1`, NFC (`/dev/pn553`, `NQ330`, `com.android.nfc` жив),
`MemAvailable` 4.39 ГиБ, `IonTotalCache` ~50 МиБ, в crash-буфере только шум
загрузки `init`, `media.camera`/`nfc` сервисы на месте, CPU в норме после
загрузки. Итог серии: run33 (A) → run38 (ION_DEFER_FREE) → run39 (+0014,+0017)
→ run40 (C: LSE+0016) → run41 (D: hardening) → run42 (E: -mtune) — все партии
приняты; единственное, что пришлось откатить — отключение memleak-debug
(`DUMP_TASKS_MEM/KMALLOC_DEBUG/VMALLOC_DEBUG=n`), оно и вызывало бутлуп.

## 10. Runtime-тюнинг на run42 (31.12.2026)

Сняты живые значения (run42) — OOS уже выставляет большинство тюнингов:
schedutil `pl=1`, `hispeed_load=90`, `hispeed_freq` 1209.6/1612.8 МГц,
`up=0`/`down=0/1000`; WALT `upmigrate=95`, `downmigrate=85`,
`group_up=100`, `group_down=95`, `rotate_big_tasks=1`; core_ctl 60/30
(cpu4 min2/max3, cpu7 min0/max1); GPU `default_pwrlevel=4`, `idle_timer=80`,
`pmqos_active_latency=44`, `msm-adreno-tz`; `swappiness=160`,
`direct_swappiness=60`, `extra_free_kbytes=62191`; `sda` `[cfq]`,
`fg_io_opt=1`; zram `[zstd]` 4 ГиБ; `/data` смонтирован с `discard`;
`lmkd` активен, kernel LMK (enable_lmk=1) за 5 ч ни разу не сработал.
A2/A6/A8/B7/B12 трогать не нужно.

Что реально дало эффект (замеры на устройстве):
- **`read_ahead_kb` на dm-0..dm-3: 512 → 2048 КиБ.** `dd` 300 МиБ с
  `drop_caches` (4 итерации, /data=dm-2): 512 → ~835 МБ/с, 1024 → ~1043 МБ/с,
  2048 → ~1195 МБ/с (+43% к стоку); 4096 без выигрыша. `sda` (128) на путь
  /data не влияет (readahead считается на queue dm-2); init.qcom.rc сам когда-то
  ставит 2048, но init.rc позже перезаписывает на 512.
- **`kswapd_threads`: 1 → 2** (`OPLUS_MULTI_KSWAPD`) — появились `kswapd0:0` и
  `kswapd0:1`, без побочных эффектов.
- **`watermark_scale_factor`: 1 → 10** — low/high Normal zone 15010/15553 →
  16002/17537 страниц (~+6–10 МБ запаса), эффект небольшой, оставлено.
- zram `compact`: `echo 1 > compact` — `mem_used` 413839→413618 КБ (~0.2 МБ),
  бесполезно, не закрепляем.
- `enable_lmk=0` не требуется: kernel LMK не срабатывал, убивает `lmkd`
  (`am_kill` в events). `cpu_boost`/`sched_assist` input boost не включаем —
  OPlus управляет ими по сценам.

Закреплено скриптом `extras/99-titan-tunables.sh` →
`/data/adb/service.d/99-titan-tunables.sh` (KernelSU, исполняется на
late_start; init.rc уже выставил 512, поэтому наш 2048 остаётся). Удалить файл —
вернуть дефолты OOS.

### 10.1. Первая проверка после перезагрузки: кто сбрасывает тюнинги
После ребута значения не удержались: `dm-*=512`, `wsf=1`, `kswapd_threads=2`.
Причина: `init.qcom.rc` в `on property:sys.boot_completed=1` пишет
`read_ahead_kb=512` для dm-0..2 (а `init.qcom.rc` до этого — 2048 «на время
загрузки»), а `/vendor/bin/init.qcom.post_boot.sh` (строки 865/4934/5110)
пишет `watermark_scale_factor=1`. service.d-скрипт исполняется раньше
(`late_start`), поэтому его значения перезаписываются.
Исправлено: `extras/99-titan-tunables.sh` теперь в фоне ждёт
`sys.boot_completed=1`, спит 15 с, применяет значения, затем повторяет через
45 с; пишет лог в `/data/local/tmp/99-titan-tunables.log`. `kswapd_threads=2`
держится и без повтора (его никто не перезаписывает).

### 10.2. Проверка после ребута — ок; как делиться с сообществом
После второго ребута: `dm-0..3=2048`, `kswapd_threads=2`,
`watermark_scale_factor=10`; в `/data/local/tmp/99-titan-tunables.log` две
строки `applied` (через 15 с и 60 с после `boot_completed`). Тюнинги
закреплены на устройстве через `/data/adb/service.d/99-titan-tunables.sh`
(KernelSU; тот же путь работает и в Magisk).
**Для сообщества:** AnyKernel3-zip несёт только ядро (Image/DTB) — скрипт
`/data/adb/service.d/` в zip не входит, поэтому у других пользователей
тюнинги не применятся, пока они сами не установят скрипт (нужен root
KernelSU/Magisk): `cp 99-titan-tunables.sh /data/adb/service.d/ && chmod 755`.
Без скрипта ядро работает штатно с дефолтами OOS (dm read_ahead 512,
watermark_scale_factor 1, kswapd_threads 1). Для раздачи удобно оформить
KernelSU/Magisk-модуль (module.prop + service.sh) или положить скрипт в
релиз с инструкцией. Ядро рассчитано на OOS 12.1 H.41 (совместимость со
стоковыми .ko H.41, патчи 0003/0004/0010/0012/0017).

## 11. Бэкпорт stable 4.14.y — часть 1 (патч 0018)

Скачаны инкрементальные патчи stable 4.14.180→4.14.336 (kernel.org, 156 шт.),
из них собраны изменения по файлам, которые OPlus не менял (сверено с
v4.14.180 upstream: `PRISTINE`), и одним патчем `0018` применены (dry-run
`--fuzz=0` на чистом дереве OK):
- `fs/seq_file.c` — CVE-2021-33909 (переполнение `seq_buf_alloc`, Sequoia);
- `net/netfilter/x_tables.c` + `net/ipv4/netfilter/ip_tables.c` +
  `net/ipv6/netfilter/ip6_tables.c` — CVE-2021-22555 (heap OOB write в
  xt_compat, memset `newinfo->entries`), блокировки `xt[af].mutex` в
  match/target_revfn, `smp_mb()` в `xt_replace_table`, `acpar.fragoff = 0`
  в `ip6t_do_table` (x_tables.c у OPlus менялся только в
  `xt_alloc_table_info` — ханки не пересекаются);
- `net/sched/cls_u32.c` — CVE-2022-29581 (UAF при удалении/замене u32-узла,
  `__u32_destroy_key`), порядок валидации `TCA_U32_INDEV`, убрано копирование
  `res` в `u32_init_knode`;
- `net/ipv6/esp6.c` — CVE-2022-27666 (heap overflow в `esp6_output_head`,
  `page_address` вместо kmap, проверка `ALIGN(...) > PAGE_SIZE`), проверка
  ошибки `pskb_trim` в `esp_remove_trailer`;
- `net/sched/cls_fw.c`, `net/sched/cls_route.c`, `net/sched/act_api.c` —
  валидация handle/indev/classid, TTL для `TC_ACT_REPEAT` (защита от
  бесконечного цикла);
- `ipc/sem.c` — перенос `rcu_read_lock()` до чтения `queue.status`
  (semtimedop race/UAF);
- `kernel/ptrace.c` — `PTRACE_KILL` через `send_sig_info`, защита от
  «spurious pid» в `ptrace_freeze_traced`, проверка `PTRACE_O_SUSPEND_SECCOMP`
  в `ptrace_attach`;
- `net/rds/recv.c` — zero-init cmsg (утечка стека), корректный break при
  ошибке `rds_cmsg_recv`;
- `net/bluetooth/hidp/core.c` — wait queue на `ctrl_sock`, `del_timer_sync`;
- `net/ipv6/ip6_tunnel.c`, `net/ipv6/sit.c` — `dev_hold` в init, порядок
  destroy в netns, гонки MTU (`WRITE_ONCE`), `needed_headroom`, prl-список.

Не вошло в часть 1 (нужны связанные файлы/заголовки, отдельными частями):
`net/unix/af_unix.c` (scm.h / sk_peer_lock / unix_gc), `fs/signalfd.c`
(`wake_up_pollfree`), `net/ipv6/route.c`/`ip6_input.c` (OPlus-правки),
`net/bluetooth/l2cap_core.c`, `hci_event.c`, `hci_sock.c`, `fs/ext4/*`,
`kernel/futex.c`, `fs/eventpoll.c`, `net/packet/af_packet.c`, `net/ipv4/tcp*`
(OPlus-правки или большие серии).

### 11.1. Бэкпорт stable — часть 2 (патч 0019: Bluetooth + signalfd)
- **Bluetooth целиком**: все изменившиеся файлы `net/bluetooth/` и
  `include/net/bluetooth/` (24 файла, 208 ханков; все pristine vs v4.14.180,
  `hidp/core.c` уже в части 1): `l2cap_core.c` (55 ханков — BleedingTooth
  CVE-2020-12351/12352, L2CAP UAF/refcount/ERTOM), `hci_event.c` (36),
  `hci_sock.c` (14), `sco.c`, `hci_core.c`, `l2cap_sock.c`, `a2mp.c`, `mgmt.c`,
  `rfcomm`, `cmtp`, `6lowpan.c`, `smp.c`, `amp.c`, `hci_conn.c`,
  `hci_request.c`, `hci_sysfs.c` + `include/net/bluetooth/{bluetooth,hci_core,l2cap}.h`.
- **signalfd**: `fs/signalfd.c` + `kernel/sched/wait.c` + `include/linux/wait.h`
  (у OPlus в wait.h только `#define wake_up_sync`, ханки не пересекаются) —
  `wake_up_pollfree()` / `__wake_up_pollfree()`, фикс UAF при
  signalfd+epoll (CVE-2021-...).
- Патч `0019` (67 КБ) собран из секций stable-инкрементов, применённых
  последовательно в scratch; dry-run `--fuzz=0` на дереве OPlus — OK, 24 файла.
- Не вошло (следующие части): ext4 (много файлов, часть модифицирована OPlus:
  `ext4.h/namei/inode/super/mballoc/inline/extents/ialloc/ioctl/dir/file/...`;
  pristine только `xattr.c`, `resize.c`, `block_validity.c`, `indirect.c`,
  `migrate.c`, `extents_status.c`, `fsmap.c`, `include/trace/events/ext4.h` —
  нужна проверка зависимостей от ext4.h), `af_unix.c` (scm.h/sk_peer_lock/gc),
  `af_packet.c`, `futex.c`, `eventpoll.c`, `tcp_input.c`, `ip6_input.c`,
  `route.c` — файлы с OPlus-правками.

### 11.2. Бэкпорт stable — часть 3 (патч 0020)
18 файлов, 50.8 КБ; все pristine vs v4.14.180, кроме OPlus-модифицированных
`af_packet.c` (18 строк: `handle_dhcp`, `copy_from_user(sizeof)`, порядок
`bitmap_free`), `include/linux/ipv6.h`/`include/net/ipv6.h`/`sctp/structs.h`
(мелкие правки, ханки не пересекаются). Dry-run `--fuzz=0` на дереве OPlus — OK.
- `net/packet/af_packet.c` — 49 ханков (packet_set_ring/packet_snd/recv/проверки
  длин; ханк 4.14.258-259 `bitmap_free` уже есть в дереве OPlus — пропущен);
- `net/netlink/af_netlink.c` — 23 ханка (netlink UAF/refcount/validation);
- `net/core/rtnetlink.c` + `include/net/rtnetlink.h` — 11 ханков;
- `net/sctp/socket.c` + `include/net/sctp/{constants,sctp,structs}.h` — 24 ханка
  (в structs.h ханк `bool from_addr_param` уже в OPlus — пропущен);
- `net/sched/sch_qfq.c` (8), `sch_fq_codel.c` (2);
- `kernel/seccomp.c` — 5 ханков (`SECCOMP_MODE_DEAD`, KILL_PROCESS);
- `ipc/shm.c` + `include/linux/shm.h` — 9 ханков (`shm_clist_rm` race/UAF);
- `net/ipv6/ipv6_sockglue.c` + `include/linux/ipv6.h` + `include/net/ipv6.h` — 7;
- `net/ipv4/fib_frontend.c` (2), `net/core/fib_rules.c` (1).

Осталось на следующие части: ext4 (нужен аккуратный разбор с OPlus `ext4.h`:
переименование `ext4_data_block_valid` → `ext4_inode_block_valid` и др.),
`af_unix.c` (нужны `include/net/scm.h`, `sk_peer_lock`, `unix_gc`), `futex.c`,
`eventpoll.c`, `tcp_input.c`, `ip6_input.c`, `route.c`, `cred.c` (atomic_long_t),
`netfilter/nf_conntrack_*`, `igmp.c`, `ip_tables` уже вошли.

### 11.3. Часть 3 (0020) — первая попытка и исправление
Первая версия 0020 включала ещё `af_packet.c`, `sctp/*`, `ipv6_sockglue.c`
(+`include/linux/ipv6.h`, `include/net/ipv6.h`) — сборка run45 упала:
- `ip6_dst_lookup_flow`: ханк `include/net/ipv6.h` меняет сигнатуру на 4
  аргумента, а все вызывающие (`net/ipv6/*`, `l2tp_ip6.c`, `sctp/ipv6.c`)
  не обновлены; `ipv6_sockglue.c` тянет `__ipv6_sock_ac_close` из `anycast.c`;
- `af_packet.c`: новые хелперы `packet_sock_flag*`, `PACKET_SOCK_*`,
  `af_packet_net`, `skb_setup_tx_timestamp` — из `net/packet/internal.h` и
  `include/linux/skbuff.h`/`net/core/skbuff.c` (не входили в патч);
- `sctp`: `sctp_endpoint_hold` в `structs.h` и `sctp_for_each_transport`
  требуют ещё `endpointola.c`/`sctp_diag.c` и т.д.
**Исправлено:** `0020` пересобран только из самодостаточных файлов (10 файлов,
23.5 КБ): `af_netlink.c`, `rtnetlink.c` + `rtnetlink.h`, `sch_qfq.c`,
`sch_fq_codel.c`, `seccomp.c`, `ipc/shm.c` + `shm.h`, `fib_frontend.c`,
`fib_rules.c`; dry-run `--fuzz=0` OK. Отложено в часть 4+: `af_packet.c`
(добрать `net/packet/internal.h` + `skb_setup_tx_timestamp`),
`ipv6_sockglue.c` (широкий набор ipv6-файлов), `sctp/*` (доп. файлы).

### 11.4. Бэкпорт stable — часть 4 (патч 0021: AF_PACKET + зависимости)
5 файлов, 17.7 КБ; dry-run `--fuzz=0` на дереве OPlus — OK:
- `net/packet/af_packet.c` — 49 ханков (4.14.258 `bitmap_free` уже в OPlus —
  пропущен), `net/packet/internal.h` (`packet_sock_flag*`, `PACKET_SOCK_*`,
  `atomic_long_t mapped`), `net/packet/diag.c`;
- `include/linux/netdevice.h` — `struct packet_type.af_packet_net`
  (4.14.264-265, один ханк);
- `include/net/sock.h` — `_sock_tx_timestamp()` / `skb_setup_tx_timestamp()`
  (4.14.275-276, один ханк).
Осталось: `ipv6_sockglue.c` (+`include/linux/ipv6.h`, `include/net/ipv6.h`,
все вызывающие `ip6_dst_lookup_flow`: `net/ipv6/{af_inet6,datagram,inet6_connection_sock,ip6_output,raw,syncookies,tcp_ipv6}.c`, `net/dccp/ipv6.c`, `net/l2tp/l2tp_ip6.c`, `net/sctp/ipv6.c`; `anycast.c`+`addrconf.h` для `__ipv6_sock_ac_close`), и `sctp` (`socket.c`, `endpointola.c`, `sctp_diag.c`).

### 11.5. Бэкпорт stable — часть 5 (патч 0022: ext4 xattr)
4 файла (23 ханка, 10.2 КБ), dry-run `--fuzz=0` на дереве OPlus — OK:
- `fs/ext4/xattr.c` — CVE-2022-1184 (UAF в ext4_xattr_set_entry при удалении
  xattr), корректный `ext4_xattr_inode_dec_ref`/`iput`, проверки
  `EXT4_INODE_HAS_XATTR_SPACE`, `lockdep_set_subclass(I_DATA_SEM_EA)`;
- `fs/ext4/xattr.h` — `EXT4_INODE_HAS_XATTR_SPACE` и вспомогательное;
- `fs/ext4/acl.h`;
- `fs/ext4/ext4.h` — только ханк `I_DATA_SEM_EA` (4.14.316-317); OPlus-правки
  ext4.h не затронуты.
Почему не ipv6_sockglue в этой части: группа `ipv6_sockglue.c` требует
связного рефакторинга 4.14.181+ (`ip6_dst_lookup_flow` с 4 аргументами,
`ipv6_stub.ipv6_dst_lookup_flow`, `__ipv6_sock_ac_close`, `inet6_cleanup_sock`)
с правкой `include/net/ipv6.h`, `include/net/addrconf.h`, `net/ipv6/af_inet6.c`,
`ip6_output.c`, `route.c`, `tcp_ipv6.c`, `raw.c`, `datagram.c`,
`inet6_connection_sock.c`, `syncookies.c`, `anycast.c`, `net/dccp/ipv6.c`,
`net/l2tp/l2tp_ip6.c`, `net/sctp/ipv6.c` — часть из них модифицирована OPlus
(ip6_output.c 48 строк, route.c 57), риск и объём высокие; отложено отдельно.

## 12. TitanTune: KernelSU-модуль + Rust-APK отключения троттлинга (31.12.2026)

Реализовано в `titan-tune/` (id модуля `titantune`, версия v1.0):
- **Модуль**: `module.prop`, `service.sh` (ждёт `sys.boot_completed`, применяет
  прежние runtime-тюнинги `dm-* read_ahead=2048`, `kswapd_threads=2`,
  `watermark_scale_factor=10` с повтором через 45 с; автоустанавливает APK
  `com.titan.tune` через `pm install -r`; при `state=on` сбрасывает бэкап и
  запускает демон), `uninstall.sh` (возврат стока, удаление APK и состояния),
  `bin/titan-tuned` (Rust, aarch64, 372 КБ, только libc/libdl),
  `app/TitanTune.apk` (193 КБ).
- **Rust-логика** (`src/throttle.rs`): отключение не-батарейных thermal-зон
  (`mode=disabled`, fallback — подъём trip-точек: passive/active/hot → 110 °C,
  critical → 120 °C), `msm_thermal.enabled=N`, `core_ctl.enable=0` + online всех
  CPU, `scaling_max_freq=cpuinfo_max_freq` для всех policy, KGSL
  `thermal_pwrlevel=0`/`max_pwrlevel=0`/`min_pwrlevel=num-1`, остановка
  init-сервисов с `thermal` в пути (`thermal-engine` и т.п.) и добивание
  оставшихся процессов. Батарейные/зарядные/BCL-зоны (`batt*`, `charg*`, `bcl*`,
  `pm8150b*`, `ibat*`, `vbat*`, `bms*`, `usb*`) не трогаются; LMH — аппаратный,
  в статусе `hardware-managed`.
- **Бэкап/восстановление**: при включении сохраняются исходные значения в
  `/data/adb/titantune/backup.tsv` (сброс на каждой загрузке в `service.sh`),
  при выключении восстанавливаются, thermal-сервисы запускаются обратно.
- **Демон** (`titan-tuned daemon`) переприменяет настройки каждые 15 с и пишет
  статус в `/data/adb/titantune/status.txt` + зеркала в `/data/local/tmp/titantune/`
  и `files/` приложения; состояние — `on`/`off` в `/data/adb/titantune/state`.
- **APK**: Java-оболочка (`MainActivity`, один `Switch`, без AndroidX) + Rust
  `libtitan_tune.so` (JNI: `nativeSetEnabled`, `nativeSync`, `nativeModulePresent`;
  вызывает `su -c /data/adb/modules/titantune/bin/titan-tuned on|off|sync`).
  Подпись v3 dev-ключом `keystore/titantune.jks` (pass `android`).
- **Сборка**: `titan-tune/build.sh` (Rust через NDK clang 26, `aapt2`/`javac`/`d8`/
  `zipalign`/`apksigner` из build-tools 34, JDK 11, Python `pack.py`), результат —
  `titan-tune/dist/TitanTune-v1.0.zip` (382 КБ, 5 файлов: `module.prop`,
  `service.sh`, `uninstall.sh`, `bin/titan-tuned`, `app/TitanTune.apk`).
- **Проверка**: APK подписан и проходит `apksigner verify` (v3), ELF AArch64 с
  зависимостями только `libc.so`/`libdl.so`, JNI-символы на месте; установка и
  проверка на устройстве — после подключения телефона.

### 12.1. TitanTune v1.1: проверка на устройстве и исправления (31.12.2026)
Установлен на run48 (KernelSU). Выявлено и исправлено:
- **Код 126 в приложении**: KernelSU распаковывает модуль без exec-бита
  (`bin/titan-tuned` и `service.sh` = 0644). Исправлено: `chmod 755` в начале
  `service.sh` и в JNI-команде (`su -c "chmod 755 …; titan-tuned on|off|sync"`);
  `versionCode` поднят до 2 (v1.1).
- **Фильтр батареи**: в v1.0 не ловились `pm8150_tz`, `pm8150l_*`, `soc`, `wp-therm`
  → добавлены (`pm8150`, `soc`, `wp-therm`), теперь 22 зоны остаются штатными.
- **Thermal HAL**: v1.0 останавливал `android.thermal-hal` и
  `thermal_mnt_hal_service` (лишнее, init перезапускал HAL) → исключены
  (`hal`/`/bin/hw/`); останавливаются `thermal-engine`, `vendor.thermal-engine`,
  `thermal_top`; добиваются процессы `thermal-engine`, `thermal_top`,
  `autochmod.sh thermal`.
Проверка на устройстве: 81 зона — 59 `mode=disabled` (`skin-therm`, `msm-therm`,
`gpuss-*`, `cpu-*-step/usr`, `lmh-dcvs-*` и др.), 22 оставлены (`pm8150*`,
`pm8150b-ibat/vbat/bcl`, `pm8150l-*`, `soc`, `wp-therm`, `bms`, `battery`),
`trips_raised=0`; `core_ctl` 0 (cpu0/4/7), 8 CPU online; `scaling_max_freq` =
`cpuinfo_max_freq` (policy0/4/7); KGSL `thermal_pwrlevel=0`, `max_pwrlevel=0`,
`min_pwrlevel=4`; `thermal-engine` (2 процесса) и `thermal_top` остановлены,
Thermal HAL работают; `on`/`off` восстанавливают/применяют; после ребута
состояние `on` сохранилось, демон поднялся (переприменение каждые 15 с,
`updated` меняется), тюнинги `dm-0/dm-2=2048`, `kswapd=2`, `wsf=10` применены,
APK v1.1 установлен, приложение открывается и показывает `STATE: ON`.

### 11.6. Бэкпорт stable — часть 6 (патч 0023: ext4)
17 файлов, 41.8 КБ; dry-run `--fuzz=0` на дереве OPlus — OK, последовательное
применение после `0022` — OK:
- `fs/ext4/block_validity.c` + `ext4.h` (`ext4_inode_block_valid` вместо
  `ext4_data_block_valid`) + две оставшиеся замены вызовов в `inode.c`;
  вызовы в `extents.c`, `indirect.c`, `mballoc.c` обновлены их же ханками;
- `fs/ext4/ext4_extents.h` — защита `EXT_MAX_EXTENT`/`EXT_MAX_INDEX` при
  `eh_max == 0`;
- `fs/ext4/extents.c` (5 секций), `mballoc.c` (9), `inline.c` (8), `ioctl.c` (4),
  `ialloc.c` (3), `migrate.c` (3), `resize.c` (6), `indirect.c` (3), `fsmap.c` (2),
  `extents_status.c`, `dir.c`, `file.c`, `fsync.c` — все ханки применились
  без fuzz (OPlus-правки в этих файлах не конфликтуют);
- `fs/ext4/ext4.h` — кроме уже применённого `I_DATA_SEM_EA`: `ext4_update_dx_flag`
  (проверка `EXT4_INODE_INDEX`), прототип `ext4_inode_block_valid`, `1U << ...`
  в `TEST_FLAG_VALUE`.
Не вошло в часть 6 (OPlus-модифицированный контекст, ханки не легли с
`--fuzz=0`; вручную/позже): остальные ханки `inode.c` (2 секции из 16:
`I_DIRTY_INODE` и `ext4_write_end` inline-check), `namei.c` (7 из 14),
`super.c` (1 из 11: error-path recovery), `page-io.c` (1 из 2: bounce page
refactor). Причина отказов — OPlus-правки и отсутствующие в 4.14.180 макросы
(`I_DIRTY_INODE` из более позднего stable).

### 11.7. Бэкпорт stable — часть 7 (патч 0024: SCTP)
16 файлов, 32.9 КБ; dry-run `--fuzz=0` на дереве OPlus — OK; пересечений с
предыдущими патчами нет:
- `include/net/sctp/{constants,sctp,structs}.h`: `SCTP_ADDR*_ALLOWED/PEERSUPP`
  (битовые флаги), `sctp_transport_traverse_process` (переименование
  `sctp_for_each_transport`, все вызывающие в `socket.c`/`sctp_diag.c`),
  `int sctp_endpoint_hold()`, `struct sctp_endpoint.rcu`;
- `net/sctp/{associola,auth,bind_addr,endpointola,input,ipv6,protocol,
  sctp_diag,sm_make_chunk,sm_sideeffect,sm_statefuns,socket,transport}.c`:
  фиксы SCTP (use-after-free/refcount, обработка параметров INIT/ASCONF,
  длины чанков, diag, socket options, ipv6/v4 bind и т.д.).
- **Пропущены как уже присутствующие в OPlus H.40**: `4.14.239-240`
  (`bool from_addr_param` + проверки длины в `bind_addr/input/ipv6/protocol/
  sm_make_chunk/structs.h`) и `4.14.247-248` (`asconf` length check в
  `input.c`, SET_PRIMARY в `sm_make_chunk.c`) — в дереве OPlus они уже есть
  (проверено по `bool sctp_v6_from_addr_param`/`sctp_v4_from_addr_param`,
  проверкам `param_hdr.length` и `ntohs(ch->length) < sizeof(*asconf)+...`).
  Все 16 файлов после пропуска этих двух секций применились с `--fuzz=0`.

### 11.7.1. run50: ошибки сборки SCTP и исправление 0024
run50 упал на двух местах:
- `net/sctp/socket.c:8362`: `implicit declaration of function 'inet6_sock_destruct'`
  — ханк `sctp_v6_destruct_sock`/`sctp_v6_init_sock` из stable требует
  `inet6_sock_destruct()` из IPv6-бэкпорта (`include/net/ipv6.h` + `af_inet6.c`),
  который ещё не применён;
- `net/sctp/ipv6.c:274/332`: `too many arguments to function call, expected 3,
  have 4` — два ханка меняют `ip6_dst_lookup_flow(sk, fl6, final_p)` на
  4-аргументную сигнатуру из IPv6-рефакторинга (`include/net/ipv6.h`).
**Исправлено:** из `0024` убраны секция `net/sctp/ipv6.c` целиком и последние
два ханка `socket.c` (`sctp_v6_destruct_sock`/`sctp_v6_init_sock` и
`prot.init/.destroy`); остались 15 файлов (31.1 КБ), `--fuzz=0` dry-run OK,
`inet6_sock_destruct`/4-арг. вызовов в патче нет, старый
`sctp_v6_destroy_sock` с `inet6_destroy_sock` сохранён. Эти ханки войдут в
IPv6-часть. Следующая сборка — **run51**.

### 11.8. Бэкпорт stable — часть 8 (патч 0025: остатки ext4)
3 файла, 13.5 КБ; dry-run `--fuzz=0` на дереве OPlus и последовательно после
`0023` — OK:
- `fs/ext4/super.c` — все секции stable, кроме 1 ханка: `ext4_mark_recovery_complete`/
  `ext4_clear_journal_err` теперь возвращают `int` (ошибки recovery/журнала
  пробрасываются в mount/remount), `BUG_ON(!ext4_has_feature_journal)` →
  `WARN_ON_ONCE` + возврат ошибки, `ext4_commit_super` без `buffer_mapped`
  проверки, `failed_mount8` без `#ifdef CONFIG_QUOTA`; вручную исправлены
  forward-декларации (`static void` → `static int`), из-за которых ханк не лёг;
- `fs/ext4/page-io.c` — `io_submit_add_bh()` принимает `pagecache_page` и
  `bounce_page` раздельно (`bio_add_page` использует bounce, `wbc_account_io` —
  pagecache), плюс `set_buffer_write_io_error`; call-site поправлен вручную
  (`io_submit_add_bh(io, inode, page, bounce_page, bh)`);
- `fs/ext4/inode.c` — `ext4_write_end()`: inline-data ветка только при
  `EXT4_STATE_MAY_INLINE_DATA` (1 ханк, вручную).
Отложено: `fs/ext4/namei.c` (7 секций не легли из-за OPlus-правок: 194-195
`ext4_search_dir`, 203-204 `-EPERM→-EXDEV`, 228-229/231-232 `release_bh`,
282-283 `dx_probe`, 309-310 `inlined`, 326-327 `get_dx_countlimit` — нужен
ручной разбор) и `inode.c` ханк `I_DIRTY_INODE` (требует 4.14.217-218:
`include/linux/fs.h` + `fs/fs-writeback.c`).

### 11.9. Бэкпорт stable — часть 9 (патч 0026: fs)
14 файлов, 17.7 КБ; dry-run `--fuzz=0` на дереве OPlus — OK; пересечений с
патчами 0000–0025 нет:
`fs/aio.c`, `fs/attr.c`, `fs/binfmt_elf.c`, `fs/binfmt_misc.c`, `fs/buffer.c`,
`fs/coredump.c`, `fs/direct-io.c`, `fs/file.c`, `fs/inode.c`, `fs/libfs.c`,
`fs/pipe.c`, `fs/pnode.c`, `fs/select.c`, `fs/xattr.c` (стабильные фиксы:
переполнения/утечки/гонки, binfmt, pipe, xattr, select и т.д.).
`fs/splice.c` не изменился — его stable-ханки уже присутствуют в OPlus базе.
Исключено:
- `fs/exec.c`, `namei.c`, `readdir.c`, `stat.c`, `statfs.c`, `super.c` —
  пересекаются с SUSFS-патчами `0008`/`0009` (при применении 0026 до них
  ломается порядок); нужен отдельный ручной разбор/перестановка;
- `fs/block_dev.c` (не лёг `4.14.185-186`), `fs/eventpoll.c` (не лёг
  `4.14.200-201`), `fs/file_table.c` (не лёг `4.14.256-257`).
Отложено также: `fs/ext4/namei.c` (7 секций) и `inode.c` `I_DIRTY_INODE`
(нужен 4.14.217-218 `fs.h`+`fs-writeback.c`).

### 11.9.1. run53: ошибки сборки fs-батча и исправление 0026
run53 упал на двух файлах:
- `fs/select.c:1011/1044`: `implicit declaration of function 'set_restart_fn'`
  — хелпер из stable-серии `restart_block`/`thread_info`, в OPlus базе его нет;
- `fs/file.c:713/726`: `implicit declaration of 'get_file_rcu_many'` и
  `'fput_many'` — хелперы из `fs/file_table.c`/`include/linux/fs.h`
  (патч `4.14.256-257`, который на OPlus не лёг).
**Исправлено:** `fs/select.c` и `fs/file.c` убраны из `0026`; осталось
12 файлов (13.8 КБ), dry-run `--fuzz=0` OK, `set_restart_fn`/`fput_many`/
`get_file_rcu_many` в патче отсутствуют. Следующая сборка — **run54**.

### 11.10. Бэкпорт stable — часть 10 (патч 0027: kernel + ipc)
31 файл, 233 ханка, 39 КБ (патч 66 КБ); dry-run `--fuzz=0` на дереве OPlus — OK;
проверено совместно с `0003` (module.c) и `0008`/`0009` (sys.c, reboot.c) —
после `0027` SUSFS-патчи ложатся (с offset), порядок в build.sh соблюдён.
- `ipc/util.c`;
- `kernel/`: `acct.c`, `async.c`, `audit.c`, `audit_fsnotify.c`,
  `audit_watch.c`, `auditfilter.c`, `auditsc.c`, `compat.c`, `cred.c`,
  `extable.c`, `fork.c`, `kexec_core.c`, `kexec_file.c`, `kprobes.c`,
  `kthread.c`, `module.c`, `padata.c`, `pid_namespace.c`, `profile.c`,
  `reboot.c`, `relay.c`, `smp.c`, `smpboot.c`, `sys.c`, `sysctl.c`,
  `tracepoint.c`, `tsacct.c`, `umh.c`, `up.c`, `watchdog_hld.c`.
Исключено: `kernel/elfcore.c` (stable 4.14.220-221 удаляет файл — пропущено),
`kernel/{cpu,cpu_pm,exit,futex,panic,signal,workqueue}.c` (ханки не легли с
`--fuzz=0`; вернём отдельно). Дальше — часть 11: `mm/*` + остатки kernel.

### 11.10.1. run55: ошибки сборки kernel/ipc-батча и исправление 0027
run55 упал на 6 файлах (остальные 25 собрались):
- `kernel/fork.c` — `hugetlb_count_init`, `oom_adj_mutex`, `MMF_MULTIPROCESS`
  (нужны mm/hugetlb и include/linux/sched.h из других stable-частей);
- `kernel/cred.c` — `atomic_t` vs `atomic_long_t` (нужен переход счётчиков
  `struct cred` на `atomic_long_t` в `include/linux/cred.h`);
- `kernel/smpboot.c` — `kthread_set_per_cpu` без объявления в заголовке;
- `kernel/module.c` — конфликт с `0003` и отсутствующие `enum mod_license`/
  `symsearch.license` из `include/linux/module.h`;
- `kernel/compat.c` — `user_access_begin` с 3 аргументами (нужен stable-патч
  `uaccess`), `kernel/auditfilter.c` — `audit_send_list_thread` без объявления.
**Исправлено:** все 6 файлов убраны из `0027`; осталось 25 файлов (44.9 КБ),
dry-run `--fuzz=0` OK. Следующая сборка — **run56**.

### 11.10.2. run56: ошибка выбора stage и link error audit_send_list
run56 был запущен с **`stage=stock`** (в логе `Stage: stock (stage1-stock)`), а не
`susfs` — артефакт с KSU/SUSFS не собирался. При этом сборка дошла до линковки
и упала: `kernel/auditfilter.o: undefined reference to audit_send_list`.
Причина: `0027` правил `kernel/audit.c`, где stable-патч переименовывает
`audit_send_list()` → `audit_send_list_thread()` и обновляет вызов в
`auditfilter.c`; но `auditfilter.c` был исключён из `0027` после run55, поэтому
старый `auditfilter.c` остался без `audit_send_list()`.
**Исправлено:** `kernel/audit.c` тоже убран из `0027` (осталось 24 файла,
36.5 КБ), dry-run `--fuzz=0` OK; старые `audit.c`/`auditfilter.c` согласованы.
Следующая сборка — **run57, обязательно `stage=susfs`**.

### 11.10.3. run57: зависание на логотипе OnePlus (до bootanim)
run57 (0027: 24 файла) не загрузился: зависание на статичном логотипе, до
bootanim. Наиболее вероятная причина — частично применённый stable-патч
`4.14.219-220`: он меняет API per-cpu kthread (`kthread_create_on_cpu()` больше
не ставит `KTHREAD_IS_PER_CPU`, вместо этого `smpboot.c` должен вызывать
`kthread_set_per_cpu()` из `include/linux/kthread.h`). В `0027` попал только
`kernel/kthread.c`, а `kernel/smpboot.c` был исключён ранее (ошибка компиляции
из-за отсутствия объявления) и `include/linux/kthread.h` не добавлялся — в
итоге per-cpu smpboot-потоки остались без флага, что ломает hotplug/park при
загрузке. Плюс `kernel/kthread.c` в OPlus уже модифицирован относительно
4.14.180.
**Исправлено:** `kernel/kthread.c` убран из `0027` (осталось 23 файла,
31.4 КБ), пара `kthread.c`/`smpboot.c` остаётся в OPlus-состоянии; dry-run
`--fuzz=0` OK. Следующая сборка — **run58**. Если снова зависнет — бисекция
оставшихся 23 файлов (первыми проверяем OPlus-модифицированные `smp.c`,
`sys.c`, `sysctl.c`).

### 11.11. Бэкпорт stable — часть 11 (патч 0028: IPv6 + SCTP-хвосты)
51 файл, 68.3 КБ; построен инкрементально поверх 0018–0027 (dry-run на
дереве OPlus без учёта 0018–0027 даёт «reversed» только для `net/sctp/socket.c`,
что ожидаемо; последовательно после 0024 применяется без ошибок). Внутри:
- `include/linux/ipv6.h`, `include/net/ipv6.h`, `include/net/addrconf.h`;
- `net/ipv6/*` — 45 файлов: `ipv6_sockglue.c` (`__ipv6_sock_ac_close`,
  `inet6_cleanup_sock`), `af_inet6.c` (`inet6_sock_destruct`), `route.c`,
  `ip6_output.c`, `tcp_ipv6.c`, `udp.c`, `raw.c`, `datagram.c`, `anycast.c`,
  `syncookies.c`, `ip6_input.c`, `addrconf.c`, `icmp.c`, `mcast.c`, `ip6_gre.c`,
  `ip6_tunnel.c` (без новых изменений), `sit.c` (без новых), `esp6.c` (без
  новых), `netfilter/*`, `ila/*`, `seg6*`, `ping.c`, `reassembly.c`, `xfrm6*`;
- `net/dccp/ipv6.c`, `net/l2tp/l2tp_ip6.c`;
- `net/sctp/ipv6.c` (4-арг. `ip6_dst_lookup_flow`; секция 239-240 пропущена —
  уже в OPlus) и `net/sctp/socket.c` (`sctp_v6_destruct_sock` /
  `sctp_v6_init_sock` / `inet6_sock_destruct`).
Ожидаемые ошибки сборки из-за OPlus-контекста: `ip6_output.c` (1 секция
269-270), `ndisc.c` (322-323), `nf_socket_ipv6.c` (246-247, 321-322), `udp.c`
(313-314) — применены все остальные хунки; если компиляция упадёт, поправим
пачкой по логу.

### 11.12. run59: ошибки сборки IPv6-группы и закрытие зависимостей (0029)
run59 упал на 7 файлах (все — нехватка companion-изменений):
- `ip6_output.c` — `skb_list_walk_safe`, `skb_mark_not_on_list` →
  `include/linux/skbuff.h` + `net/core/skbuff.c` (4.14.216-217);
- `tcp_ipv6.c` — `inet_ehash_nolisten` 3 арг. и `skb_clone_and_charge_r` →
  `include/net/inet_hashtables.h`, `net/ipv4/inet_hashtables.c`, `tcp_ipv4.c`,
  `net/dccp/ipv4.c` (4.14.276-277) и `include/net/sock.h` (4.14.305-306);
- `udp.c` — `udp_destruct_common` → `include/net/udp.h`, `udplite.h`,
  `net/ipv4/udp.c`, `udplite.c`, `net/dccp/{dccp.h,proto.c}` (4.14.313-314);
- `icmp.c`/`ip6_icmp.c` — `__icmpv6_send`/`ip6_icmp_send_t` →
  `include/linux/icmpv6.h`, `include/net/icmp.h`, `net/ipv4/icmp.c`
  (4.14.222-223);
- `qmi_rmnet.c` — `icmp6_hdr` (транзитивный include пропал после правки
  `include/linux/ipv6.h`) → добавлен явный `#include <linux/icmpv6.h>`;
- `nf_socket_ipv6.c` — `ipv6_var` (не легли секции 246-247/321-322 на
  OPlus-контекст) → файл исключён из `0028` (остаётся сток OPlus).
**Исправлено:** `0028` = 50 файлов; новый `0029` = 17 файлов (14.2 КБ),
dry-run `--fuzz=0` OK, `include/net/sock.h` проверен последовательно после
`0021`. Следующая сборка — **run60**.

### 11.12.1. run60: одна ошибка — inet_connection_sock.c
run60 дошёл до конца net/ и упал только на `net/ipv4/inet_connection_sock.c:785`:
`inet_ehash_insert(req_to_sk(req), NULL)` — `too few arguments, expected 3, have 2`.
Причина: в `0029` из патча `4.14.276-277` был взят `include/net/inet_hashtables.h`
(новая 3-аргументная сигнатура `inet_ehash_insert/nolisten`), но пропущен
companion-файл `net/ipv4/inet_connection_sock.c` из того же патча.
**Исправлено:** ханк добавлен в `0029` (18 файлов), dry-run `--fuzz=0` OK.
Следующая сборка — **run61**.

### 11.12.2. run61: link error sctp_transport_traverse_process
run61 скомпилировался полностью, но упал на линковке:
`sctp_diag.o: undefined reference to sctp_transport_traverse_process`.
Причина: при сборке `0028` секция `net/sctp/socket.c` была сгенерирована как
diff «после 0024 → SRC+4.14.313-314» и фактически откатывала переименование
`sctp_for_each_transport → sctp_transport_traverse_process` из `0024`.
**Исправлено:** секция `socket.c` в `0028` пересобрана как diff
«после 0024 → после 0024 + 2 ханка `sctp_v6_destruct_sock`/`sctp_v6_init_sock`»
(всего 2 ханка, 868 байт); проверено последовательно: `0024` → `0028`
(`traverse` на месте, `old` = 0). Следующая сборка — **run62**.

### 11.13. Бэкпорт stable — часть 13 (mega, патч 0030)
772 файла (523 .c + 249 заголовков), ~1.07 МБ; dry-run `--fuzz=0` — OK.
Взяты ВСЕ оставшиеся стабильные изменения 4.14.180→336 для `mm/`, `kernel/`,
`ipc/`, `security/`, `net/` (кроме уже сделанных ipv6/bluetooth/sctp/packet) и
`include/{linux,net,uapi/linux}` заголовков, которые применились целиком без
fuzz (файл с любым неулегшимся хунком пропускался целиком, чтобы не ломать
API). Исключены файлы, уже затронутые `0000`–`0029`, и файлы SUSFS
(`0008`/`0009`). Ожидаемы ошибки компиляции из-за OPlus-контекста/недостающих
companion-заголовков — чиним пачкой по логу.
