#!/usr/bin/env bash
#
# Build the OnePlus 7 Pro (guacamole) kernel for stock OxygenOS 12.1 (Android 12).
#
# The script is designed to run unattended on a GitHub Actions ubuntu-22.04 runner,
# but works on any Linux host with git, make, zip, ccache and the host packages
# listed in .github/workflows/build-kernel.yml.
#
# Inputs (environment variables):
#   STAGE                  stock | sukisu | susfs            (default: stock)
#   KERNEL_SHA             OnePlusOSS commit to build        (default: pinned 180d787...)
#   LOCALVERSION_OVERRIDE  "+" -> 4.14.180-perf+, "auto" -> let setlocalversion decide,
#                          "" -> no suffix                    (default: "+")
#   WORK_DIR               scratch directory for sources     (default: ../kernel-work)
#   DIST_DIR               output directory                  (default: ../dist)
#   TOOLCHAIN_CACHE_DIR    cached toolchains                 (default: ~/.cache/op7pro-toolchains)
#   BUILD_ID               suffix for artifact names         (default: UTC timestamp)
#   JOBS                   make -j value                     (default: nproc)
#   KSU_VERSION_PIN        fixed KSU_VERSION for stages 2/3  (default: empty -> resolve
#                          from GitHub API; workflow pins 30201)
#
set -euo pipefail

log()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m[WARN] %s\033[0m\n' "$*" >&2; }
die()  { printf '\033[1;31m[ERROR] %s\033[0m\n' "$*" >&2; exit 1; }

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

STAGE="${STAGE:-stock}"
WORK_DIR="${WORK_DIR:-$ROOT_DIR/../kernel-work}"
DIST_DIR="${DIST_DIR:-$ROOT_DIR/dist}"
TOOLCHAIN_CACHE_DIR="${TOOLCHAIN_CACHE_DIR:-$HOME/.cache/op7pro-toolchains}"
BUILD_ID="${BUILD_ID:-$(date -u +%Y%m%d-%H%M%S)}"
JOBS="${JOBS:-$(nproc)}"
LOCALVERSION_OVERRIDE="${LOCALVERSION_OVERRIDE-+}"
# Toolchain: "proton" (Clang 13, default) or "aosp-clang10" (AOSP prebuilt
# Clang r377782c = 10.0.x, the same major version the stock H.41 kernel used).
TOOLCHAIN="${TOOLCHAIN:-proton}"
# Fixed KSU_VERSION (SukiSU-Nova manager must be built from the same main
# revision). The workflow pins 30201 (main commit count 4202); when empty the
# version is resolved from the GitHub API at build time.
KSU_VERSION_PIN="${KSU_VERSION_PIN:-}"
# Config: "production" applies the OnePlus production overrides and enforces
# parity with the stock config; "defconfig" keeps the raw defconfig (experiments).
CONFIG_MODE="${CONFIG_MODE:-production}"
# DIAG_DUMP=1 adds the DIAG-ONLY ramoops dump driver (patch 0005): snapshots
# the ramoops region at boot, lowers hung_task_timeout to 15 s, writes a kmsg
# snapshot every second to /data/local/tmp (plus a timer/workqueue heartbeat
# pair) and enables SOFTLOCKUP_DETECTOR + WQ_WATCHDOG to catch kernel stalls.
# Config parity is skipped. Never enable this for a normal/production kernel.
DIAG_DUMP="${DIAG_DUMP:-0}"
case "$DIAG_DUMP" in
  1|true|TRUE|yes|YES) DIAG_DUMP=1 ;;
  *)                   DIAG_DUMP=0 ;;
esac
# DIAG_LOCKDEP=1 (requires DIAG_DUMP=1) enables lockdep (PROVE_LOCKING, which
# selects LOCKDEP + DEBUG_LOCK_ALLOC + DEBUG_SPINLOCK + DEBUG_MUTEXES) and
# switches the spinlock-bug action from a watchdog bite to a panic so the
# DIAG_DUMP panic notifier captures the report. Config parity is skipped.
# DIAG-ONLY, never enable for normal builds.
DIAG_LOCKDEP="${DIAG_LOCKDEP:-0}"
case "$DIAG_LOCKDEP" in
  1|true|TRUE|yes|YES) DIAG_LOCKDEP=1 ;;
  *)                   DIAG_LOCKDEP=0 ;;
esac

# --- Pinned upstream revisions -------------------------------------------------
# OnePlusOSS/android_kernel_oneplus_sm8150, branch oneplus/sm8150_s_12.1_op7pro
# HEAD: "Synchronize code for oneplus GM1911_11_H.40" (2023-07-21), Linux 4.14.180
# OnePlusOSS kernel drop uses 64 symlinks into vendor/oplus/... (block, touch,
# fingerprint, exfat, etc.), so the kernel has to be built in a tree that mirrors
# OnePlus's Android layout:
#   <tree>/kernel/msm-4.14  <- android_kernel_oneplus_sm8150
#   <tree>/vendor           <- android_kernel_modules_and_devicetree_oneplus_sm8150
# With that layout every ../../vendor/oplus/... symlink resolves.
KERNEL_REPO="${KERNEL_REPO:-https://github.com/OnePlusOSS/android_kernel_oneplus_sm8150.git}"
KERNEL_BRANCH="${KERNEL_BRANCH:-oneplus/sm8150_s_12.1_op7pro}"
PINNED_KERNEL_SHA="180d787684d5965be5145bcfbf666ed427b4ea18"
KERNEL_SHA="${KERNEL_SHA:-$PINNED_KERNEL_SHA}"
KERNEL_DEFCONFIG="${KERNEL_DEFCONFIG:-vendor/sm8150-perf_defconfig}"
STOCK_KERNEL_RELEASE="4.14.180-perf+"

# Reference config extracted from the stock OOS 12.1 boot.img (the embedded
# IKCFG_ST/IKCFG_ED blob = /proc/config.gz of the stock kernel). Used by
# verify_config_parity() to prove our build matches the production kernel except
# for the deliberate deltas listed there.
STOCK_CONFIG_REF="${STOCK_CONFIG_REF:-$ROOT_DIR/configs/oos12.1-stock-4.14.180-perf.config}"

# OnePlusOSS vendor kernel modules + devicetree for the same OOS 12.1 release
# (branch oneplus/sm8150_s_12.1_op7pro, "Synchronize code for oneplus GM1911_11_H.33")
MODULES_REPO="https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8150.git"
MODULES_BRANCH="oneplus/sm8150_s_12.1_op7pro"
MODULES_SHA="${MODULES_SHA:-993439581252cf872cd3c184ed3eb9e0f286f4c3}"

# grm34/proton-clang, branch ZenMaxBuilder (Clang 13.0.0, built on Ubuntu 18.04)
PROTON_CLANG_REPO="https://github.com/grm34/proton-clang.git"
PROTON_CLANG_REF="ZenMaxBuilder"
PROTON_CLANG_SHA="${PROTON_CLANG_SHA:-9fb011b183fe7e69b04b873ef6533b4b077e3c5e}"

# AOSP prebuilt Clang 10 (r377782c) - the compiler family of the stock OOS 12.1
# kernel ("clang version 10.0.7 for Android NDK ... based on r377782c").
AOSP_CLANG_REPO="https://github.com/AOSP-10/prebuilts_clang_host_linux-x86_clang-r377782c.git"
AOSP_CLANG_REF="10"
AOSP_CLANG_SHA="${AOSP_CLANG_SHA:-99f23de078debb31c3cd05d843ef5e13258103e6}"

# LineageOS prebuilt GCC 4.9 (aarch64-linux-androidkernel-* wrappers + linker)
GCC_PREBUILT_REPO="https://github.com/LineageOS/android_prebuilts_gcc_linux-x86_aarch64_aarch64-linux-android-4.9.git"
GCC_PREBUILT_REF="lineage-19.1"
GCC_PREBUILT_SHA="${GCC_PREBUILT_SHA:-5e030eafe024784a73cdf47e6936ac0dbfc763dc}"

# snowwolf725/AnyKernel3, branch oneplus7 (OnePlus 7 / 7 Pro / 7T / 7T Pro, A/B)
AK3_REPO="https://github.com/snowwolf725/AnyKernel3.git"
AK3_REF="oneplus7"
AK3_SHA="${AK3_SHA:-7d3e8ee728a28c6b0b9ce21cb665613df3958f9a}"

# SukiSU-Nova (former SukiSU-Ultra), branch builtin (manual hooks for non-GKI)
SUKISU_REPO="${SUKISU_REPO:-https://github.com/SukiSU-Nova/SukiSU-Nova.git}"
SUKISU_REF="builtin"
SUKISU_SHA="${SUKISU_SHA:-4bec532dd447e2852aa8932afa768255350c103a}"

TREE_DIR="$WORK_DIR/tree"
KERNEL_SRC="$TREE_DIR/kernel/msm-4.14"
mkdir -p "$WORK_DIR" "$DIST_DIR" "$TOOLCHAIN_CACHE_DIR"

case "$STAGE" in
  stock)  STAGE_LABEL="stage1-stock" ;;
  sukisu) STAGE_LABEL="stage2-sukisu" ;;
  susfs)  STAGE_LABEL="stage3-susfs" ;;
  *)      die "Unknown STAGE='$STAGE' (expected: stock, sukisu, susfs)" ;;
esac

# --- Git helpers ---------------------------------------------------------------
# fetch_pinned <dir> <repo> <sha> [fallback_ref] [label]
fetch_pinned() {
  local dir="$1" repo="$2" sha="$3" fallback_ref="${4:-}" label="${5:-$2}"
  log "Fetching $label @ ${sha:0:12}"
  rm -rf "$dir"
  mkdir -p "$dir"
  git -C "$dir" init -q
  git -C "$dir" remote add origin "$repo"
  if git -C "$dir" fetch --depth 1 origin "$sha" 2>/dev/null; then
    git -C "$dir" checkout -q FETCH_HEAD
  elif [ -n "$fallback_ref" ] && git -C "$dir" fetch --depth 1 origin "$fallback_ref" 2>/dev/null; then
    warn "$label: fetch by SHA failed, fell back to ref '$fallback_ref'"
    git -C "$dir" checkout -q FETCH_HEAD
  else
    die "$label: cannot fetch $sha from $repo"
  fi
  local actual
  actual="$(git -C "$dir" rev-parse HEAD)"
  if [ "$actual" != "$sha" ]; then
    die "$label: expected $sha, got $actual (upstream moved or ref fallback mismatch; bump the pin deliberately)"
  fi
}

# ensure_pinned: like fetch_pinned, but reuses a cached checkout when HEAD matches.
ensure_pinned() {
  local dir="$1" repo="$2" sha="$3" fallback_ref="${4:-}" label="${5:-$2}"
  if [ -d "$dir/.git" ] && [ "$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)" = "$sha" ]; then
    log "$label already cached at ${sha:0:12}"
    return 0
  fi
  fetch_pinned "$dir" "$repo" "$sha" "$fallback_ref" "$label"
}

# --- SukiSU-Nova integration (stage 2) -----------------------------------------
# Official non-GKI path: branch "builtin" (manual hooks, no kprobes) + the
# SukiSU 4.14 manual hook patch rebased for the OOS 12.1 tree.
fetch_sukisu() {
  local dest="$KERNEL_SRC/KernelSU"
  local url="https://codeload.github.com/SukiSU-Nova/SukiSU-Nova/tar.gz/${SUKISU_SHA}"
  log "Fetching SukiSU-Nova @ ${SUKISU_SHA:0:12} (tarball, no .git)"
  rm -rf "$dest"
  mkdir -p "$dest"
  curl -fsSL --retry 3 --retry-delay 5 "$url" | tar -xz -C "$dest" --strip-components=1
  [ -f "$dest/kernel/Kconfig" ] || die "SukiSU-Nova tarball is incomplete (kernel/Kconfig missing)"
}

apply_sukisu() {
  fetch_sukisu

  # SukiSU-Nova builtin @4bec532d assumes a few APIs that do not exist in
  # Linux 4.14: <linux/static_call.h> (included but unused), kvcalloc()
  # (4.18+) and the 2-argument access_ok() (5.0+). Same fixes as upstream
  # PR SukiSU-Nova/SukiSU-Nova#1081 ("kernel: support legacy 4.14 builtin
  # APIs"), validated by its author against this exact pinned commit.
  log "Applying SukiSU-Nova 4.14 legacy API compatibility patch (0007)"
  if ! patch -p1 --fuzz=0 --forward --batch -d "$KERNEL_SRC/KernelSU" \
      < "$ROOT_DIR/patches/4.14/0007-sukisu-4.14-legacy-api-compat.patch"; then
    die "SukiSU-Nova 4.14 legacy API compatibility patch failed"
  fi

  # SukiSU's SUSFS branch logs "susfs: mark no sucompat checks ..." with plain
  # pr_info() on every init-spawned exec (tombstoned, vdc, apexd, ...), flooding
  # dmesg during boot. Make it pr_debug_ratelimited (no-op without dynamic debug).
  log "Applying SukiSU SUSFS exec log quieting patch (0011)"
  if ! patch -p1 --fuzz=0 --forward --batch -d "$KERNEL_SRC/KernelSU" \
      < "$ROOT_DIR/patches/4.14/0011-sukisu-quiet-susfs-exec-log.patch"; then
    die "SukiSU SUSFS exec log quieting patch failed"
  fi

  log "Linking SukiSU into drivers/kernelsu"
  rm -rf "$KERNEL_SRC/drivers/kernelsu"
  ln -sfn ../KernelSU/kernel "$KERNEL_SRC/drivers/kernelsu"
  grep -q 'kernelsu' "$KERNEL_SRC/drivers/Makefile" || \
    printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> "$KERNEL_SRC/drivers/Makefile"
  grep -q 'drivers/kernelsu/Kconfig' "$KERNEL_SRC/drivers/Kconfig" || \
    sed -i '/^endmenu/i source "drivers/kernelsu/Kconfig"' "$KERNEL_SRC/drivers/Kconfig"

  if [ "$STAGE" = "susfs" ]; then
    # Stage 3: SUSFS v2.4.0 core (0008, rebased for the OOS 12.1 tree: the
    # upstream 4.14 patch from JackA1ltman/NonGKI_Kernel_Build_2nd did not
    # apply to 3 places: fs/namespace.c includes, fs/notify/fdinfo.c
    # inotify_fdinfo (OOS format without inotify_mark_user_mask) and
    # fs/proc/task_mmu.c show_smap label) + SUSFS-mode KSU manual hooks (0009).
    # Patch 0002 is NOT applied in this mode: under CONFIG_KSU_SUSFS SukiSU
    # expects struct filename based faccessat/stat hooks, the setresuid hook,
    # the sys_read hook and post-execveat su-fd hook, and has no
    # ksu_handle_devpts.
    log "Applying OOS 12.1 SUSFS v2.4.0 patch (0008)"
    if ! ( cd "$KERNEL_SRC" && patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0008-oos12.1-susfs-v2.4.0.patch" ); then
      die "SUSFS v2.4.0 patch failed on $KERNEL_SHA"
    fi
    # The SUSFS 4.14 port hides KSU/SUSFS symbols from kallsyms by exact name
    # match against a list built for an older KernelSU; SukiSU 30201 exports
    # additional ksu_*/susfs_* symbols that stay visible in /proc/kallsyms.
    # Extend the hide to the ksu_/__ksu_/susfs_/kernelsu prefixes.
    log "Applying SUSFS kallsyms prefix-hide patch (0013)"
    if ! ( cd "$KERNEL_SRC" && patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0013-oos12.1-susfs-kallsyms-prefix-hide.patch" ); then
      die "SUSFS kallsyms prefix-hide patch failed on $KERNEL_SHA"
    fi
    log "Applying OOS 12.1 SUSFS-mode KSU manual hooks patch (0009)"
    if ! ( cd "$KERNEL_SRC" && patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0009-oos12.1-susfs-ksu-hooks.patch" ); then
      die "SUSFS-mode KSU manual hooks patch failed on $KERNEL_SHA"
    fi
  else
    log "Applying OOS 12.1 KSU manual hook patch"
    ( cd "$KERNEL_SRC" && patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0002-oos12.1-ksu-manual-hooks.patch" )
  fi
}

# SukiSU computes KSU_VERSION as 30000 + commits(main) - 4001, and the manager
# APK has to be built from the same main revision. Resolve it explicitly so a
# rate-limited GitHub API call inside the SukiSU Makefile cannot silently
# downgrade the kernel to the 13000 fallback (and mismatch the manager).
KSU_VERSION=""
resolve_ksu_version() {
  local api="https://api.github.com/repos/SukiSU-Nova/SukiSU-Nova/commits?sha=main&per_page=1"
  local headers last_page
  headers="$(curl -fsS --retry 3 --retry-delay 3 -D - -o /dev/null \
    -H 'Accept: application/vnd.github+json' -H 'User-Agent: op7pro-kernel-builder' \
    "$api" 2>/dev/null || true)"
  last_page="$(printf '%s\n' "$headers" | tr -d '\r' | grep -i '^link:' | \
    sed -n 's/.*[?&]page=\([0-9]*\)>; rel="last".*/\1/p' | head -n 1)"
  if [ -z "$last_page" ]; then
    return 1
  fi
  KSU_VERSION=$((30000 + last_page - 4001))
  log "SukiSU main commits: $last_page -> KSU_VERSION=$KSU_VERSION"
  return 0
}

# --- Kernel patches / config (all stages + stages 2 and 3) ---------------------
# Clang 13 enforces -Werror=strict-prototypes (Kbuild Makefile line 1006), which
# the stock OOS 12.1 tree violates in several places. Applied for every stage.
apply_build_fixes() {
  local strict=1
  if [ "$KERNEL_SHA" != "$PINNED_KERNEL_SHA" ]; then
    strict=0
  fi
  log "Applying OOS 12.1 Clang 13 build fixes (kernel tree)"
  (
    cd "$KERNEL_SRC"
    # These two OOS files are stored with CRLF line endings; normalize them so
    # the LF-only patch applies with --fuzz=0.
    for f in drivers/gpu/drm/msm/oplus/oplus_display_panel.c \
             drivers/power/oplus/charger_ic/oplus_battery_msm8150Q.c; do
      [ -f "$f" ] && sed -i 's/\r$//' "$f"
    done
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0000-oos12.1-build-fixes.patch"; then
      if [ "$strict" = 1 ]; then
        die "Kernel build-fix patch failed on $KERNEL_SHA"
      fi
      warn "Kernel build-fix patch did not apply cleanly on $KERNEL_SHA (older tree, continuing)"
    fi
  )
  # Stock OOS 12.1 H.41 vendor modules (/vendor/lib/modules) were built against
  # OnePlus' internal kernel tree: their genksyms CRCs differ from the public OSS
  # source for ~70% of exported symbols (ABI and struct layouts are identical),
  # and they import the legacy "oppo_*" names that the public tree renamed to
  # "oplus_*". Without this patch every vendor module is rejected with
  # "disagrees about version of symbol module_layout" / "Unknown symbol",
  # which leaves audio/ADSP dead (audioserver timeouts, system_server watchdog).
  log "Applying OOS 12.1 (H.41) stock vendor module compatibility patch"
  (
    cd "$KERNEL_SRC"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0003-oos12.1-h41-vendor-module-compat.patch"; then
      if [ "$strict" = 1 ]; then
        die "H.41 vendor module compatibility patch failed on $KERNEL_SHA"
      fi
      warn "H.41 vendor module compatibility patch did not apply cleanly on $KERNEL_SHA (continuing)"
    fi
  )
  # Stock OOS 12.1 (H.41) DTBO still uses the legacy "oppo," prefix for the
  # panel properties (oppo,mdss-dsi-vendor-name = S6E3HC2,
  # oppo,dsi-fod-brightness, oppo,dsi-dc-brightness, ...), while the public
  # kernel tree only looks up "oplus,". Without this patch the panel vendor
  # name falls back to "PanelVendorDummy" (breaking OP7Pro seed/decoupling
  # paths and the lcd info exposed to userspace) and the FOD/DC-dimming
  # brightness tables are never parsed.
  log "Applying OOS 12.1 (H.41) legacy oppo, DT property compatibility patch"
  (
    cd "$KERNEL_SRC"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0004-oos12.1-h41-oppo-dt-prop-compat.patch"; then
      if [ "$strict" = 1 ]; then
        die "H.41 oppo DT property compatibility patch failed on $KERNEL_SHA"
      fi
      warn "H.41 oppo DT property compatibility patch did not apply cleanly on $KERNEL_SHA (continuing)"
    fi
  )
  # _ion_heap_freelist_drain() contains an OPLUS_FEATURE_MEMLEAK_DETECT block
  # that dereferences "buffer" before it is assigned (copy-paste from
  # ion_buffer_destroy()). With -DOPLUS_FEATURE_MEMLEAK_DETECT (set by
  # OplusKernelEnvConfig.mk) clang compiles the uninitialized pointer use into
  # garbage: ion_heap_shrink_scan()+0x90 does ldxr x8,[x8] with x8=0 whenever
  # kswapd shrinks the ion system heap and its deferred free list is non-empty
  # -> NULL pointer Oops in kswapd0 -> panic_flush -> reboot right after unlock.
  # The block is valid only in ion_buffer_destroy() (ion.c), so drop it here.
  log "Applying ion freelist drain uninitialized buffer fix (kswapd NULL deref)"
  (
    cd "$KERNEL_SRC"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0006-oos12.1-ion-fix-freelist-drain-uninit-buffer.patch"; then
      if [ "$strict" = 1 ]; then
        die "ion freelist drain fix failed on $KERNEL_SHA"
      fi
      warn "ion freelist drain fix did not apply cleanly on $KERNEL_SHA (continuing)"
    fi
  )
  # H.41 audio_max98937.ko imports 8 afe_dsm_* helpers that stock audio_q6.ko
  # does not export, so modprobe fails with "Unknown symbol afe_dsm_*". The
  # OP7Pro uses tfa9894, so export no-op stubs to let the module load cleanly.
  log "Applying H.41 afe_dsm_* compatibility stubs patch (0012)"
  (
    cd "$KERNEL_SRC"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0012-oos12.1-afe-dsm-compat-stubs.patch"; then
      if [ "$strict" = 1 ]; then
        die "afe_dsm compatibility stubs patch failed on $KERNEL_SHA"
      fi
      warn "afe_dsm compatibility stubs patch did not apply cleanly on $KERNEL_SHA (continuing)"
    fi
  )
  # Patch 0004 wrapped get_property/read_bool/read_u32/u32_array/string in the
  # dsi_parser utils for the legacy "oppo," DT prefix, but left read_u64 as the
  # raw of_property_read_u64. Add the same fallback for symmetry (no current
  # caller uses read_u64 with an oplus,* property).
  log "Applying dsi_parser read_u64 oppo fallback patch (0015)"
  (
    cd "$KERNEL_SRC"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0015-oos12.1-dsi-read-u64-oppo-compat.patch"; then
      if [ "$strict" = 1 ]; then
        die "dsi read_u64 oppo fallback patch failed on $KERNEL_SHA"
      fi
      warn "dsi read_u64 oppo fallback patch did not apply cleanly on $KERNEL_SHA (continuing)"
    fi
  )
  # With CONFIG_ARM64_LSE_ATOMICS=y the LL/SC fallback in arch_spin_trylock()
  # must have the same instruction count as the LSE alternative; the OPlus
  # tree dropped the "prfm pstl1strm, %2" line, so Clang 13 fails to assemble
  # the alternative ("attempt to move .org backwards"). Restore the prefetch.
  log "Applying arm64 spin_trylock LSE alternative length fix (0016)"
  (
    cd "$KERNEL_SRC"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0016-oos12.1-arm64-spin-trylock-lse-length-fix.patch"; then
      if [ "$strict" = 1 ]; then
        die "arm64 spin_trylock LSE length fix failed on $KERNEL_SHA"
      fi
      warn "arm64 spin_trylock LSE length fix did not apply cleanly on $KERNEL_SHA (continuing)"
    fi
  )
  # ION system heap pins at least 200 MB in its page pools and pre-fills up to
  # 800 MB at boot (MIN_ION_POOL_PAGES / MIN_ION_POOL_PAGES_BOOTUP). Lower the
  # floor to 64 MB and the bootup target to 128 MB per pool phase to give the
  # ~200 MB back to apps/page cache; camera latency is checked on device.
  # run38 showed the bootloop was caused by the memleak-debug-off config deltas
  # (DUMP_TASKS_MEM/KMALLOC_DEBUG/VMALLOC_DEBUG=n), not by 0014; 0014 is
  # re-enabled here for run39.
  log "Applying ION pool floor reduction patch (0014: 200->64 MB floor, 400->128 MB bootup)"
  (
    cd "$KERNEL_SRC"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0014-oos12.1-ion-reduce-pool-floor.patch"; then
      if [ "$strict" = 1 ]; then
        die "ION pool floor reduction patch failed on $KERNEL_SHA"
      fi
      warn "ION pool floor reduction patch did not apply cleanly on $KERNEL_SHA (continuing)"
    fi
  )
  # The OOS 12.1 (H.41) DTB describes the NFC chipset node as
  # "oppo-nfc-chipset" (node nfc_chipset, properties chipset-18821 = "NQ330"),
  # while this H.40 source drop matches only "oplus-nfc-chipset". Without the
  # alias oplus_nfc never probes, is_support_chip() returns false, pn553 probe
  # fails with -ENOMEM (no /dev/pn553) and com.android.nfc crash-loops because
  # android.hardware.nfc@1.2::INfc/default is never registered. run36 (no 0017)
  # bootlooped the same way as run34/35, so 0017 was not the bootloop cause;
  # re-enabled for run39.
  log "Applying H.41 oppo-nfc-chipset DT compat patch (0017)"
  (
    cd "$KERNEL_SRC"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0017-oos12.1-h41-oppo-nfc-chipset-compat.patch"; then
      if [ "$strict" = 1 ]; then
        die "H.41 oppo-nfc-chipset compat patch failed on $KERNEL_SHA"
      fi
      warn "H.41 oppo-nfc-chipset compat patch did not apply cleanly on $KERNEL_SHA (continuing)"
    fi
  )
  # Backport part 1 from stable 4.14.180 -> 4.14.336 (files not modified by
  # OPlus, so the upstream fixes apply verbatim with --fuzz=0):
  #   fs/seq_file.c            CVE-2021-33909 (seq_buf_alloc size overflow)
  #   net/netfilter/x_tables.c + ip_tables.c + ip6_tables.c
  #                            CVE-2021-22555 (xt_compat heap OOB write),
  #                            xt mutex locking, smp_mb in xt_replace_table,
  #                            ip6t fragoff init
  #   net/sched/cls_u32.c      CVE-2022-29581 (u32 UAF) + indev/res fixes
  #   net/ipv6/esp6.c          CVE-2022-27666 (esp6_output_head heap overflow)
  #   net/sched/cls_fw.c, cls_route.c, act_api.c  classifier / TC_ACT_REPEAT fixes
  #   ipc/sem.c, kernel/ptrace.c, net/rds/recv.c, net/bluetooth/hidp/core.c,
  #   net/ipv6/ip6_tunnel.c, net/ipv6/sit.c  assorted stable fixes
  log "Applying stable 4.14.180->336 backport part 1 (0018)"
  (
    cd "$KERNEL_SRC"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0018-stable-4.14.180-336-backport-part1.patch"; then
      if [ "$strict" = 1 ]; then
        die "stable backport part 1 patch failed on $KERNEL_SHA"
      fi
      warn "stable backport part 1 patch did not apply cleanly on $KERNEL_SHA (continuing)"
    fi
  )
  # Backport part 2 from stable 4.14.180 -> 4.14.336:
  #   whole Bluetooth subsystem (all files under net/bluetooth/ and
  #   include/net/bluetooth/ that changed, all pristine vs v4.14.180;
  #   hidp/core.c already covered by part 1): BleedingTooth (CVE-2020-12351/
  #   12352), L2CAP/SCO/HCI fixes, hci_sock, mgmt, SMP, RFCOMM, 6lowpan...
  #   fs/signalfd.c + kernel/sched/wait.c + include/linux/wait.h:
  #   wake_up_pollfree() (signalfd/epoll use-after-free fix).
  log "Applying stable 4.14.180->336 backport part 2 (0019: bluetooth + signalfd)"
  (
    cd "$KERNEL_SRC"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0019-stable-4.14.180-336-backport-part2-bluetooth-signalfd.patch"; then
      if [ "$strict" = 1 ]; then
        die "stable backport part 2 patch failed on $KERNEL_SHA"
      fi
      warn "stable backport part 2 patch did not apply cleanly on $KERNEL_SHA (continuing)"
    fi
  )
  # Backport part 3 from stable 4.14.180 -> 4.14.336 (self-contained files):
  #   net/netlink/af_netlink.c, net/core/rtnetlink.c + include/net/rtnetlink.h
  #   net/sched/sch_qfq.c, net/sched/sch_fq_codel.c
  #   kernel/seccomp.c (SECCOMP_MODE_DEAD / KILL_PROCESS handling)
  #   ipc/shm.c + include/linux/shm.h (shm_clist_rm race fix)
  #   net/ipv4/fib_frontend.c, net/core/fib_rules.c
  # af_packet.c, sctp/* and ipv6_sockglue.c need extra cross-file backports
  # (net/packet/internal.h + skbuff helpers, more sctp files, ip6_dst_lookup_flow
  # callers) and are deferred to a later part.
  log "Applying stable 4.14.180->336 backport part 3 (0020: netlink/rtnetlink/sched/seccomp/shm/fib)"
  (
    cd "$KERNEL_SRC"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0020-stable-4.14.180-336-backport-part3.patch"; then
      if [ "$strict" = 1 ]; then
        die "stable backport part 3 patch failed on $KERNEL_SHA"
      fi
      warn "stable backport part 3 patch did not apply cleanly on $KERNEL_SHA (continuing)"
    fi
  )
  # Backport part 4 from stable 4.14.180 -> 4.14.336 (AF_PACKET + its deps):
  #   net/packet/af_packet.c (49 hunks; 4.14.258 bitmap_free hunk already in
  #     the OPlus tree, skipped) + net/packet/internal.h (packet_sock_flag*,
  #     PACKET_SOCK_*, atomic_long_t mapped) + net/packet/diag.c
  #   include/linux/netdevice.h: struct packet_type.af_packet_net (4.14.264)
  #   include/net/sock.h: skb_setup_tx_timestamp()/_sock_tx_timestamp (4.14.275)
  log "Applying stable 4.14.180->336 backport part 4 (0021: af_packet + deps)"
  (
    cd "$KERNEL_SRC"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0021-stable-4.14.180-336-backport-part4-af-packet.patch"; then
      if [ "$strict" = 1 ]; then
        die "stable backport part 4 patch failed on $KERNEL_SHA"
      fi
      warn "stable backport part 4 patch did not apply cleanly on $KERNEL_SHA (continuing)"
    fi
  )
  # Backport part 5 from stable 4.14.180 -> 4.14.336 (ext4 xattr group):
  #   fs/ext4/xattr.c (CVE-2022-1184 xattr UAF, ea_inode refcounting,
  #     EXT4_INODE_HAS_XATTR_SPACE checks), fs/ext4/xattr.h, fs/ext4/acl.h,
  #   and the I_DATA_SEM_EA enum entry in fs/ext4/ext4.h (OPlus ext4.h keeps
  #   its own changes; only this hunk is applied, context matches).
  log "Applying stable 4.14.180->336 backport part 5 (0022: ext4 xattr)"
  (
    cd "$KERNEL_SRC"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0022-stable-4.14.180-336-backport-part5-ext4-xattr.patch"; then
      if [ "$strict" = 1 ]; then
        die "stable backport part 5 patch failed on $KERNEL_SHA"
      fi
      warn "stable backport part 5 patch did not apply cleanly on $KERNEL_SHA (continuing)"
    fi
  )
  # Backport part 6 from stable 4.14.180 -> 4.14.336 (ext4, self-contained set):
  #   block_validity.c (+ ext4_inode_block_valid() rename in ext4.h and the two
  #     remaining callers in inode.c; also updates callers in extents.c,
  #     indirect.c, mballoc.c), dir.c, ext4_extents.h (EXT_MAX_EXTENT/INDEX
  #     zero eh_max guard), extents.c, extents_status.c, file.c, fsmap.c,
  #     fsync.c, ialloc.c, inline.c, ioctl.c, mballoc.c, migrate.c, resize.c;
  #   ext4.h: ext4_update_dx_flag fix, ext4_inode_block_valid prototype, 1U shift.
  # The remaining hunks for inode.c/namei.c/super.c/page-io.c that did not apply
  # with --fuzz=0 (OPlus-modified context) are deferred to a later part.
  log "Applying stable 4.14.180->336 backport part 6 (0023: ext4)"
  (
    cd "$KERNEL_SRC"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0023-stable-4.14.180-336-backport-part6-ext4.patch"; then
      if [ "$strict" = 1 ]; then
        die "stable backport part 6 patch failed on $KERNEL_SHA"
      fi
      warn "stable backport part 6 patch did not apply cleanly on $KERNEL_SHA (continuing)"
    fi
  )
  # Backport part 7 from stable 4.14.180 -> 4.14.336 (SCTP):
  #   include/net/sctp/{constants,sctp,structs}.h + net/sctp/{associola,auth,
  #   bind_addr,endpointola,input,protocol,sctp_diag,sm_make_chunk,
  #   sm_sideeffect,sm_statefuns,socket,transport}.c
  # Skipped: 4.14.239-240 (bool from_addr_param) and 4.14.247-248 (asconf
  # length check) are already in the OPlus H.40 tree; sctp/ipv6.c
  # ip6_dst_lookup_flow 4-arg hunks and socket.c inet6_sock_destruct hunk need
  # the IPv6 group backport (part 8+) and are deferred.
  log "Applying stable 4.14.180->336 backport part 7 (0024: sctp)"
  (
    cd "$KERNEL_SRC"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0024-stable-4.14.180-336-backport-part7-sctp.patch"; then
      if [ "$strict" = 1 ]; then
        die "stable backport part 7 patch failed on $KERNEL_SHA"
      fi
      warn "stable backport part 7 patch did not apply cleanly on $KERNEL_SHA (continuing)"
    fi
  )
  # Backport part 8: remaining ext4 fixes from stable 4.14.180 -> 4.14.336
  #   fs/ext4/super.c (journal error/recovery path returning errors, WARN_ON
  #     instead of BUG_ON, commit_super checks; forward declarations fixed to
  #     match the new int return types),
  #   fs/ext4/page-io.c (pass pagecache and bounce page separately to
  #     io_submit_add_bh / wbc_account_io),
  #   fs/ext4/inode.c (ext4_write_end inline-data check).
  # Deferred: fs/ext4/namei.c (7 hunks need manual merge against OPlus code)
  # and inode.c I_DIRTY_INODE hunk (needs fs-writeback/fs.h 4.14.217-218).
  log "Applying stable 4.14.180->336 backport part 8 (0025: ext4 leftovers)"
  (
    cd "$KERNEL_SRC"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0025-stable-4.14.180-336-backport-part8-ext4-leftovers.patch"; then
      if [ "$strict" = 1 ]; then
        die "stable backport part 8 patch failed on $KERNEL_SHA"
      fi
      warn "stable backport part 8 patch did not apply cleanly on $KERNEL_SHA (continuing)"
    fi
  )
  # Backport part 9: core fs fixes from stable 4.14.180 -> 4.14.336
  #   fs/aio.c, attr.c, binfmt_elf.c, binfmt_misc.c, buffer.c, coredump.c,
  #   direct-io.c, inode.c, libfs.c, pipe.c, pnode.c, xattr.c
  # Excluded because SUSFS patches 0008/0009 touch the same files:
  #   fs/exec.c, namei.c, readdir.c, stat.c, statfs.c, super.c
  # Excluded because hunks did not apply with --fuzz=0 or need helpers from
  # other stable patches not yet backported:
  #   fs/block_dev.c (4.14.185-186), fs/eventpoll.c (4.14.200-201),
  #   fs/file_table.c (4.14.256-257), fs/file.c (needs fput_many/
  #   get_file_rcu_many from file_table/fs.h), fs/select.c (needs
  #   set_restart_fn from restart_block/thread_info stable changes)
  log "Applying stable 4.14.180->336 backport part 9 (0026: fs)"
  (
    cd "$KERNEL_SRC"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0026-stable-4.14.180-336-backport-part9-fs.patch"; then
      if [ "$strict" = 1 ]; then
        die "stable backport part 9 patch failed on $KERNEL_SHA"
      fi
      warn "stable backport part 9 patch did not apply cleanly on $KERNEL_SHA (continuing)"
    fi
  )
  # Backport part 10: core kernel/ipc fixes from stable 4.14.180 -> 4.14.336
  #   ipc/util.c + kernel/{acct,async,audit_fsnotify,audit_watch,
  #   auditsc,extable,kexec_core,kexec_file,kprobes,padata,
  #   pid_namespace,profile,reboot,relay,smp,sys,sysctl,tracepoint,tsacct,
  #   umh,up,watchdog_hld}.c (23 files).
  # kthread.c is excluded: its stable change (4.14.219-220) moves
  # KTHREAD_IS_PER_CPU out of kthread_create_on_cpu() and relies on
  # kthread_set_per_cpu() in smpboot.c + include/linux/kthread.h; OPlus
  # kthread.c is already modified, so keep OPlus kthread.c/smpboot.c pair as is.
  # audit.c is excluded: its stable change renames audit_send_list() to
  # audit_send_list_thread() and updates auditfilter.c; auditfilter.c was
  # dropped, so unpatched auditfilter.c needs the old audit_send_list().
  # Excluded after run55 compile errors (need helpers from other stable parts):
  #   auditfilter.c (audit_send_list_thread decl), compat.c (user_access_begin
  #   3-arg), cred.c (atomic_long_t), fork.c (hugetlb_count_init/oom_adj_mutex/
  #   MMF_MULTIPROCESS), module.c (mod_license/symsearch + 0003), smpboot.c
  #   (kthread_set_per_cpu decl); plus elfcore.c (deleted upstream) and
  #   cpu/cpu_pm/exit/futex/panic/signal/workqueue (hunks failed).
  log "Applying stable 4.14.180->336 backport part 10 (0027: kernel+ipc)"
  (
    cd "$KERNEL_SRC"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0027-stable-4.14.180-336-backport-part10-kernel-ipc.patch"; then
      if [ "$strict" = 1 ]; then
        die "stable backport part 10 patch failed on $KERNEL_SHA"
      fi
      warn "stable backport part 10 patch did not apply cleanly on $KERNEL_SHA (continuing)"
    fi
  )
  # Backport part 11: IPv6 group + SCTP IPv6/destructor leftovers from stable
  # 4.14.180 -> 4.14.336: include/{linux,net}/ipv6.h, include/net/addrconf.h,
  # net/ipv6/* (incl. ipv6_sockglue, af_inet6 inet6_sock_destruct, anycast,
  # route, tcp_ipv6, udp, raw, ...), net/dccp/ipv6.c, net/l2tp/l2tp_ip6.c,
  # net/sctp/ipv6.c + net/sctp/socket.c destructor hunks.
  # Built incrementally on top of 0018-0027 (esp6/ip6_tunnel/ip6_tables/sit
  # had no new changes; socket.c applies after 0024).
  log "Applying stable 4.14.180->336 backport part 11 (0028: ipv6 + sctp leftovers)"
  (
    cd "$KERNEL_SRC"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0028-stable-4.14.180-336-backport-part11-ipv6-sctp.patch"; then
      if [ "$strict" = 1 ]; then
        die "stable backport part 11 patch failed on $KERNEL_SHA"
      fi
      warn "stable backport part 11 patch did not apply cleanly on $KERNEL_SHA (continuing)"
    fi
  )
  # Backport part 12: dependency closure for IPv6/SCTP (part 11):
  #   include/linux/skbuff.h + net/core/skbuff.c (skb_list_walk_safe,
  #     skb_mark_not_on_list), include/net/sock.h (skb_clone_and_charge_r),
  #   include/linux/icmpv6.h + include/net/icmp.h + net/ipv4/icmp.c
  #     (__icmpv6_send / ip6_icmp_send_t), include/net/udp.h + udplite.h +
  #     net/ipv4/udp.c + udplite.c + net/dccp/{dccp.h,proto.c} (udp_destruct_common),
  #   include/net/inet_hashtables.h + net/ipv4/inet_hashtables.c + tcp_ipv4.c +
  #     net/dccp/ipv4.c (inet_ehash_nolisten 3-arg), drivers/soc/qcom/qmi_rmnet.c
  #     (explicit <linux/icmpv6.h> include).
  log "Applying stable 4.14.180->336 backport part 12 (0029: ipv6 deps)"
  (
    cd "$KERNEL_SRC"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0029-stable-4.14.180-336-backport-part12-ipv6-deps.patch"; then
      if [ "$strict" = 1 ]; then
        die "stable backport part 12 patch failed on $KERNEL_SHA"
      fi
      warn "stable backport part 12 patch did not apply cleanly on $KERNEL_SHA (continuing)"
    fi
  )
  # Backport part 13 (mega): all remaining stable 4.14.180 -> 4.14.336 changes
  # for mm/, kernel/, ipc/, security/, net/ (except ipv6/bluetooth/sctp/packet
  # already done) and include/{linux,net,uapi/linux} headers: 772 files
  # (523 .c + 249 headers), only files whose all sections applied cleanly with
  # --fuzz=0; SUSFS-touched files (0008/0009) and files already covered by
  # 0000-0029 are excluded.
  log "Applying stable 4.14.180->336 backport part 13 (0030: mega remaining mm/kernel/net/security + headers)"
  (
    cd "$KERNEL_SRC"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0030-stable-4.14.180-336-backport-part13-mega.patch"; then
      if [ "$strict" = 1 ]; then
        die "stable backport part 13 patch failed on $KERNEL_SHA"
      fi
      warn "stable backport part 13 patch did not apply cleanly on $KERNEL_SHA (continuing)"
    fi
  )
  # GNU patch refuses to patch through the kernel symlink
  # drivers/input/touchscreen/oplus_touchscreen -> vendor/..., so the vendor
  # touchpanel fixes are applied to the real vendor path instead.
  log "Applying OOS 12.1 Clang 13 build fix (vendor touchpanel)"
  (
    cd "$TREE_DIR"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0001-oos12.1-vendor-touchpanel-build-fix.patch"; then
      if [ "$strict" = 1 ]; then
        die "Vendor touchpanel build-fix patch failed"
      fi
      warn "Vendor touchpanel build-fix patch did not apply cleanly (continuing)"
    fi
  )
  # H.41 DTBO variant "sec-s6sy761@48" (recovery_dtbo entries 10-14) uses
  # "charge_detect_support" instead of "charger_pump_support" to enable the
  # /proc/touchpanel/charge_detect node. Accept both names; the live guacamole
  # overlay (Samsung_18821@48) uses the old name, so this is a no-op there.
  log "Applying OOS 12.1 (H.41) touch charge_detect_support DT compat patch (0010)"
  (
    cd "$TREE_DIR"
    if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0010-oos12.1-h41-touch-charge-detect-compat.patch"; then
      if [ "$strict" = 1 ]; then
        die "H.41 touch charge_detect_support compat patch failed"
      fi
      warn "H.41 touch charge_detect_support compat patch did not apply cleanly (continuing)"
    fi
  )
}

apply_stage_patches() {
  apply_build_fixes
  if [ "$DIAG_DUMP" = "1" ]; then
    warn "DIAG_DUMP=1: applying DIAG-ONLY ramoops dump driver (0005) — NOT for normal use"
    log "Applying DIAG-ONLY ramoops dump patch"
    (
      cd "$KERNEL_SRC"
      if ! patch -p1 --fuzz=0 --forward --batch < "$ROOT_DIR/patches/4.14/0005-diag-ramoops-dump.patch"; then
        die "DIAG ramoops dump patch failed on $KERNEL_SHA"
      fi
    )
  fi
  case "$STAGE" in
    stock)
      ;;
    sukisu)
      apply_sukisu
      ;;
    susfs)
      apply_sukisu
      ;;
  esac
}

# OnePlus user builds merge arch/arm64/configs/vendor/debugfs.config on top of
# the defconfig (CONFIG_PAGE_OWNER=n, CONFIG_DEBUG_FS=n). The raw defconfig has
# PAGE_OWNER=y and DEBUG_FS=y, which pulls in PAGE_EXTENSION, STACKDEPOT
# (stack_hash_order_shift=12), MSM_IDLE_STATS, QTI_RPM_STATS_LOG,
# QMP_DEBUGFS_CLIENT, REGMAP_ALLOW_WRITE_DEBUGFS, BLK_DEBUG_FS, BT_DEBUGFS and
# WIL6210_DEBUGFS. page_owner + stackdepot store a stack trace for every page
# allocation: the first stage-1 build (without the fragment) booted very slowly,
# lagged, system_server crashed ("Android System: internal error"), there was no
# wallpaper and the phone rebooted. Reproduce the production config instead.
#
# Kconfig "select" does not clear already-enabled symbols when the selecting
# option is turned off, so MSM_IDLE_STATS (selected by MSM_PM while DEBUG_FS=y)
# and PAGE_EXTENSION (selected by PAGE_OWNER) have to be disabled explicitly;
# their sub-options (MSM_IDLE_STATS_*, MSM_SUSPEND_STATS_FIRST_BUCKET) then drop
# on olddefconfig.
#
# IPA_UT (defconfig=y, absent in stock) and TOUCHPANEL_NT_PEN_SUPPORT (new in
# the H.40 source drop, absent in stock) are switched off for stock parity.
apply_production_config() {
  log "Applying OnePlus production config (vendor/debugfs.config: PAGE_OWNER=n, DEBUG_FS=n) + stock parity + intentional deltas"
  (
    cd "$KERNEL_SRC"
    scripts/config --file out/.config \
      -d PAGE_OWNER \
      -d PAGE_EXTENSION \
      -d DEBUG_FS \
      -d MSM_IDLE_STATS \
      -d IPA_UT \
      -d TOUCHPANEL_NT_PEN_SUPPORT \
      -d DEBUG_INFO \
      -e SOFTLOCKUP_DETECTOR -e WQ_WATCHDOG \
      -e TCP_CONG_ADVANCED -e TCP_CONG_CUBIC \
      -d TCP_CONG_BIC -d TCP_CONG_WESTWOOD -d TCP_CONG_HTCP \
      -e TCP_CONG_BBR -e NET_SCH_FQ \
      -e ION_DEFER_FREE_NO_SCHED_IDLE \
      -e ARM64_LSE_ATOMICS \
      -e SCHED_STACK_END_CHECK -e BUG_ON_DATA_CORRUPTION \
      -e SECURITY_DMESG_RESTRICT
  )
}

# Intentional deltas from the stock reference config (matched as symbol-name
# prefixes in verify_config_parity). Keep this list in sync with
# apply_production_config() and apply_stage_config():
#   MODULE_SIG_FORCE     off so OnePlus-signed stock vendor modules load
#   KSU*/KPM*/SUSFS*     stages 2/3 (SukiSU, SUSFS, KPM off, SUSFS log off)
#   DEBUG_INFO           off: no DWARF, faster CI builds; FRAME_POINTER stays
#   SOFTLOCKUP_DETECTOR  soft lockup stack traces in production dmesg
#   LOCKUP_DETECTOR / BOOTPARAM_SOFTLOCKUP_PANIC_VALUE  selected by SOFTLOCKUP
#   WQ_WATCHDOG          workqueue stall traces in production dmesg
#   TCP_CONG_ADVANCED / TCP_CONG_BBR / NET_SCH_FQ  BBR + FQ available, cubic default
#   DEFAULT_CUBIC        written by the DEFAULT_TCP_CONG choice once TCP_CONG_ADVANCED=y
#   ION_DEFER_FREE_NO_SCHED_IDLE  ion deferred-free thread not forced to SCHED_IDLE
#   (run37 bootlooped with ION_DEFER_FREE + memleak-debug off; run38 kept only
#    ION_DEFER_FREE and booted -> the memleak-debug-off trio
#    DUMP_TASKS_MEM/KMALLOC_DEBUG/VMALLOC_DEBUG=n is the bootloop culprit and
#    stays at the stock =y; do not re-disable it)
#   ARM64_LSE_ATOMICS    use ARMv8.1 LSE atomics on Kryo 485 (A76/A55); needs 0016
#   SCHED_STACK_END_CHECK  stack overrun check on schedule()
#   BUG_ON_DATA_CORRUPTION  list corruption -> BUG (DEBUG_LIST already on)
#   SECURITY_DMESG_RESTRICT  unprivileged kernel log read requires CAP_SYSLOG
#   (KCFLAGS=-mtune=cortex-a76 is not a Kconfig delta: codegen tuning for the
#    Kryo 485 big cores / Cortex-A76, scheduling only, no new ISA features)
PRODUCTION_CONFIG_DELTAS=(
  MODULE_SIG_FORCE
  KSU
  KPM
  SUSFS
  DEBUG_INFO
  SOFTLOCKUP_DETECTOR
  LOCKUP_DETECTOR
  BOOTPARAM_SOFTLOCKUP_PANIC_VALUE
  WQ_WATCHDOG
  TCP_CONG_ADVANCED
  TCP_CONG_BBR
  NET_SCH_FQ
  DEFAULT_CUBIC
  ION_DEFER_FREE_NO_SCHED_IDLE
  ARM64_LSE_ATOMICS
  SCHED_STACK_END_CHECK
  BUG_ON_DATA_CORRUPTION
  SECURITY_DMESG_RESTRICT
)

# Compare the effective configuration (only enabled options, CONFIG_X=y/m/...)
# against the stock reference, ignoring the intentional deltas listed in
# PRODUCTION_CONFIG_DELTAS (MODULE_SIG_FORCE, KSU*/SUSFS*, DEBUG_INFO,
# SOFTLOCKUP_DETECTOR, WQ_WATCHDOG, TCP_CONG_BBR/FQ).
# The reference was captured from an OOS 12.1 build that still used the OPPO_*
# Kconfig prefix; the H.40 source renamed those symbols to OPLUS_*, so OPPO_ is
# mapped onto OPLUS_ before comparing.
verify_config_parity() {
  if [ ! -f "$STOCK_CONFIG_REF" ]; then
    warn "Stock reference config not found: $STOCK_CONFIG_REF (skipping parity check)"
    return 0
  fi
  local ours="$KERNEL_SRC/out/.config" tmp allow_re
  tmp="$(mktemp -d)"
  allow_re="^CONFIG_($(IFS='|'; echo "${PRODUCTION_CONFIG_DELTAS[*]}"))[A-Za-z0-9_]*="
  grep -E '^CONFIG_[A-Za-z0-9_]+=' "$STOCK_CONFIG_REF" \
    | sed -e 's/^CONFIG_OPPO_/CONFIG_OPLUS_/' -e 's/[[:space:]]*$//' \
    | grep -vE "$allow_re" \
    | sort -u > "$tmp/ref"
  grep -E '^CONFIG_[A-Za-z0-9_]+=' "$ours" \
    | sed -e 's/[[:space:]]*$//' \
    | grep -vE "$allow_re" \
    | sort -u > "$tmp/ours"
  if diff -u --label stock-reference --label our-config "$tmp/ref" "$tmp/ours" > "$tmp/diff"; then
    log "Config parity with stock OOS 12.1: OK ($(wc -l < "$tmp/ours" | tr -d ' ') enabled options; intentional deltas: ${PRODUCTION_CONFIG_DELTAS[*]})"
  else
    warn "Kernel config differs from stock OOS 12.1 (outside the intentional delta list):"
    sed -n '1,160p' "$tmp/diff" >&2
    rm -rf "$tmp"
    die "Config is not in parity with stock OOS 12.1 (see diff above)"
  fi
  rm -rf "$tmp"
}

apply_stage_config() {
  if [ "$CONFIG_MODE" = "production" ]; then
    apply_production_config
  else
    log "CONFIG_MODE=$CONFIG_MODE: keeping raw $KERNEL_DEFCONFIG (production overrides skipped)"
  fi
  case "$STAGE" in
    stock)
      ;;
    sukisu)
      # SukiSU builtin Kconfig: KSU is bool (default y), KSU_SUSFS defaults to y
      # and must be forced off for stage 2, KPM defaults to n.
      log "Enabling SukiSU config: CONFIG_KSU=y, CONFIG_KSU_FEATURE_ADBROOT=y, CONFIG_KSU_SUSFS=n, CONFIG_KPM=n, CONFIG_KSU_DEBUG=n"
      ( cd "$KERNEL_SRC" && scripts/config --file out/.config \
          -e KSU -e KSU_FEATURE_ADBROOT -d KSU_DEBUG -d KPM -d KSU_SUSFS )
      ;;
    susfs)
      # Stage 3: SukiSU + SUSFS v2.4.0. Enable the SUSFS sub-features that
      # SukiSU's Kconfig defaults to y (spelled out explicitly so a Kconfig
      # default change cannot silently drop them).
      log "Enabling SukiSU+SUSFS config: CONFIG_KSU=y, CONFIG_KSU_FEATURE_ADBROOT=y, CONFIG_KSU_SUSFS=y (all sub-features except ENABLE_LOG), KPM=n, KSU_DEBUG=n"
      ( cd "$KERNEL_SRC" && scripts/config --file out/.config \
          -e KSU -e KSU_FEATURE_ADBROOT -d KSU_DEBUG -d KPM \
          -e KSU_SUSFS \
          -e KSU_SUSFS_SUS_PATH -e KSU_SUSFS_SUS_MOUNT -e KSU_SUSFS_SUS_KSTAT \
          -e KSU_SUSFS_SPOOF_UNAME -d KSU_SUSFS_ENABLE_LOG \
          -e KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS -e KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG \
          -e KSU_SUSFS_OPEN_REDIRECT -e KSU_SUSFS_SUS_MAP \
          -e KSU_SUSFS_PRIORITY_UID_FILTER )
      ;;
    *)
      die "No config fragment defined for stage '$STAGE' yet"
      ;;
  esac

  if [ "$DIAG_LOCKDEP" = "1" ]; then
    if [ "$DIAG_DUMP" != "1" ]; then
      die "DIAG_LOCKDEP=1 requires DIAG_DUMP=1"
    fi
    warn "DIAG_LOCKDEP=1: enabling lockdep (PROVE_LOCKING + spinlock-bug panic) — DIAG ONLY"
    ( cd "$KERNEL_SRC" && scripts/config --file out/.config \
        -e PROVE_LOCKING \
        -d DEBUG_SPINLOCK_BITE_ON_BUG -e DEBUG_SPINLOCK_PANIC_ON_BUG )
  fi

  if [ "$DIAG_DUMP" = "1" ]; then
    warn "DIAG_DUMP=1: enabling SOFTLOCKUP_DETECTOR + WQ_WATCHDOG — DIAG ONLY"
    ( cd "$KERNEL_SRC" && scripts/config --file out/.config \
        -e SOFTLOCKUP_DETECTOR -e WQ_WATCHDOG )
  fi

  # Stock OOS 12.1 modules in /vendor/lib/modules are signed with OnePlus's
  # private key, while CONFIG_MODULE_SIG_ALL signs our own modules with a fresh
  # key generated at build time. With MODULE_SIG_FORCE=y (stock defconfig) the
  # stock modules are rejected with EKEYREJECTED, so disable FORCE: they load
  # and only taint the kernel ("module verification failed").
  log "Disabling CONFIG_MODULE_SIG_FORCE so OnePlus-signed stock vendor modules can load"
  ( cd "$KERNEL_SRC" && scripts/config --file out/.config -d MODULE_SIG_FORCE )

  ( cd "$KERNEL_SRC" && make "$@" olddefconfig )
  if [ "$CONFIG_MODE" = "production" ] && [ "$DIAG_DUMP" != "1" ] && [ "$DIAG_LOCKDEP" != "1" ]; then
    verify_config_parity
  else
    warn "Config parity check skipped (CONFIG_MODE=$CONFIG_MODE, DIAG_DUMP=$DIAG_DUMP, DIAG_LOCKDEP=$DIAG_LOCKDEP)"
  fi
}

# --- Build ---------------------------------------------------------------------
fetch_modules() {
  local url="https://codeload.github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8150/tar.gz/${MODULES_SHA}"
  log "Fetching OnePlusOSS vendor modules/devicetree @ ${MODULES_SHA:0:12} (tarball)"
  rm -rf "$TREE_DIR/vendor"
  mkdir -p "$TREE_DIR"
  curl -fsSL --retry 3 --retry-delay 5 "$url" | tar -xz -C "$TREE_DIR" --strip-components=1
  [ -d "$TREE_DIR/vendor/oplus/kernel" ] || die "Modules tarball is incomplete ($TREE_DIR/vendor/oplus/kernel missing)"
}

fetch_kernel() {
  fetch_pinned "$KERNEL_SRC" "$KERNEL_REPO" "$KERNEL_SHA" "$KERNEL_BRANCH" "OnePlusOSS kernel"
  fetch_modules
  # The kernel tree links 64 paths into ../../vendor/oplus/...; make sure the
  # layout is right before spending time on the build.
  [ -f "$KERNEL_SRC/block/oplus_foreground_io_opt/Kconfig" ] || \
    die "Vendor symlinks do not resolve: expected $TREE_DIR/vendor/oplus/... next to $TREE_DIR/kernel/msm-4.14"
}

clang_bin_dir() {
  case "$TOOLCHAIN" in
    proton)        echo "$TOOLCHAIN_CACHE_DIR/clang/bin" ;;
    aosp-clang10)  echo "$TOOLCHAIN_CACHE_DIR/clang10/bin" ;;
    *)             die "Unknown TOOLCHAIN='$TOOLCHAIN' (expected: proton, aosp-clang10)" ;;
  esac
}

setup_toolchains() {
  case "$TOOLCHAIN" in
    proton)
      ensure_pinned "$TOOLCHAIN_CACHE_DIR/clang" "$PROTON_CLANG_REPO" "$PROTON_CLANG_SHA" "$PROTON_CLANG_REF" "proton-clang"
      ;;
    aosp-clang10)
      ensure_pinned "$TOOLCHAIN_CACHE_DIR/clang10" "$AOSP_CLANG_REPO" "$AOSP_CLANG_SHA" "$AOSP_CLANG_REF" "AOSP clang 10"
      ;;
    *)
      die "Unknown TOOLCHAIN='$TOOLCHAIN' (expected: proton, aosp-clang10)"
      ;;
  esac
  ensure_pinned "$TOOLCHAIN_CACHE_DIR/aarch64" "$GCC_PREBUILT_REPO" "$GCC_PREBUILT_SHA" "$GCC_PREBUILT_REF" "LineageOS gcc-4.9 prebuilt"
}

build_kernel() {
  local kernel_cc
  if command -v ccache >/dev/null 2>&1; then
    kernel_cc="ccache clang"
    export CCACHE_DIR="${CCACHE_DIR:-$HOME/.cache/ccache}"
    export CCACHE_COMPILERCHECK="${CCACHE_COMPILERCHECK:-%compiler% -dumpmachine; %compiler% -dumpversion}"
    export CCACHE_NOHASHDIR="${CCACHE_NOHASHDIR:-true}"
    export CCACHE_MAXSIZE="${CCACHE_MAXSIZE:-2G}"
    export CCACHE_SLOPPINESS="${CCACHE_SLOPPINESS:-time_macros}"
  else
    kernel_cc="clang"
    warn "ccache not found, building without compiler cache"
  fi

  export ARCH=arm64
  export SUBARCH=arm64
  export BRAND_SHOW_FLAG=oneplus
  export TARGET_PRODUCT=msmnile
  # OnePlus kernel Makefile maps this to -DCONFIG_OPLUS_USER_BUILD for user
  # builds and -DCONFIG_OPLUS_DEBUG_BUILD otherwise. Without it the kernel is a
  # debug build (e.g. msm-poweroff picks SCM_DLOAD_FULLDUMP instead of
  # SCM_DLOAD_MINIDUMP on panic).
  export TARGET_BUILD_VARIANT="${TARGET_BUILD_VARIANT:-user}"
  export PATH="$(clang_bin_dir):$TOOLCHAIN_CACHE_DIR/aarch64/bin:$PATH"

  # The OOS 12 tree is built with the Clang toolchain + Android GCC 4.9 binutils,
  # same recipe as the proven OP7 OOS 12 builds. LD is intentionally NOT
  # overridden: the kernel Makefile uses $(CROSS_COMPILE)ld = GNU ld 2.27 from
  # the GCC 4.9 prebuilt. ld.lld 13 rejects the R_AARCH64_ABS32 relocation in
  # ___kcrctab+gsi_write_channel_scratch (genksyms on 4.14 does not version that
  # export, leaving __crc_gsi_write_channel_scratch as a weak undefined symbol),
  # while GNU ld links it fine (same linker as snowwolf725's working OOS 12 build).
  local make_args=(
    ARCH=arm64
    SUBARCH=arm64
    CLANG_TRIPLE=aarch64-linux-gnu-
    CROSS_COMPILE=aarch64-linux-androidkernel-
    CROSS_COMPILE_ARM32=arm-linux-gnueabi-
    LLVM=1
    LLVM_IAS=1
    KCFLAGS="-mtune=cortex-a76"
    O=out
    CC="$kernel_cc"
  )
  if [ "$LOCALVERSION_OVERRIDE" != "auto" ]; then
    make_args+=(LOCALVERSION="$LOCALVERSION_OVERRIDE")
  fi
  if [ "$STAGE" != "stock" ]; then
    if [ -n "$KSU_VERSION_PIN" ]; then
      KSU_VERSION="$KSU_VERSION_PIN"
      log "Using pinned KSU_VERSION=$KSU_VERSION (KSU_VERSION_PIN)"
      make_args+=(KSU_VERSION="$KSU_VERSION")
    elif resolve_ksu_version; then
      make_args+=(KSU_VERSION="$KSU_VERSION")
    else
      warn "Could not resolve SukiSU main commit count (GitHub API); KSU_VERSION falls back to the Makefile default and may not match the manager APK"
    fi
  fi

  log "Toolchain check"
  command -v clang >/dev/null 2>&1 || die "clang not found in PATH"
  clang --version | sed -n '1,2p'
  command -v aarch64-linux-androidkernel-gcc >/dev/null 2>&1 || die "aarch64-linux-androidkernel-gcc not found in PATH"

  cd "$KERNEL_SRC"
  apply_stage_patches

  log "Configuring: $KERNEL_DEFCONFIG (LOCALVERSION_OVERRIDE='$LOCALVERSION_OVERRIDE')"
  make "${make_args[@]}" "$KERNEL_DEFCONFIG"
  apply_stage_config "${make_args[@]}"

  # -k keeps compiling after an error so a single CI run surfaces every failure.
  log "Building kernel with -j$JOBS"
  make "${make_args[@]}" -k -j"$JOBS"
}

# --- Verification / packaging --------------------------------------------------
KERNEL_RELEASE=""

verify_build() {
  local image="$KERNEL_SRC/out/arch/arm64/boot/Image"
  [ -s "$image" ] || die "Kernel image not found: $image"
  [ -f "$KERNEL_SRC/out/include/config/kernel.release" ] || die "kernel.release not found"

  KERNEL_RELEASE="$(cat "$KERNEL_SRC/out/include/config/kernel.release")"
  local banner
  banner="$(strings -a "$image" | grep -m1 '^Linux version ' || true)"

  log "Kernel release : $KERNEL_RELEASE"
  log "Kernel banner  : ${banner:-<not found>}"
  log "Image size     : $(du -h "$image" | cut -f1)"

  case "$banner" in
    "Linux version ${KERNEL_RELEASE} "*) ;;
    *) die "Kernel banner does not match kernel.release '$KERNEL_RELEASE'" ;;
  esac

  if [ "$STAGE" = "stock" ] && [ "$KERNEL_RELEASE" != "$STOCK_KERNEL_RELEASE" ]; then
    warn "Kernel release '$KERNEL_RELEASE' differs from stock OOS 12.1 '$STOCK_KERNEL_RELEASE'."
    warn "Vendor modules (if any are loaded on the device) use vermagic from the stock release; check dmesg after flashing."
  fi

  log "Selected .config options"
  grep -E '^(CONFIG_LOCALVERSION|CONFIG_LOCALVERSION_AUTO|CONFIG_THREAD_INFO_IN_TASK|CONFIG_KALLSYMS|CONFIG_KALLSYMS_ALL|CONFIG_KPROBES|CONFIG_SECURITY_SELINUX|CONFIG_EXT4_FS|CONFIG_MODULE_SIG|CONFIG_MODULE_SIG_FORCE|CONFIG_MODVERSIONS|CONFIG_DEBUG_FS|CONFIG_PAGE_OWNER|CONFIG_KSU|CONFIG_KPM|CONFIG_KSU_SUSFS|CONFIG_KSU_DEBUG)(=| )|^# CONFIG_(LOCALVERSION_AUTO|KPROBES|MODULE_SIG_FORCE|DEBUG_FS|PAGE_OWNER|KSU|KPM|KSU_SUSFS) is not set' \
    "$KERNEL_SRC/out/.config" | sort || true
}

package_artifacts() {
  local image="$KERNEL_SRC/out/arch/arm64/boot/Image"
  local version_safe="${KERNEL_RELEASE//+/}"
  local diag_suffix=""
  if [ "$DIAG_DUMP" = "1" ]; then diag_suffix="-diag"; fi
  if [ "$DIAG_LOCKDEP" = "1" ]; then diag_suffix="${diag_suffix}-lockdep"; fi
  local zip_name="OP7Pro-OOS12.1-${STAGE_LABEL}${diag_suffix}-${version_safe}-${BUILD_ID}.zip"
  local zip_path="$DIST_DIR/$zip_name"

  log "Packaging AnyKernel3 zip: $zip_name"
  ensure_pinned "$TOOLCHAIN_CACHE_DIR/AnyKernel3" "$AK3_REPO" "$AK3_SHA" "$AK3_REF" "AnyKernel3"
  local ak3_dir="$WORK_DIR/AnyKernel3-build"
  rm -rf "$ak3_dir"
  cp -a "$TOOLCHAIN_CACHE_DIR/AnyKernel3" "$ak3_dir"
  cp "$image" "$ak3_dir/Image"
  sed -i "s|^kernel.string=.*|kernel.string=OnePlus 7 Pro OOS 12.1 kernel (${STAGE_LABEL}, ${KERNEL_RELEASE})|" \
    "$ak3_dir/anykernel.sh"
  rm -rf "$ak3_dir/.git" "$ak3_dir/.github"
  rm -f "$zip_path"
  ( cd "$ak3_dir" && zip -r9 -q "$zip_path" . )

  cp "$image" "$DIST_DIR/Image"
  cp "$KERNEL_SRC/out/.config" "$DIST_DIR/config-${STAGE}.config"
  cp "$KERNEL_SRC/out/include/config/kernel.release" "$DIST_DIR/kernel.release"

  cat > "$DIST_DIR/build-info.txt" <<EOF
stage=${STAGE}
stage_label=${STAGE_LABEL}
build_id=${BUILD_ID}
kernel_repo=${KERNEL_REPO}
kernel_branch=${KERNEL_BRANCH}
kernel_sha=${KERNEL_SHA}
modules_sha=${MODULES_SHA}
defconfig=${KERNEL_DEFCONFIG}
kernel_release=${KERNEL_RELEASE}
localversion_override=${LOCALVERSION_OVERRIDE}
config_mode=${CONFIG_MODE}
diag_dump=${DIAG_DUMP}
diag_lockdep=${DIAG_LOCKDEP}
production_config=$([ "$CONFIG_MODE" = production ] && echo "vendor/debugfs.config (DEBUG_FS=n, PAGE_OWNER=n), IPA_UT=n, TOUCHPANEL_NT_PEN_SUPPORT=n, DEBUG_INFO=n, SOFTLOCKUP_DETECTOR=y, WQ_WATCHDOG=y, TCP_CONG_BBR=y, NET_SCH_FQ=y, ION_DEFER_FREE_NO_SCHED_IDLE=y, ARM64_LSE_ATOMICS=y, SCHED_STACK_END_CHECK=y, BUG_ON_DATA_CORRUPTION=y, SECURITY_DMESG_RESTRICT=y; KCFLAGS=-mtune=cortex-a76" || echo "none (raw defconfig)")
config_deltas=$([ "$CONFIG_MODE" = production ] && echo "${PRODUCTION_CONFIG_DELTAS[*]}" || echo "none")
module_sig_force=n
target_build_variant=${TARGET_BUILD_VARIANT:-user} (CONFIG_OPLUS_USER_BUILD)
toolchain=${TOOLCHAIN}
stock_config_ref=$(basename "$STOCK_CONFIG_REF")
proton_clang_sha=${PROTON_CLANG_SHA}
aosp_clang_sha=${AOSP_CLANG_SHA}
gcc_prebuilt_sha=${GCC_PREBUILT_SHA}
anykernel3_sha=${AK3_SHA}
zip=${zip_name}
EOF
  if [ "$STAGE" != "stock" ]; then
    cat >> "$DIST_DIR/build-info.txt" <<EOF
sukisu_sha=${SUKISU_SHA}
sukisu_version=${KSU_VERSION:-unknown}
EOF
  fi
  if [ "$STAGE" = "susfs" ]; then
    cat >> "$DIST_DIR/build-info.txt" <<EOF
susfs_version=v2.4.0 (patches 0008+0009)
EOF
  fi

  cat > "$DIST_DIR/release-notes.md" <<EOF
## OnePlus 7 Pro (guacamole) — OxygenOS 12.1 kernel

**Stage:** \`${STAGE_LABEL}\`
**Kernel:** \`${KERNEL_RELEASE}\` (Linux 4.14.180, stock OnePlusOSS source)
**Source:** OnePlusOSS/android_kernel_oneplus_sm8150 @ \`${KERNEL_SHA}\` (branch \`${KERNEL_BRANCH}\`)
**Vendor modules:** OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8150 @ \`${MODULES_SHA}\` (branch \`${MODULES_BRANCH}\`)
**Defconfig:** \`${KERNEL_DEFCONFIG}\` + production overrides (\`vendor/debugfs.config\`: \`DEBUG_FS=n\`, \`PAGE_OWNER=n\`; \`IPA_UT=n\`, \`TOUCHPANEL_NT_PEN_SUPPORT=n\`; \`MODULE_SIG_FORCE=n\`; \`TARGET_BUILD_VARIANT=user\` → \`CONFIG_OPLUS_USER_BUILD\`)
**Config parity:** checked against \`configs/oos12.1-stock-4.14.180-perf.config\` (stock boot.img config)
**Toolchain:** $([ "$TOOLCHAIN" = proton ] && echo "proton-clang \`${PROTON_CLANG_SHA:0:12}\` (Clang 13)" || echo "AOSP prebuilt clang \`${AOSP_CLANG_SHA:0:12}\` (Clang 10 / r377782c)") + Android GCC 4.9 \`${GCC_PREBUILT_SHA:0:12}\`
**AnyKernel3:** snowwolf725/AnyKernel3 @ \`${AK3_SHA:0:12}\` (branch \`${AK3_REF}\`)

### Artifact
- \`${zip_name}\` — flash in TWRP (Install → select zip) or with a KernelSU/Franco-style kernel flasher.
- \`SHA256SUMS\` — verify before flashing.
- \`build-info.txt\`, \`config-${STAGE}.config\`, \`kernel.release\` — build metadata.

### Before flashing
- Take a backup of the current boot image (both slots) so you can roll back.
- The device is A/B: AnyKernel3 flashes the active slot's \`boot\` partition only; ramdisk and DTBs are kept.

### After flashing (verification checklist)
1. \`uname -a\` → expect \`4.14.180-perf+\` (matches stock OOS 12.1).
2. \`dmesg | grep -iE 'module|verif|sign' | head\` → stock vendor modules may print \`module verification failed ... tainting kernel\` (expected, MODULE_SIG_FORCE is off); there must be no \`Loading of unsigned module is rejected\`, \`disagrees about version\` or \`Unknown symbol\` errors.
3. Check Wi-Fi, calls/SIM, sound, cameras, fingerprint, vibration, display, deep sleep.
4. \`zcat /proc/config.gz | diff -u - config-${STAGE}.config\` → config parity with the build.
5. \`zcat /proc/config.gz | grep -E 'DEBUG_FS|PAGE_OWNER|MSM_IDLE_STATS'\` → all not set, like stock.
EOF

  ( cd "$DIST_DIR" && sha256sum "$zip_name" Image "config-${STAGE}.config" build-info.txt > SHA256SUMS )
  echo "OP7Pro-OOS12.1-${STAGE_LABEL}-${version_safe}-${BUILD_ID}" > "$DIST_DIR/artifact-name.txt"

  log "Artifacts in $DIST_DIR"
  ls -lh "$DIST_DIR"
  cat "$DIST_DIR/SHA256SUMS"
}

main() {
  log "Stage: $STAGE ($STAGE_LABEL) | build id: $BUILD_ID | jobs: $JOBS"
  setup_toolchains
  fetch_kernel
  build_kernel
  verify_build
  package_artifacts
  log "Done"
}

main "$@"
