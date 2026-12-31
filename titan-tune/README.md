# TitanTune v1.0 — KernelSU-модуль + приложение

Модуль для **Titan Hybrid Kernel** (OnePlus 7 Pro / guacamole, OOS 12.1, Linux 4.14).
Объединяет две вещи:

1. **Прежние runtime-тюнинги** (заменяет `extras/99-titan-tunables.sh`):
   - `read_ahead_kb = 2048` для `dm-0..dm-3` (после `sys.boot_completed`, повторно через 45 с);
   - `kswapd_threads = 2`;
   - `watermark_scale_factor = 10`.
2. **Управление троттлингом** через встроенное приложение **TitanTune** (`com.titan.tune`),
   которое модуль автоматически устанавливает при загрузке (`pm install -r`).

## Что делает переключатель «Отключить троттлинг»

Всё, что достижимо из userspace (root/sysfs); защита батареи остаётся штатной:

| Подсистема | Действие |
|---|---|
| Thermal zones | Все зоны, **кроме** батарейных/зарядных/BCL (`batt*`, `charg*`, `bcl*`, `pm8150b*`, `ibat*`, `vbat*`, `bms*`, `usb*`), переводятся в `mode=disabled`; если зона не поддерживает `disabled` — поднимаются trip-точки (passive/active/hot → 110 °C, critical → 120 °C) |
| `msm_thermal` | `parameters/enabled = N` (если модуль есть) |
| `core_ctl` | `enable = 0` для всех групп; все CPU переводятся в online |
| CPU freq | `scaling_max_freq = cpuinfo_max_freq` для всех policy (governor остаётся schedutil, частота не пинится на максимум) |
| GPU (KGSL) | `thermal_pwrlevel = 0`, `max_pwrlevel = 0`, `min_pwrlevel = num_pwrlevels - 1` |
| Userspace | Останавливаются init-сервисы, чей путь содержит `thermal` (например `thermal-engine`), оставшиеся процессы добиваются |
| **Батарея/зарядка** | **Не трогается** — battery/charger/BCL зоны и лимиты зарядки работают по стоку |
| **LMH** | Аппаратный контур (TrustZone/SoC), из AP не отключается — в статусе отображается как `hardware-managed` |

Фоновый демон `titan-tuned daemon` переприменяет настройки каждые 15 секунд (OPlus-сервисы
и `init.qcom.*` могут перезаписывать sysfs) и пишет статус в
`/data/adb/titantune/status.txt`, а также зеркалит его в
`/data/local/tmp/titantune/` и в `files/` приложения.

При выключении переключателя демон останавливается, все исходные значения
восстанавливаются из `backup.tsv` (снимок стока делается при включении), а
thermal-сервисы запускаются обратно.

## Состав

```
titan-tune/
├── Cargo.toml                  # Rust: lib (cdylib+rlib) + bin titan-tuned
├── src/
│   ├── lib.rs
│   ├── throttle.rs             # вся логика троттлинга/бэкапа/демона
│   ├── jni.rs                  # JNI-мост для APK (su -c titan-tuned on/off/sync)
│   └── bin/titan-tuned.rs      # CLI: on | off | daemon | status | sync
├── android/
│   ├── AndroidManifest.xml     # com.titan.tune, minSdk 31
│   ├── src/com/titan/tune/MainActivity.java  # минимальная оболочка UI (один Switch)
│   ├── res/…                   # иконка (генерируется make_icon.py), строки
│   └── make_icon.py
├── module/
│   ├── module.prop             # id=titantune
│   ├── service.sh              # тюнинги + автоустановка APK + запуск демона
│   └── uninstall.sh            # восстановление стока, удаление APK и состояния
├── keystore/titantune.jks      # dev-ключ подписи (pass: android), не для Play
├── pack.py                     # сборка APK и module zip (stdlib)
├── build.sh                    # полная сборка: Rust → APK → dist/TitanTune-v1.0.zip
└── dist/TitanTune-v1.0.zip     # готовый модуль для KernelSU
```

## Сборка

Требуется: Rust (`rustup target add aarch64-linux-android`), Android SDK + NDK 26,
build-tools 34, JDK 11 (пути переопределяются `ANDROID_SDK`, `ANDROID_NDK`,
`BUILD_TOOLS`, `ANDROID_JAR`, `JDK_HOME`, `CARGO_HOME`).

```bash
bash titan-tune/build.sh
```

Скрипт собирает:
- `target/aarch64-linux-android/release/titan-tuned` (aarch64 ELF, только libc/libdl);
- `build/TitanTune.apk` (Java-оболочка ~10 КБ dex + Rust `libtitan_tune.so` ~340 КБ, подпись v3);
- `dist/TitanTune-v1.0.zip` (модуль: `module.prop`, `service.sh`, `uninstall.sh`,
  `bin/titan-tuned`, `app/TitanTune.apk`).

## Установка

1. Удалите старый `/data/adb/service.d/99-titan-tunables.sh` (если был) — модуль теперь
   сам применяет тюнинги; два скрипта не конфликтуют, но дублируются.
2. В менеджере KernelSU: **Модули → Установить из хранилища → `TitanTune-v1.0.zip`** → перезагрузка.
3. После загрузки модуль сам установит приложение `TitanTune` (значок в лаунчере).
4. Откройте приложение, разрешите root в KernelSU (запрос появится при первом запуске/переключении)
   и включите переключатель «Отключить троттлинг». Статус обновляется автоматически.

## Удаление

Удалить модуль в KernelSU → перезагрузка. `uninstall.sh` вернёт сток, удалит
`com.titan.tune`, `/data/adb/titantune` и `/data/local/tmp/titantune*`.

## Примечания

- **Риски**: отключение тепловой защиты CPU/GPU/skin-зон может приводить к сильному
  нагреву и троттлингу уже со стороны батареи/зарядки (они остаются штатными) и к
  сокращению срока службы SoC. Используйте осознанно.
- **LMH** (Limits Management Hardware) — аппаратный, не отключается из userspace;
  даже с выключенными зонами он может ограничивать ток/частоты на уровне SoC.
- Приложение подписано dev-ключом (`keystore/titantune.jks`, alias `titantune`,
  пароль `android`) — обновления модуля с тем же ключом ставятся поверх без удаления.
- UI-оболочка намеренно минимальна (один `Activity` без AndroidX), вся логика — в
  Rust-библиотеке и Rust-хелпере; APK не требует интернета и разрешений.
