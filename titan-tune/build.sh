#!/usr/bin/env bash
# Build TitanTune: Rust helper + JNI lib, minimal Android app shell (APK),
# and the KernelSU module zip (dist/TitanTune-v1.0.zip).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
SDK_WIN="${ANDROID_SDK:-C:/Users/Lincoln/AppData/Local/Android/Sdk}"
NDK_WIN="${ANDROID_NDK:-$SDK_WIN/ndk/26.1.10909125}"
BT_WIN="${BUILD_TOOLS:-$SDK_WIN/build-tools/34.0.0}"
AJAR_WIN="${ANDROID_JAR:-$SDK_WIN/platforms/android-35/android.jar}"
JDK_WIN="${JDK_HOME:-C:/Tools/jdk11/jdk-11.0.33.1+1}"
CARGO_WIN="${CARGO_HOME:-C:/Users/Lincoln/.cargo}"

export CARGO_HOME="$CARGO_WIN"
export RUSTUP_HOME="${RUSTUP_HOME:-C:/Users/Lincoln/.rustup}"
export JAVA_HOME="$JDK_WIN"
export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$NDK_WIN/toolchains/llvm/prebuilt/windows-x86_64/bin/clang.exe"
export RUSTFLAGS="-C link-arg=--target=aarch64-linux-android31"

u() { cygpath -u "$1"; }
w() { cygpath -m "$1"; }

CARGO="$(u "$CARGO_WIN")/bin/cargo.exe"
JAVA="$(u "$JDK_WIN")/bin/java.exe"
JAVAC="$(u "$JDK_WIN")/bin/javac.exe"
KEYTOOL="$(u "$JDK_WIN")/bin/keytool.exe"
AAPT2="$(u "$BT_WIN")/aapt2.exe"
ZIPALIGN="$(u "$BT_WIN")/zipalign.exe"
D8JAR="$BT_WIN/lib/d8.jar"
APKSIGNER_JAR="$BT_WIN/lib/apksigner.jar"

cd "$ROOT"
echo "[1/5] icon"
python android/make_icon.py

echo "[2/5] rust build"
"$CARGO" build --release --target aarch64-linux-android

B="$ROOT/build"
rm -rf "$B"
mkdir -p "$B/gen" "$B/classes" "$B/dex" "$B/apk"

echo "[3/5] apk compile/link"
"$AAPT2" compile --dir "$(w "$ROOT/android/res")" -o "$(w "$B/res.zip")"
"$AAPT2" link -o "$(w "$B/base.apk")" \
  -I "$AJAR_WIN" \
  --manifest "$(w "$ROOT/android/AndroidManifest.xml")" \
  --java "$(w "$B/gen")" \
  "$(w "$B/res.zip")" \
  --min-sdk-version 31 --target-sdk-version 31 \
  --version-code 1 --version-name 1.0

"$JAVAC" -encoding UTF-8 -source 8 -target 8 \
  -bootclasspath "$AJAR_WIN" -classpath "$AJAR_WIN" \
  -d "$(w "$B/classes")" \
  "$(w "$B/gen/com/titan/tune/R.java")" \
  "$(w "$ROOT/android/src/com/titan/tune/MainActivity.java")"

JAR="$(u "$JDK_WIN")/bin/jar.exe"
"$JAR" cf "$(w "$B/classes.jar")" -C "$(w "$B/classes")" .
"$JAVA" -cp "$D8JAR" com.android.tools.r8.D8 --release --min-api 31 \
  --lib "$AJAR_WIN" --output "$(w "$B/dex")" "$(w "$B/classes.jar")"

KS="$ROOT/keystore/titantune.jks"
if [ ! -f "$KS" ]; then
  echo "[4/5] generating dev keystore"
  "$KEYTOOL" -genkeypair -keystore "$(w "$KS")" -alias titantune \
    -keyalg RSA -keysize 2048 -validity 10000 \
    -storepass android -keypass android \
    -dname "CN=TitanTune, O=Titan, C=RU" >/dev/null 2>&1
fi

python pack.py apk "$(w "$B/base.apk")" "$(w "$B/dex/classes.dex")" \
  "$(w "$ROOT/target/aarch64-linux-android/release/libtitan_tune.so")" \
  "$(w "$B/unsigned.apk")"
"$ZIPALIGN" -f 4 "$(w "$B/unsigned.apk")" "$(w "$B/aligned.apk")"
"$JAVA" -jar "$APKSIGNER_JAR" sign \
  --ks "$(w "$KS")" --ks-pass pass:android --key-pass pass:android \
  --ks-key-alias titantune \
  --out "$(w "$B/TitanTune.apk")" "$(w "$B/aligned.apk")"

echo "[5/5] module zip"
M="$B/module/titantune"
mkdir -p "$M/bin" "$M/app"
cp "$ROOT/module/module.prop" "$ROOT/module/service.sh" "$ROOT/module/uninstall.sh" "$M/"
cp "$ROOT/target/aarch64-linux-android/release/titan-tuned" "$M/bin/"
cp "$B/TitanTune.apk" "$M/app/"
mkdir -p "$ROOT/dist"
OUT="$ROOT/dist/TitanTune-v1.0.zip"
python pack.py module "$(w "$M")" "$(w "$OUT")"
ls -l "$OUT" "$B/TitanTune.apk" "$ROOT/target/aarch64-linux-android/release/titan-tuned"
sha256sum "$OUT" "$B/TitanTune.apk"
