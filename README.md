# OnePlus 7 Pro (guacamole) — ядро для стоковой OxygenOS 12.1

Сборка ядра для OnePlus 7 Pro (SM8150) на базе стокового исходника OnePlusOSS
(OxygenOS 12.1 / Android 12, Linux 4.14.180) **полностью в GitHub Actions**, без
локальной сборки. Репозиторий содержит только обвязку: workflow, скрипт сборки и
патчи. Исходник ядра и тулчейны забираются из GitHub по закреплённым коммитам.

Сводный список возможных улучшений ядра (по итогам исследования субагентов):
[`docs/IMPROVEMENTS.md`](docs/IMPROVEMENTS.md).

## Статус этапов

| Этап | Что | Статус |
|------|-----|--------|
| 1 | Чистое стоковое ядро `4.14.180-perf+`, AnyKernel3 zip, проверка и полировка | **Готово и стабильно** (run18): фиксы 0003 (совместимость с вендорскими модулями H.41), 0004 (`oppo,*` DT), 0006 (NULL-deref в ION/kswapd0) |
| 2 | SukiSU Nova (`builtin`, ручные хуки для 4.14) | **Готово** (run20): ядро загружается, SukiSU Nova Manager видит ядро и рут |
| 3 | SUSFS | **Готово** (run22+): SUSFS v2.4.0 (патчи 0008/0009), отображается в системе |

## Закреплённые версии

| Компонент | Репозиторий | Ref | Commit |
|-----------|-------------|-----|--------|
| Ядро | `OnePlusOSS/android_kernel_oneplus_sm8150` | `oneplus/sm8150_s_12.1_op7pro` | `180d787684d5965be5145bcfbf666ed427b4ea18` («Synchronize code for oneplus GM1911_11_H.40», 2023-07-21) |
| Vendor-модули (vendor/oplus, vendor/qcom) | `OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8150` | `oneplus/sm8150_s_12.1_op7pro` | `993439581252cf872cd3c184ed3eb9e0f286f4c3` («Synchronize code for oneplus GM1911_11_H.33», 2023-07-20) |
| Clang | `grm34/proton-clang` | `ZenMaxBuilder` (Clang 13.0.0) | `9fb011b183fe7e69b04b873ef6533b4b077e3c5e` |
| GCC 4.9 binutils | `LineageOS/android_prebuilts_gcc_linux-x86_aarch64_aarch64-linux-android-4.9` | `lineage-19.1` | `5e030eafe024784a73cdf47e6936ac0dbfc763dc` |
| AnyKernel3 | `snowwolf725/AnyKernel3` | `oneplus7` | `7d3e8ee728a28c6b0b9ce21cb665613df3958f9a` |
| SukiSU Nova | `SukiSU-Nova/SukiSU-Nova` | `builtin` | `4bec532dd447e2852aa8932afa768255350c103a` |

**Про layout.** В публичном дропе ядра OnePlus 64 пути (block/oplus_foreground_io_opt,
touchpanel, fingerprint, exfat, sched_assist и т.д.) — это симлинки вида
`../../../vendor/oplus/...`. Поэтому сборка идёт не в «плоском» клоне, а в дереве,
повторяющем раскладку Android-дерева OnePlus:

```
<WORK_DIR>/tree/kernel/msm-4.14   # OnePlusOSS/android_kernel_oneplus_sm8150
<WORK_DIR>/tree/vendor            # содержимое android_kernel_modules_and_devicetree_oneplus_sm8150
```

В таком layout все 104 симлинка ядра и 5 симлинков vendor-репозитория разрешаются
(проверено по индексам обоих репозиториев). Без vendor-репозитория сборка падает
ещё на `make ..._defconfig`: `block/Kconfig: can't open file
"block/oplus_foreground_io_opt/Kconfig"`.

Defconfig: `vendor/sm8150-perf_defconfig`. Команда сборки повторяет проверенную
схему для OOS 12 на OP7: `ARCH=arm64 LLVM=1 LLVM_IAS=1 CLANG_TRIPLE=aarch64-linux-gnu-
CROSS_COMPILE=aarch64-linux-androidkernel- CROSS_COMPILE_ARM32=arm-linux-gnueabi- O=out`,
`CC="ccache clang"`, `TARGET_PRODUCT=msmnile`, `BRAND_SHOW_FLAG=oneplus`.

`LOCALVERSION="+"` задаётся явно, чтобы `scripts/setlocalversion` не зависел от
состояния git-дерева и ядро стабильно собиралось как `4.14.180-perf+` (как сток).
Если на вашем стоке `uname -a` показывает `4.14.180-perf` без плюса — при запуске
workflow укажите `localversion` = `auto` (или пустое значение).

## Как запустить сборку

1. Создайте пустой репозиторий на GitHub. Папка `op7pro-oos12-kernel` уже
   инициализирована как git-репозиторий (ветка `main`):
   ```bash
   cd op7pro-oos12-kernel
   git remote add origin git@github.com:<you>/<repo>.git
   git push -u origin main
   ```
   Если `.git` не сохранился:
   `git init -b main && git add -A && git commit -m "OP7 Pro OOS 12.1 kernel build pipeline"`,
   затем `git remote add origin ...` и `git push -u origin main`.
2. В репозитории: **Actions → Build kernel → Run workflow**.
   - `stage`: `stock` (этап 1) или `sukisu` (этап 2).
   - `localversion`: `+` (по умолчанию).
   - `release_tag`: можно оставить пустым (тогда только артефакт) или указать,
     например `stage1-stock-r1` — workflow создаст/обновит GitHub Release.
   - `prerelease`: по умолчанию `true`.
3. Результат: артефакт `OP7Pro-OOS12.1-<stage>-<kernel>-run<N>` и (опционально)
   Release с zip, `SHA256SUMS`, `build-info.txt`, `config-<stage>.config`,
   `kernel.release`, `release-notes.md`.

Первый прогон занимает ~25–45 минут (полная сборка с `CONFIG_DEBUG_INFO=y` на
2–4 vCPU); тулчейны и `ccache` кешируются между запусками.

## Готовый `boot.img` (fastboot / TWRP → Install Image)

Если нужен не AnyKernel3 zip, а целый образ `boot.img`, его можно собрать из
стокового `boot.img` (header v2, OOS 12.1) и нашего `Image` из артефакта:

```bash
python3 scripts/repack_boot.py --stock boot_stock.img --image Image --out boot_new.img
```

Скрипт (`scripts/repack_boot.py`, чистый Python 3, без зависимостей):
- оставляет стоковые `ramdisk`, `recovery_dtbo` и `dtb` без изменений;
- подменяет `kernel` на наш `Image`, пересчитывает `kernel_size` и
  `recovery_dtbo_offset` в заголовке, сдвигает последующие секции;
- у стокового OOS 12.1 `vbmeta` без подписи (`algorithm_type = 0`, `avbtool 1.1.0`),
  поэтому скрипт пересчитывает SHA256 в hash-дескрипторе `boot`
  (`sha256(salt + boot_data)`) и переносит блок `AVB0` + футер `AVBf` на новое
  место — AVB остаётся самосогласованным;
- добивает файл нулями до размера стокового образа (96 МиБ = размер partition);
- сам проверяет результат (kernel/ramdisk/dtbo/dtb, AVB-хеш, размер) и печатает
  SHA256.

Прошивка: `fastboot flash boot boot_new.img` (на A/B попадёт в активный слот) или
в TWRP → Install → Install Image → Boot. Перед прошивкой — бэкап стокового boot.

## Диагностическая сборка: дамп ramoops после зависания (`diag_dump`)

На стоковой OOS 12.1 `/sys/fs/pstore` недоступен из adb shell (SELinux:
`ls: /sys/fs/pstore: Permission denied`), `dmesg` тоже закрыт, а adb на локскрине
не авторизован до разблокировки — поэтому лог зависания нельзя снять обычным путём.
Для этого в workflow есть отдельный флаг **`diag_dump`** (по умолчанию `false`;
**никогда не включать для обычных сборок**): при `diag_dump = true` к ядру
добавляется патч `0005-diag-ramoops-dump.patch` (драйвер
`drivers/misc/oos12_diag_ramoops.c` + обход SELinux-проверки AVC на время записи):

1. `core_initcall` (до `postcore_initcall` драйвера ramoops, который сбрасывает
   заголовки зон): делает снимок региона ramoops из живого DT (fallback
   `0xa9800000 + 0x400000` из `recovery_dtbo`) — panic-запись и консольное
   кольцо прошлой загрузки сохраняются как есть; если адрес из живого DT
   отличается от `0xa9800000`, снимается и он.
2. `late_initcall`: `sysctl_hung_task_timeout_secs = 15`; `hung_task_panic`
   остаётся `0` (паника не нужна: она отключает прерывания, и запись лога на
   диск уже не сделать). `khungtaskd` просто печатает стеки зависших задач.
3. Раз в секунду (как только смонтирован `/data`): копирует весь буфер
   `printk` (128 КиБ, через `oos_diag_kmsg_snapshot()` в `kernel/printk/printk.c`)
   в `/data/local/tmp/oos_kmsg_0.txt` / `oos_kmsg_1.txt` по очереди с `fsync`.
   На первой успешной записи после загрузки прошлая пара **всегда**
   перезаписывает `oos_kmsg_prev_0.txt` / `oos_kmsg_prev_1.txt` — это лог
   ровно предыдущей загрузки (то есть зависшей, если текущая загрузка идёт
   после неё).
4. Один раз за загрузку: `/data/local/tmp/oos_diag_info.txt` (cmdline,
   `memstart_addr`, узел `ramoops` в живом DT, состав `/reserved-memory`),
   `/data/local/tmp/oos_live_dt.txt` (текстовый дамп живого device tree,
   база + применённые оверлеи) и `ramoops_prev.bin` / `ramoops_a9800000.bin`.
5. Panic notifier: при `panic()` (BUG(), явный panic, фатальный oops в
   прерывании) ядро отключает прерывания и останавливает остальные CPU, и
   периодический писатель уже не успевает сбросить лог. Notifier на паникующем
   CPU пишет причину паники и весь буфер `printk` (вместе с oops/panic-стеком)
   в заранее открытый `/data/local/tmp/oos_panic.txt` и делает `fsync`.
   На следующей загрузке прошлый файл сохраняется как `oos_panic_prev.txt`.
   Если после зависания `oos_panic.txt` пуст — значит это не panic (дедлок
   спинлоков/аппаратный стоп), а не «паника без лога».
6. Печать отчётов lockdep/BUG/oops: каждая строка `printk` проверяется на
   маркеры (`circular locking dependency`, `possible recursive locking`,
   `BUG: spinlock`, `kernel BUG at`, `Unable to handle kernel`, ...). После
   первого маркера в течение 5 с `vprintk_emit()` сам сбрасывает буфер в
   `/data/local/tmp/oos_flush.txt` (не чаще раза в 50 мс) с той же CPU,
   которая печатает отчёт — так отчёт lockdep успевает лечь на диск ещё до
   того, как CPU уйдёт в спин на залоченном локе.
7. Флаг **`diag_lockdep`** (workflow, требует `diag_dump=true`): включает
   `CONFIG_PROVE_LOCKING` (за собой тянет `LOCKDEP`, `DEBUG_LOCK_ALLOC`,
   `DEBUG_SPINLOCK`, `DEBUG_MUTEXES`), переключает действие на spinlock-bug с
   watchdog bite на panic (чтобы panic notifier поймал отчёт) и пропускает
   проверку parity конфига. Суффикс артефакта — `-lockdep`.
8. Heartbeat-строки в `printk` (только при `diag_dump=true`): `oos_diag: hb_t
   <jiffies>` печатается из timer softirq каждые 2 с, `oos_diag: hb_w <jiffies>`
   — из workqueue снимка каждую секунду. По хвосту `oos_kmsg_*.txt` видно, что
   именно встало при зависании: если оборвались оба — стоят все CPU/прерывания
   (hard hang); если `hb_t` идёт, а `hb_w` нет — живы таймеры, но встала
   очередь работ (например, запись на диск); если идут оба, а система мертва —
   зависание в userspace (system_server/zygote).
9. При `diag_dump=true` дополнительно включаются `CONFIG_SOFTLOCKUP_DETECTOR`
   (стек CPU, крутящегося в ядре >20 с с включёнными прерываниями) и
   `CONFIG_WQ_WATCHDOG` (стек зависшего воркера workqueue через 30 с). Parity
   конфига для diag-сборок пропускается.

Порядок действий:

1. Actions → Build kernel: `stage=stock`, `diag_dump=true` → артефакт
   `...-stage1-stock-diag-4.14.180-perf-run<N>` (в имени zip есть `-diag`).
2. Перепаковать `boot.img` с `Image` из артефакта
   (`scripts/repack_boot.py`, cmdline можно не менять) и прошить.
3. Дать устройству зависнуть (разблокировка → зависание) и **ничего не нажимать
   ~90–120 с**: если зависание в userspace, через 60 с сработает Watchdog
   system_server и сам сбросит `sysrq`-дампы в лог; если в ядре — сработают
   softlockup/WQ-watchdog/hung_task; если всё встало — устройство
   перезагрузится по аппаратному watchdog. После этого можно перезагрузиться
   вручную.
4. Перезагрузиться в bootloader, прошить стоковый `boot_stock.img` (или
   `boot_magisk.img` — стоковое ядро + Magisk, тогда `/sys/fs/pstore` и
   `dmesg` доступны через `su -c`), загрузиться, разблокировать, затем:
   ```bash
   adb shell ls -la /data/local/tmp/
   adb pull /data/local/tmp/oos_kmsg_0.txt
   adb pull /data/local/tmp/oos_kmsg_1.txt
   adb pull /data/local/tmp/oos_kmsg_prev_0.txt
   adb pull /data/local/tmp/oos_kmsg_prev_1.txt
   adb pull /data/local/tmp/oos_panic.txt
   adb pull /data/local/tmp/oos_panic_prev.txt
   adb pull /data/local/tmp/oos_flush.txt
   adb pull /data/local/tmp/oos_diag_info.txt
   adb pull /data/local/tmp/oos_live_dt.txt
   adb pull /data/local/tmp/ramoops_prev.bin
   python3 scripts/parse_ramoops_dump.py ramoops_prev.bin -o ramoops
   ```
   `parse_ramoops_dump.py` разбирает зоны `persistent_ram` (`sig 0x43474244`),
   распаковывает запись `====<sec>.<usec>-C` (zlib) / `-D` и печатает
   `ramoops.dmesg.txt` (panic-дамп с трейсами задач/стеками) и
   `ramoops.console.txt` (хвост консольного кольца до зависания). Если
   `ramoops_prev.bin` не содержит сигнатур `DBGC`, значит на устройстве
   ramoops не активен — тогда лог берётся из `oos_kmsg_*.txt` / `oos_panic*.txt`.

## Прошивка

- Прошивать **zip из AnyKernel3** через TWRP (Install → выбрать zip) или через
  приложение-флешер ядер (Kernel Flasher, FKM и т.п.). Устройство A/B:
  AnyKernel3 патчит только `boot` активного слота, ramdisk и DTB остаются на месте.
- **До прошивки сделайте бэкап стокового boot обоих слотов** (через TWRP или
  `dd` из root-шелла), чтобы был путь отката. Вернуться на другой слот:
  `fastboot --set-active=a|b`.
- Если TWRP на OOS 12 не установлен, не пытайтесь ставить его «наугад» — используйте
  флешер ядер с root-доступом или заранее подготовленный boot.img.

## Проверка после прошивки (этап 1)

Автоматическая часть (read-only, по adb):

```bash
bash scripts/verify-device.sh dist/config-stock.config
```

Скрипт печатает `uname -a`, `/proc/version`, ключевые опции из `/proc/config.gz`,
жалобы ядра на подпись/vermagic модулей, `/proc/modules`, содержимое
`/vendor/lib/modules`, следы SukiSU/SUSFS в `dmesg` и diff конфига со сборкой.
На user-сборках `dmesg` может быть закрыт — тогда посмотрите его из root-шелла
(`su -c dmesg`).

Ручная часть:

1. `uname -a` → `4.14.180-perf+` (сверьте со стоком до прошивки).
2. `dmesg | grep -iE 'module|verif|sign' | head` → допустимо
   `module verification failed ... tainting kernel` для стоковых `.ko`; не должно
   быть `Loading of unsigned module is rejected`, `disagrees about version`,
   `Unknown symbol`.
3. Wi-Fi, SIM/звонки, звук, камеры, отпечаток, вибрация, экран, глубокий сон.
4. `zcat /proc/config.gz | diff -u - config-stock.config` → конфиг совпадает со
   сборкой (на стоке `CONFIG_IKCONFIG_PROC=y`).
5. `cat /proc/version` — компилятор Clang 13, дата сборки.

## Полировка этапа 1 (после первого прогона на устройстве)

Первый собранный `Image` (прогон 6) загружался очень долго, затем показывал
закрываемую табличку «Система Android: Произошла внутренняя ошибка», лагал, не
рисовал обои и через некоторое время перезагружался. Причина — конфиг отличался от
продового конфига стока. Сравнение `config-stock.config` с конфигом, извлечённым из
стокового `boot.img` (`IKCFG_ST`/`IKCFG_ED` в стоковом `Image`, он же
`/proc/config.gz` на устройстве, лежит в `configs/oos12.1-stock-4.14.180-perf.config`),
показало ровно один класс отличий — отладочные опции, которые OnePlus выключает в
пользовательских сборках:

- в дереве ядра есть `arch/arm64/configs/vendor/debugfs.config`
  (`CONFIG_PAGE_OWNER=n`, `CONFIG_DEBUG_FS=n`), который сборочная система OnePlus
  подмешивает к `sm8150-perf_defconfig`; обычный `make ..._defconfig` его не
  применяет;
- из-за `DEBUG_FS=y` и `PAGE_OWNER=y` (defconfig задаёт их явно) в сборку
  попадали `PAGE_EXTENSION`, `STACKDEPOT` (`STACK_HASH_ORDER_SHIFT=12`),
  `MSM_IDLE_STATS` (+ bucket-параметры), `QTI_RPM_STATS_LOG`, `QMP_DEBUGFS_CLIENT`,
  `REGMAP_ALLOW_WRITE_DEBUGFS`, `BLK_DEBUG_FS`, `BT_DEBUGFS`, `WIL6210_DEBUGFS`,
  а также `IPA_UT=y` (unit-тесты IPA, в стоке выключены) и
  `TOUCHPANEL_NT_PEN_SUPPORT=y` (новая опция H.40, в стоке отсутствует);
- `page_owner` + `stackdepot` сохраняют stack trace на каждое выделение страницы —
  это огромные накладные расходы аллокатора и памяти: отсюда медленная загрузка,
  лаги, падение `system_server` (табличка «Система Android»), отсутствие обоев и
  перезагрузка по watchdog.

Что исправлено в `scripts/build.sh`:

1. `apply_production_config()` перед сборкой выключает `PAGE_OWNER`, `DEBUG_FS`
   (эквивалент `vendor/debugfs.config`), `IPA_UT`, `TOUCHPANEL_NT_PEN_SUPPORT` —
   зависимые опции (`PAGE_EXTENSION`, `STACKDEPOT`, `MSM_IDLE_STATS`,
   `QMP_DEBUGFS_CLIENT` и т.д.) уходят сами на `olddefconfig`.
2. `MODULE_SIG_FORCE=n` (см. ниже про подпись модулей): стоковые `.ko` из
   `/vendor/lib/modules` подписаны ключом OnePlus, а не нашим.
3. `TARGET_BUILD_VARIANT=user` в окружении сборки: `Makefile` OnePlus превращает его в
   `-DCONFIG_OPLUS_USER_BUILD` (иначе собирается debug-вариант с
   `-DCONFIG_OPLUS_DEBUG_BUILD`, и, например, `msm-poweroff` на панике выбирает
   `SCM_DLOAD_FULLDUMP` вместо `SCM_DLOAD_MINIDUMP`).
3. `verify_config_parity()` **до начала компиляции** сравнивает эффективный конфиг
   (`CONFIG_X=y/m/...`) с эталонным стоковым `configs/oos12.1-stock-4.14.180-perf.config`
   (с переименованием `OPPO_*` → `OPLUS_*`, т.к. в H.40 символы переименованы).
   Допустимые отличия: `MODULE_SIG_FORCE` и (для этапов 2/3) `KSU*`/`KPM*`/`SUSFS*`.
   Любое другое отличие — ошибка сборки сразу после конфигурирования, а не после
   40 минут компиляции.

Ожидаемый результат перепрогона: `Config parity with stock OOS 12.1: OK`,
ядро по поведению и производительности как сток.

## Этап 2: SukiSU Nova

Что делает workflow при `stage=sukisu`:

1. Скачивает `SukiSU-Nova/SukiSU-Nova` @ `4bec532` (ветка `builtin`, tarball без
   `.git`, чтобы Makefile SukiSU не пытался делать `git fetch --unshallow`).
2. Применяет `patches/4.14/0007-sukisu-4.14-legacy-api-compat.patch` к
   `KernelSU/` (аналог upstream PR `SukiSU-Nova/SukiSU-Nova#1081`, проверенный
   его автором на этом же коммите `4bec532`): убирает неиспользуемый
   `#include <linux/static_call.h>`, заменяет `kvcalloc()` на `kvzalloc()` для
   ядер < 4.18 и использует 3-аргументный `access_ok(VERIFY_WRITE, ...)` для
   ядер < 5.0 (KPM-файлы компилируются в unity-сборке и на 4.14). Затем
   `patches/4.14/0011-sukisu-quiet-susfs-exec-log.patch`: `pr_info()` на каждый
   exec в SUSFS-ветке `sucompat.c` заменён на `pr_debug_ratelimited()` (без
   dynamic debug — no-op), чтобы не засорять dmesg десятками строк на загрузку.
3. Линкует `drivers/kernelsu -> ../KernelSU/kernel`, добавляет
   `obj-$(CONFIG_KSU) += kernelsu/` в `drivers/Makefile` и
   `source "drivers/kernelsu/Kconfig"` в `drivers/Kconfig`.
4. Применяет `patches/4.14/0002-oos12.1-ksu-manual-hooks.patch` — ручные хуки для
   4.14, перебазированные под дерево OOS 12.1:
   - `fs/exec.c` — `ksu_handle_execveat` / `ksu_handle_execveat_sucompat` (после
     проверки `IS_ERR(filename)`);
   - `fs/open.c` — `ksu_handle_faccessat`;
   - `fs/stat.c` — `ksu_handle_stat` в `sys_newfstatat` и `sys_fstatat64`;
   - `fs/read_write.c` — `ksu_handle_vfs_read`;
   - `drivers/input/input.c` — `ksu_handle_input_handle_event`;
   - `fs/devpts/inode.c` — `ksu_handle_devpts`;
   - `fs/namespace.c` — `path_umount()`;
   - `kernel/reboot.c` — `ksu_handle_sys_reboot` (supercall).
5. Конфиг: `CONFIG_KSU=y`, `CONFIG_KSU_FEATURE_ADBROOT=y`, `CONFIG_KSU_DEBUG=n`,
   `CONFIG_KPM=n`, `CONFIG_KSU_SUSFS=n` (в `builtin` Kconfig `KSU_SUSFS` по
   умолчанию `y` — для этапа 2 её обязательно нужно выключать).
6. Берёт `KSU_VERSION` из параметра workflow `ksu_version` (по умолчанию
   `30201`, закреплено; при пустом значении вычисляет
   `30000 + commits(main) - 4001` через GitHub API) и передаёт его в make явно
   (чтобы rate-limit внутри Makefile SukiSU не уронил
   версию в fallback `13000` и она совпала с Manager).
7. Собирает и пакует zip (`stage2-sukisu`).

После прошивки:

- Установите **SukiSU Nova Manager** (`com.sukisu.nova`) версии, соответствующей
  ядру: в логе сборки и в `dmesg` ядро печатает
  `-- SukiSU-Nova version: <KSU_VERSION> [...]`, а в `build-info.txt` пишется
  `sukisu_version`. Manager берите из свежих CI/Release-артефактов
  `SukiSU-Nova` (ветка `main`).
- Проверьте: выдача root в Manager, `su` в терминале, `ksud`, монтирование
  модулей, App Profile, `adb root` (фича ADB Root), SELinux Enforcing, отсутствие
  регрессий железа и ошибок в `dmesg`.
- KPM на этапе 2 намеренно выключен. Для его включения на 4.14 понадобится
  `CONFIG_KPM=y` + бэкпорт `set_memory.h` из 4.19 (см.
  `SukiSU-Nova/SukiSU_KernelPatch_patch` / `set_memory_to_49_and_low.patch` из
  `JackA1ltman/NonGKI_Kernel_Build_2nd`) — отдельная итерация после стабилизации
  рута.

## Этап 3: SukiSU + SUSFS v2.4.0

Что делает workflow при `stage=susfs` (то же, что `stage=sukisu`, плюс SUSFS):

1. Скачивает SukiSU-Nova @ `4bec532` (`builtin`), применяет `0007` (совместимость
   с 4.14, включая шим `strncpy_from_user_nofault` для SUSFS-ветки `sulog/event.c`)
   и `0011` (тихий лог SUSFS-exec), линкует `drivers/kernelsu`.
2. Применяет `patches/4.14/0008-oos12.1-susfs-v2.4.0.patch` — SUSFS v2.4.0 из
   `JackA1ltman/NonGKI_Kernel_Build_2nd` (`Patches/Patch/susfs_patch_to_4.14.patch`),
   перебазированный под дерево OOS 12.1 (исправлены 3 места: include-блок в
   `fs/namespace.c`; `inotify_fdinfo` в `fs/notify/fdinfo.c` — в дереве OPlus нет
   `inotify_mark_user_mask()`, маска считается как `mark->mask & IN_ALL_EVENTS`;
   метка `skip_sus_map_walk` в `fs/proc/task_mmu.c`). Патч добавляет `fs/susfs.c`,
   `include/linux/susfs.h`, `include/linux/susfs_def.h`, хуки в `fs/namei.c`,
   `fs/namespace.c`, `fs/proc/*`, `fs/readdir.c`, `fs/stat.c`, `fs/statfs.c`,
   `fs/super.c`, `kernel/sys.c`, `mm/memory.c`, `security/selinux/avc.c`,
   `block/ioprio.c`, а также скрытие KSU/SUSFS-символов в `scripts/kallsyms.c`.
   Дополнительно `0013` расширяет скрытие в `scripts/kallsyms.c`: порт SUSFS
   скрывал символы только по точному списку имён от старой версии KSU, поэтому
   в `/proc/kallsyms` оставались видны `ksu_*`/`susfs_*` SukiSU 30201 — теперь
   скрываются по префиксам `ksu_`, `__ksu_`, `susfs_`, `kernelsu`.
3. Применяет `patches/4.14/0009-oos12.1-susfs-ksu-hooks.patch` **вместо** `0002` —
   ручные хуки в редакции для `CONFIG_KSU_SUSFS`:
   - `fs/exec.c` — `ksu_handle_execveat` + `ksu_handle_post_execveat_sucompat`
     (установка su-fd после успешного exec);
   - `fs/open.c` — `ksu_handle_faccessat` (сигнатура со `struct filename **`,
     `getname_flags` + `filename_lookup`);
   - `fs/stat.c` — `ksu_handle_stat` в `vfs_statx`, `ksu_handle_vfs_fstat` в
     `vfs_statx_fd` (под `static_key_true ksu_is_init_rc_hook_enabled`);
   - `fs/namei.c` — `filename_lookup()` перестаёт быть `static`;
   - `fs/read_write.c` — `ksu_handle_sys_read` в `sys_read`;
   - `drivers/input/input.c` — `ksu_handle_input_handle_event`;
   - `kernel/reboot.c` — `ksu_handle_sys_reboot` (команды SUSFS + KSU fd);
   - `kernel/sys.c` — `ksu_handle_setresuid` в `setresuid` (umount + выдача fd
     менеджеру в SUSFS-режиме);
   - `fs/namespace.c` — настоящий `path_umount()` (`can_umount()` + `do_umount()`),
     перекрывающий weak-шим из `kernel_compat.c` (`d_path` + `set_fs` + `sys_umount`).
   `ksu_handle_devpts` в SUSFS-ветке SukiSU отсутствует, поэтому хук в
   `fs/devpts/inode.c` не ставится.
4. Конфиг: `CONFIG_KSU=y`, `CONFIG_KSU_FEATURE_ADBROOT=y`, `CONFIG_KSU_SUSFS=y`,
   `KSU_SUSFS_SUS_PATH/SUS_MOUNT/SUS_KSTAT/SPOOF_UNAME/`
   `HIDE_KSU_SUSFS_SYMBOLS/SPOOF_CMDLINE_OR_BOOTCONFIG/OPEN_REDIRECT/SUS_MAP/`
   `PRIORITY_UID_FILTER=y`, `KSU_SUSFS_ENABLE_LOG=n` (лог SUSFS выключен),
   `KPM=n`, `KSU_DEBUG=n`.

Userspace: модуль `susfs4ksu-module` v1.5.2+ (поддерживает SUSFS v2.x) или
встроенные SUSFS-инструменты SukiSU Nova Manager; бинарь `ksu_susfs` arm64.

Тесты этапа 3: `ksu_susfs show version`, `ksu_susfs show enabled_features`;
проверка `sus_path` / `sus_mount` / `sus_kstat` / `spoof_uname` / `open_redirect` /
`sus_map`; `cat /proc/mounts`, `cat /proc/kallsyms`, `uname -a`; детекторы root и
Play Integrity; стабильность, глубокий сон, производительность; отдельно —
`mnt_id reorder` (на non-GKI бывают bootloop'ы).

## CPU: попытка менять таблицу частот (OSM LUT) — не вышло

Проверено на устройстве (run25/run26): регистры OSM LUT (`FREQ_REG`/`VOLT_REG` в
`/soc/qcom,cpucc`) защищены от записи со стороны AP — запрос записывается, но
readback возвращает старые значения и на старте, и в рантайме (XPU/TZ; сам LUT
правит только secure-сторона/CPR). Поэтому разгон, undervolt и свои ступени
частот CPU невозможны; патчи 0010–0012 удалены. Доступно только штатное
управление частотами в пределах стоковой таблицы через cpufreq
(`scaling_max_freq`/`scaling_min_freq`, губернаторы, `cpu_boost`/`msm_performance`).

## Риски и нюансы

- **`MODULE_SIG_FORCE` отключён намеренно** (`CONFIG_MODULE_SIG_FORCE=n`, при этом
  `MODULE_SIG=y`, `MODULE_SIG_ALL=y`): стоковые модули OnePlus из
  `/vendor/lib/modules` (13 штук `=m`: `WIL6210`, `TSPP`, `MSM_11AD`, `LCD_CLASS_DEVICE`,
  `OPLUS_FEATURE_RT_INFO` и др.) подписаны приватным ключом OnePlus, а наши модули —
  автосгенерированным ключом сборки. С `MODULE_SIG_FORCE=y` ядро отклоняло бы
  стоковые модули (`EKEYREJECTED`). Теперь они загружаются с taint-сообщением
  `module verification failed ... tainting kernel` (это нормально), а `vermagic`
  совпадает (`4.14.180-perf+`).
- **Совместимость со стоковыми vendor-модулями H.41 (`0003-oos12.1-h41-vendor-module-compat.patch`)**:
  стоковое ядро H.41 собрано из внутреннего дерева OnePlus, поэтому:
  1. genksyms-CRC экспортируемых символов отличаются от публичного OSS-дропа H.40
     у ~70% символов (включая `module_layout`: `0xcadd18c7` против `0xa9c6dadd`);
     ABI и layout структур при этом совпадают (сверено по дизассемблированию).
     Патч делает `check_version()` терпимым к несовпадению CRC (иначе **все** `.ko`
     из `/vendor/lib/modules` отклоняются с `disagrees about version of symbol
     module_layout` → мёртвый звук/ADSP, `audioserver` timeout, watchdog
     system_server, зависания).
  2. стоковое ядро экспортирует старые имена `oppo_*` (`get_Oppo_Boot_Mode`,
     `oppo_display_register_client`, `oppo_parse_motor_info` и т.д.), а публичный
     дроп переименовал их в `oplus_*`; патч добавляет `drivers/misc/oos12_h41_compat.c`
     с обёртками и экспортом `oppo_*` (иначе `Unknown symbol` у vendor-модулей).
  3. `module_sig_check()` принимает модули с чужим ключом при `MODULE_SIG_FORCE=n`.
- **Совместимость с legacy-свойствами DT `oppo,*` (`0004-oos12.1-h41-oppo-dt-prop-compat.patch`)**:
  в стоковом DTBO H.41 свойства панели по-прежнему называются с префиксом `oppo,`
  (`oppo,mdss-dsi-vendor-name = "S6E3HC2"`, `oppo,mdss-dsi-manufacture`,
  `oppo,dsi-fod-brightness`, `oppo,dsi-dc-brightness`), а публичное дерево ищет
  только `oplus,*`. Из-за этого имя панели сбрасывалось в `PanelVendorDummy`
  (ломались ветки seed/decoupling для OP7Pro и информация `lcd` для userspace,
  из-за чего не включался 90 Гц), а таблицы яркости FOD/DC-dimming не парсились
  (`oplus,dsi-fod-brightness not found`). Патч добавляет fallback `oplus,X` →
  `oppo,X` в `dsi_parser.h` (обёртки для `of_*`, основной путь при
  `CONFIG_DSI_PARSER=n`) и в `dsi_parser.c` (`dsi_parser_search_property`), а в
  `touch.c` имена панелей из cmdline (`dsi_oplus…` / `dsi_oppo…`) сравниваются
  без префикса вендора.
- **Зависание/перезагрузка сразу после разблокировки — NULL-deref в kswapd0
  (`0006-oos12.1-ion-fix-freelist-drain-uninit-buffer.patch`)**: в
  `drivers/staging/android/ion/ion_heap.c` функция `_ion_heap_freelist_drain()`
  содержала скопированный из `ion_buffer_destroy()` блок
  `#if defined(OPLUS_FEATURE_MEMLEAK_DETECT) && defined(CONFIG_DUMP_TASKS_MEM)`
  (`if (buffer->tsk) { atomic64_sub(...); put_task_struct(...); ... }`) **до**
  присваивания `buffer = list_first_entry(...)`, т.е. обращалась к
  неинициализированному указателю. `OPLUS_FEATURE_MEMLEAK_DETECT` приходит из
  `OplusKernelEnvConfig.mk` (`-D`), поэтому clang 13 компилировал это UB в
  мусорный код: `ion_heap_shrink_scan+0x90` — это `ldxr x8, [x8]` при `x8 = 0`
  (см. `oos_flush.txt` run17: `Unable to handle kernel NULL pointer dereference`,
  `Oops: 96000006 [#1]`, `pc : ion_heap_shrink_scan+0x90/0xc4`, трейс
  `kswapd → shrink_node → shrink_slab → ion_heap_shrink_scan`, затем
  `panic_flush_device_cache` и перезагрузка). Срабатывает при первом же
  сжатии памяти после разблокировки, когда у system-heap с
  `ION_HEAP_FLAG_DEFER_FREE` непуст `free_list`. Патч удаляет этот блок (в
  `ion_buffer_destroy()` он корректен и остаётся) — поведение как в mainline.
- **Продовый конфиг**: `scripts/build.sh` повторяет `vendor/debugfs.config`
  (`DEBUG_FS=n`, `PAGE_OWNER=n`) и сверяет итоговый `.config` с конфигом стокового
  `boot.img` (`configs/oos12.1-stock-4.14.180-perf.config`). Осознанные отличия
  перечислены в `PRODUCTION_CONFIG_DELTAS` (проверка parity их игнорирует):
  `MODULE_SIG_FORCE=n`, `KSU*`/`SUSFS*`, `DEBUG_INFO=n` (быстрее сборка),
  `SOFTLOCKUP_DETECTOR=y` + `WQ_WATCHDOG=y` (стектрейсы залипаний в продовом dmesg),
  `TCP_CONG_ADVANCED=y` + `TCP_CONG_BBR=y` + `NET_SCH_FQ=y` (BBR/FQ доступны,
  по умолчанию остаётся cubic), `ION_DEFER_FREE_NO_SCHED_IDLE=y`,
  `DUMP_TASKS_MEM=n` + `KMALLOC_DEBUG=n` + `VMALLOC_DEBUG=n` (убрана отладочная
  memleak-бухгалтерия OPlus из горячих путей ION/kmalloc/vmalloc).
  **Откат run29/run30:** партия оптимизаций run29/30 (LSE-атомики, ION pool 64 МиБ,
  `ION_DEFER_FREE_NO_SCHED_IDLE`, отключение memleak-debug, `SCHED_STACK_END_CHECK`,
  `BUG_ON_DATA_CORRUPTION`, `SECURITY_DMESG_RESTRICT`, `-mtune=cortex-a76`, патчи
  0012–0016) дала на устройстве регрессию, повторяющую старый симптом (долгая
  загрузка, нет обоев/жестов, adb не поднимается, перезагрузка). Логов снять не
  удалось (adb недоступен), поэтому в run31 всё откачено к проверенному состоянию
  run28; возвращать будем малыми партиями с проверкой после каждой.
  **run32/run33 = партия A:** возвращены только инертные патчи `0012` (стабы
  `afe_dsm_*`), `0013` (скрытие kallsyms по префиксам) и `0015` (`read_u64`) — без
  изменений конфига и кодогенерации; проверено на устройстве (26 модулей,
  `max98937_dlkm` грузится, `ksu_*`/`susfs_*` в kallsyms скрыты).
  **run34 = партия B:** память (`0014`: пол ION-пула 200→64 МиБ, bootup 400→128 МиБ;
  `ION_DEFER_FREE_NO_SCHED_IDLE=y`; `DUMP_TASKS_MEM/KMALLOC_DEBUG/VMALLOC_DEBUG=n`)
  + `0017` (алиас `oppo-nfc-chipset` для DT H.41 — чинит вечный `probe -ENOMEM`
  драйвера `pn553` и crash-loop `com.android.nfc`). run34/run35 (diag) дали
  бутлуп: system_server зависает после `PMS_READY`/Wifi-сервисов, `bootanim`
  не завершается, через ~16.5 с phoenix запускает `/system/bin/reboot`.
  `0017` временно **отключён** в `build.sh` (патч оставлен в `patches/4.14/`);
  **run36** (0014 + конфиг-дельты, без 0017) дал **тот же бутлуп** → виновник
  в партии памяти, а не NFC. **run37 = только конфиг-дельты** без 0014 (0014
  отключён в `build.sh`, файл оставлен) — тоже **бутлуп** → виновник в
  конфиг-дельтах. **run38 = только `ION_DEFER_FREE_NO_SCHED_IDLE=y`**
  (memleak-debug возвращён в стоковое `=y`) — **загрузился**: виновник бутлупа —
  отключение memleak-debug (`DUMP_TASKS_MEM/KMALLOC_DEBUG/VMALLOC_DEBUG=n`).
  **run39 = база run38 + 0014 + 0017** — загрузился, NFC работает (`/dev/pn553`,
  `NQ330`, `com.android.nfc` живой, load average 0.56), `IonTotalCache` ~157 МиБ.
  **run40 = партия C:** `ARM64_LSE_ATOMICS=y` + патч `0016` (prfm в
  `arch_spin_trylock`), остальное как в run39 — загрузился, `IonTotalCache`
  ~69 МиБ, NFC работает. **run41 = партия D:** `SCHED_STACK_END_CHECK=y` +
  `BUG_ON_DATA_CORRUPTION=y` + `SECURITY_DMESG_RESTRICT=y` — загрузился,
  `dmesg_restrict=1` подтверждён. **run42 = партия E:** `KCFLAGS=-mtune=cortex-a76`
  — загрузился, серия A–E завершена (откачено только отключение memleak-debug).
  **run43 = бэкпорт stable 4.14.180→336, часть 1** (патч `0018`: seq_file,
  x_tables/ip_tables/ip6_tables, cls_u32/cls_fw/cls_route/act_api, esp6,
  ipc/sem, ptrace, rds, hidp, ip6_tunnel, sit; см. `docs/IMPROVEMENTS.md` §11).
  **run44 = бэкпорт stable, часть 2** (патч `0019`: весь Bluetooth
  `net/bluetooth/*` + `include/net/bluetooth/*` (BleedingTooth, L2CAP/HCI/SCO/
  mgmt/SMP/RFCOMM), плюс `wake_up_pollfree()` для signalfd/epoll; §11.1).
  **run45 = бэкпорт stable, часть 3** (патч `0020`: af_netlink, rtnetlink,
  sch_qfq/fq_codel, seccomp, ipc/shm, fib_frontend/fib_rules) — первая версия
  с af_packet/sctp/ipv6 не собралась, 0020 пересобран из самодостаточных
  файлов (§11.3); **run46 = пересборка с исправленным 0020** — загрузился.
  **run47 = бэкпорт stable, часть 4** (патч `0021`: AF_PACKET + его зависимости
  `net/packet/internal.h`, `diag.c`, `packet_type.af_packet_net`,
  `skb_setup_tx_timestamp`; §11.4) — загрузился.
  **run48 = бэкпорт stable, часть 5** (патч `0022`: ext4 xattr — CVE-2022-1184,
  ea_inode refcount, `EXT4_INODE_HAS_XATTR_SPACE`, `I_DATA_SEM_EA`; §11.5) —
  загрузился, проверен (ext4 xattr, NFC, память, тюнинги; §11.5/§12).
  **run49 = бэкпорт stable, часть 6** (патч `0023`: ext4 — block_validity,
  extents, mballoc, inline, ioctl, ialloc, resize, migrate, dir, file, fsync,
  fsmap, extents_status, ext4.h + rename `ext4_inode_block_valid`; §11.6) —
  загрузился, проверен (ext4, NFC, TitanTune; §11.6).
  **run50 = бэкпорт stable, часть 7** (патч `0024`: SCTP) — сборка упала на
  2 ханках, зависящих от IPv6-бэкпорта; из `0024` они убраны (15 файлов), §11.7.1;
  **run51 = пересборка с исправленным `0024`** — загрузился, проверен (dmesg 0 ошибок,
  сеть/NFC/память/TitanTune OK). **run52 = часть 8** (патч `0025`: остатки ext4 —
  `super.c`, `page-io.c`, `inode.c` write_end; §11.8) — загрузился, проверен.
  **run53 = часть 9** (патч `0026`: fs) — упала на `select.c`/`file.c`
  (`set_restart_fn`, `fput_many`/`get_file_rcu_many`), они убраны из `0026`
  (12 файлов, §11.9.1); **run54 = пересборка с исправленным `0026`** —
  загрузился, проверен. **run55 = часть 10** (патч `0027`: kernel/ipc) —
  упала на 6 файлах (`fork`, `cred`, `module`, `compat`, `smpboot`,
  `auditfilter`), они убраны (25 файлов, §11.10.1); run56 был случайно запущен
  со `stage=stock` и упал на линковке `audit_send_list` (`audit.c` тоже убран,
  24 файла, §11.10.2); **run57 = пересборка `stage=susfs` с исправленным `0027`** —
  завис на логотипе OnePlus (частичный kthread-патч без smpboot/заголовка),
  `kthread.c` убран из `0027` (23 файла, §11.10.3); **run58 = пересборка с
  исправленным `0027`** — загрузился, проверен. **run59 = часть 11** (патч
  `0028`: IPv6-группа + хвосты SCTP) — упала на 7 файлах из-за недостающих
  хелперов (skb_list_walk_safe, skb_clone_and_charge_r, udp_destruct_common,
  __icmpv6_send, inet_ehash_nolisten, ipv6_var, icmp6_hdr); добавлен патч
  `0029` с зависимостями (17 файлов, §11.12); run60 упал только на
  `inet_connection_sock.c` (забыт companion из 4.14.276-277), добавлен в
  `0029` (18 файлов, §11.12.1); run61 упал на линковке
  `sctp_transport_traverse_process` (0028 откатывал rename из 0024), секция
  socket.c пересобрана (§11.12.2); **run62 = пересборка** — загрузился,
  проверен (IPv6/сеть/NFC/память OK). **run63 = часть 13 (mega)** (патч `0030`:
  772 файла, §11.13).
- **`LOCALVERSION`**: несовпадение версии ядра со стоком ломает загрузку стоковых
  модулей (vermagic). По умолчанию форсируем `4.14.180-perf+`; сверяйте с
  `uname -a` стока.
- **OPLUS security-макросы** (`ROOTGUARD`, `EXECGUARD` и др. из
  `OplusKernelEnvConfig.mk`) при обычном `make` не включаются — ядро отличается от
  стока по части security-фич; для рута это скорее плюс, но зафиксируйте осознанно.
- **Линковка GNU ld, а не ld.lld**: `LD` в make не переопределяется, поэтому ядро
  линкуется `aarch64-linux-androidkernel-ld` (GNU ld 2.27 из prebuilt GCC 4.9) — так же,
  как в рабочей сборке snowwolf725 для OOS 12 (в баннере ядра будет
  `GNU ld (binutils-2.27...) 2.27.0.2`). `ld.lld` 13 на этом дереве падает:
  `relocation R_AARCH64_ABS32 cannot be used against symbol
  __crc_gsi_write_channel_scratch` — genksyms в 4.14 не версионирует экспорт
  `gsi_write_channel_scratch`, и LLD не принимает 32-битную релокацию на слабый
  неопределённый символ в `-shared` линковке (`CONFIG_RELOCATABLE=y`). GNU ld это
  переваривает; предупреждение modpost `version generation failed` при этом остаётся
  (как и в сборке snowwolf725) и на стоковую работу не влияет.
- **SukiSU version**: Makefile SukiSU дергает GitHub API для подсчёта коммитов
  `main`; при rate-limit версия может отличаться. Manager ставьте строго под
  версию из лога сборки.
- **Этап 2 не проверен компиляцией**: первый запуск `stage=sukisu` может выявить
  ошибки сборки SukiSU с Clang 13 на 4.14 (несовместимости API) — это ожидаемая
  итерация, лог сборки покажет точные места.

## Структура репозитория

```
.github/workflows/build-kernel.yml        # workflow сборки (stock / sukisu)
scripts/build.sh                          # загрузка, патчи, сборка, упаковка
scripts/verify-device.sh                  # read-only проверка прошитого ядра по adb
scripts/parse_ramoops_dump.py             # разбор сырого дампа ramoops (diag-сборка)
configs/oos12.1-stock-4.14.180-perf.config # конфиг стокового boot.img (эталон паритета)
patches/4.14/0000-oos12.1-build-fixes.patch                # фиксы Clang 13 (дерево ядра, все этапы)
patches/4.14/0001-oos12.1-vendor-touchpanel-build-fix.patch # фикс Clang 13 (vendor-тачскрин, все этапы)
patches/4.14/0002-oos12.1-ksu-manual-hooks.patch           # хуки KSU для OOS 12.1 (этап 2)
patches/4.14/0003-oos12.1-h41-vendor-module-compat.patch   # совместимость со стоковыми .ko H.41 (все этапы)
patches/4.14/0004-oos12.1-h41-oppo-dt-prop-compat.patch   # fallback свойств DT oppo,* → oplus,* (все этапы)
patches/4.14/0005-diag-ramoops-dump.patch                 # ТОЛЬКО diag_dump=true: снимок ramoops + kmsg/DT дамп в /data/local/tmp
patches/4.14/0006-oos12.1-ion-fix-freelist-drain-uninit-buffer.patch  # фикс NULL-deref в ion_heap_shrink_scan (kswapd0), все этапы
patches/4.14/0007-sukisu-4.14-legacy-api-compat.patch     # совместимость SukiSU-Nova с 4.14 (static_call.h, kvcalloc, access_ok), этап 2
patches/4.14/0008-oos12.1-susfs-v2.4.0.patch             # SUSFS v2.4.0 (перебазирован под OOS 12.1), этап 3
patches/4.14/0009-oos12.1-susfs-ksu-hooks.patch          # ручные хуки KSU для CONFIG_KSU_SUSFS (вместо 0002), этап 3
patches/4.14/0010-oos12.1-h41-touch-charge-detect-compat.patch # алиас charge_detect_support → charger_pump_support (vendor-тач, все этапы)
patches/4.14/0011-sukisu-quiet-susfs-exec-log.patch       # SUSFS-ветка sucompat.c: pr_info на каждый exec → pr_debug_ratelimited, этапы 2/3
patches/4.14/0012-oos12.1-afe-dsm-compat-stubs.patch       # стабы afe_dsm_* для audio_max98937.ko (все этапы)
patches/4.14/0013-oos12.1-susfs-kallsyms-prefix-hide.patch # скрытие ksu_/__ksu_/susfs_/kernelsu по префиксам в kallsyms (этап 3)
patches/4.14/0014-oos12.1-ion-reduce-pool-floor.patch     # пол ION system heap 200→64 МиБ, bootup 400→128 МиБ (все этапы)
patches/4.14/0015-oos12.1-dsi-read-u64-oppo-compat.patch  # обёртка read_u64 для oppo,-fallback (все этапы)
patches/4.14/0016-oos12.1-arm64-spin-trylock-lse-length-fix.patch # возврат prfm в LL/SC-ветку arch_spin_trylock для ARM64_LSE_ATOMICS (все этапы)
patches/4.14/0017-oos12.1-h41-oppo-nfc-chipset-compat.patch # алиас oppo-nfc-chipset в oplus_nfc (DT H.41), все этапы
patches/4.14/0018-stable-4.14.180-336-backport-part1.patch  # бэкпорт stable 4.14.180→336, часть 1 (seq_file, x_tables/ip_tables/ip6_tables, cls_u32/fw/route, act_api, esp6, ipc/sem, ptrace, rds, hidp, ip6_tunnel, sit)
patches/4.14/0019-stable-4.14.180-336-backport-part2-bluetooth-signalfd.patch # бэкпорт stable 4.14.180→336, часть 2: весь Bluetooth + wake_up_pollfree (signalfd/wait)
patches/4.14/0020-stable-4.14.180-336-backport-part3.patch # бэкпорт stable 4.14.180→336, часть 3: af_netlink, rtnetlink, sch_qfq/fq_codel, seccomp, ipc/shm, fib_frontend/fib_rules
patches/4.14/0021-stable-4.14.180-336-backport-part4-af-packet.patch # бэкпорт stable 4.14.180→336, часть 4: AF_PACKET + packet/internal.h, diag.c, packet_type.af_packet_net, skb_setup_tx_timestamp
patches/4.14/0022-stable-4.14.180-336-backport-part5-ext4-xattr.patch # бэкпорт stable 4.14.180→336, часть 5: ext4 xattr (xattr.c/xattr.h/acl.h + I_DATA_SEM_EA)
patches/4.14/0023-stable-4.14.180-336-backport-part6-ext4.patch # бэкпорт stable 4.14.180→336, часть 6: ext4 (block_validity+rename ext4_inode_block_valid, extents, mballoc, inline, ioctl, ialloc, resize, migrate, dir, file, fsync, fsmap, extents_status, ext4.h)
patches/4.14/0024-stable-4.14.180-336-backport-part7-sctp.patch # бэкпорт stable 4.14.180→336, часть 7: SCTP (15 файлов; без sctp/ipv6.c и inet6_sock_destruct — отложены до IPv6-части)
patches/4.14/0025-stable-4.14.180-336-backport-part8-ext4-leftovers.patch # бэкпорт stable 4.14.180→336, часть 8: остатки ext4 (super.c recovery/journal error paths, page-io.c bounce page, inode.c write_end)
patches/4.14/0026-stable-4.14.180-336-backport-part9-fs.patch # бэкпорт stable 4.14.180→336, часть 9: fs (aio, attr, binfmt_elf, binfmt_misc, buffer, coredump, direct-io, inode, libfs, pipe, pnode, xattr)
patches/4.14/0027-stable-4.14.180-336-backport-part10-kernel-ipc.patch # бэкпорт stable 4.14.180→336, часть 10: kernel/ipc (23 файла: audit_fsnotify/audit_watch/auditsc, kprobes, smp, sysctl, tracepoint, umh и др. + ipc/util)
patches/4.14/0028-stable-4.14.180-336-backport-part11-ipv6-sctp.patch # бэкпорт stable 4.14.180→336, часть 11: IPv6-группа (50 файлов; nf_socket_ipv6.c исключён)
patches/4.14/0029-stable-4.14.180-336-backport-part12-ipv6-deps.patch # бэкпорт stable 4.14.180→336, часть 12: зависимости IPv6 (skbuff, sock, icmpv6, udp, inet_hashtables, qmi_rmnet include)
patches/4.14/0030-stable-4.14.180-336-backport-part13-mega.patch # бэкпорт stable 4.14.180→336, часть 13 (mega): остальные mm/kernel/ipc/security/net + заголовки (772 файла, только чисто ложащиеся)
extras/99-titan-tunables.sh               # runtime-тюнинги (устарело: заменено модулем titan-tune/)
titan-tune/                               # KernelSU-модуль TitanTune: тюнинги + Rust-APK отключения троттлинга (см. titan-tune/README.md)
dist/                                     # артефакты (в .gitignore)
```

`0000-oos12.1-build-fixes.patch` и `0001-oos12.1-vendor-touchpanel-build-fix.patch`
применяются на всех этапах: стоковое дерево OOS 12.1 и vendor-драйвер тачскрина не
собираются Clang 13 из-за `-Werror=strict-prototypes` (старые объявления без `void`
в скобках):
- `kernel/sched/core.c` — `adjust_sched_assist_input_ctrl()`;
- `drivers/gpu/drm/msm/oplus/oplus_display_panel.c` — `oplus_display_panel_exit()`;
- `drivers/power/oplus/charger_ic/oplus_battery_msm8150Q.c` — `oplus_chg_set_pd_config()`,
  `oplus_chg_set_qc_config()`;
- `vendor/oplus/kernel/touchpanel/oplus_touchscreen/touchpanel_common_driver.c`
  (собирается в ядро через симлинк `drivers/input/touchscreen/oplus_touchscreen`) —
  `tp_boot_mode_normal()`.

Два файла (`oplus_display_panel.c`, `oplus_battery_msm8150Q.c`) лежат в дропе OnePlus
с CRLF; `scripts/build.sh` перед наложением патча снимает `\r` с этих двух файлов.
Vendor-фикс накладывается отдельным патчем прямо на `tree/vendor/...`, потому что
GNU patch отказывается патчить файлы через симлинк-каталог. Сборка запускается с
`make -k`, чтобы за один прогон в логе были видны все ошибки компиляции.

## TitanTune (KernelSU-модуль + приложение)

`titan-tune/` — отдельный KernelSU-модуль `TitanTune` v1.1 (id `titantune`), который:
- применяет прежние runtime-тюнинги (`dm-* read_ahead=2048`, `kswapd_threads=2`,
  `watermark_scale_factor=10`) вместо `extras/99-titan-tunables.sh`;
- автоматически устанавливает приложение `com.titan.tune` (TitanTune APK: Rust-ядро
  `titan-tuned` + минимальная Java-оболочка, один переключатель);
- по переключателю отключает троттлинг насколько это возможно из userspace:
  не-батарейные thermal-зоны (`mode=disabled`, fallback — подъём trip-точек до
  110/120 °C), `msm_thermal`, `core_ctl`, ограничения `scaling_max_freq`,
  KGSL `thermal_pwrlevel`/`max_pwrlevel`/`min_pwrlevel`, остановка
  `thermal-engine`/`vendor.thermal-engine`/`thermal_top`. **Батарея/зарядка/BCL/
  PMIC/SOC остаются по стоку**, Thermal HAL не трогается, LMH аппаратный и из AP
  не отключается (отражается в статусе);
- фоновый демон переприменяет настройки каждые 15 с (OPlus/init могут
  перезаписывать sysfs), при выключении восстанавливает исходные значения из
  бэкапа.

Сборка: `bash titan-tune/build.sh` → `titan-tune/dist/TitanTune-v1.1.zip`
(в `.gitignore`; собранный файл кладётся в `Downloads`). Подробности —
`titan-tune/README.md`.

## Источники

- OnePlusOSS kernel: <https://github.com/OnePlusOSS/android_kernel_oneplus_sm8150> (ветка `oneplus/sm8150_s_12.1_op7pro`)
- SukiSU Nova: <https://github.com/SukiSU-Nova/SukiSU-Nova> (ветка `builtin`), гайд: <https://sukisu.org/guide/how-to-integrate>
- SukiSU patches: <https://github.com/SukiSU-Nova/SukiSU_patch>
- SUSFS: <https://gitlab.com/simonpunk/susfs4ksu> (ветка `kernel-4.14` — v1.5.5)
- Порт SUSFS v2.4.0 на 4.14: <https://github.com/JackA1ltman/NonGKI_Kernel_Build_2nd>
- AnyKernel3 (OP7): <https://github.com/snowwolf725/AnyKernel3> (ветка `oneplus7`)
- Проверенная схема сборки OOS 12: <https://github.com/snowwolf725/android_kernel_oneplus_sm8150>
