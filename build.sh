#!/usr/bin/env bash
# Bouwt de System Monitor APK lokaal (Linux/macOS/WSL).
# Installeert zo nodig automatisch Gradle en de Android SDK in ./.build-tools
# Gebruik: ./build.sh            -> debug APK
#          ./build.sh release    -> release APK (niet ondertekend)
set -euo pipefail

cd "$(dirname "$0")"
ROOT="$PWD"
TOOLS="$ROOT/.build-tools"
GRADLE_VERSION=8.9
CMDLINE_TOOLS_VERSION=11076708
MODE="${1:-debug}"
mkdir -p "$TOOLS"

need() { command -v "$1" >/dev/null 2>&1 || { echo "Fout: '$1' ontbreekt. $2"; exit 1; }; }
need curl "Installeer curl."
need unzip "Installeer unzip (bijv. sudo apt install unzip)."

# --- JDK 17 ---
java_major() { java -version 2>&1 | sed -n '1s/.*"\([0-9]*\).*/\1/p'; }
if [ -n "${JAVA_HOME:-}" ] && [ -x "$JAVA_HOME/bin/java" ]; then
    export PATH="$JAVA_HOME/bin:$PATH"
fi
if ! command -v java >/dev/null 2>&1 || [ "$(java_major)" -lt 17 ] || [ "$(java_major)" -gt 21 ]; then
    for c in /usr/lib/jvm/java-17-openjdk* /usr/lib/jvm/java-21-openjdk* /Library/Java/JavaVirtualMachines/*17*/Contents/Home; do
        [ -x "$c/bin/java" ] && export JAVA_HOME="$c" PATH="$c/bin:$PATH" && break
    done
fi
if ! command -v java >/dev/null 2>&1 || [ "$(java_major)" -lt 17 ] || [ "$(java_major)" -gt 21 ]; then
    echo "Fout: JDK 17 (of 21) is nodig. Installeer bijv.: sudo apt install openjdk-17-jdk"
    exit 1
fi
echo "==> Java $(java_major)"

# --- OS-detectie ---
case "$(uname -s)" in
    Darwin) OS=mac ;;
    *) OS=linux ;;
esac

# --- Android SDK ---
export ANDROID_HOME="${ANDROID_HOME:-$TOOLS/android-sdk}"
SDKMANAGER="$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager"
if [ ! -x "$SDKMANAGER" ]; then
    echo "==> Android command-line tools downloaden"
    curl -fL -o "$TOOLS/cmdline-tools.zip" \
        "https://dl.google.com/android/repository/commandlinetools-${OS}-${CMDLINE_TOOLS_VERSION}_latest.zip"
    rm -rf "$TOOLS/cmdline-tmp"
    unzip -q "$TOOLS/cmdline-tools.zip" -d "$TOOLS/cmdline-tmp"
    mkdir -p "$ANDROID_HOME/cmdline-tools"
    rm -rf "$ANDROID_HOME/cmdline-tools/latest"
    mv "$TOOLS/cmdline-tmp/cmdline-tools" "$ANDROID_HOME/cmdline-tools/latest"
    rm -rf "$TOOLS/cmdline-tmp" "$TOOLS/cmdline-tools.zip"
fi
if [ ! -d "$ANDROID_HOME/platforms/android-34" ] || [ ! -d "$ANDROID_HOME/build-tools/34.0.0" ]; then
    echo "==> SDK-onderdelen installeren (licenties worden geaccepteerd)"
    yes | "$SDKMANAGER" --licenses >/dev/null || true
    "$SDKMANAGER" "platform-tools" "platforms;android-34" "build-tools;34.0.0"
fi
echo "sdk.dir=$ANDROID_HOME" > "$ROOT/local.properties"

# --- Gradle ---
if [ -x "$ROOT/gradlew" ] && [ -f "$ROOT/gradle/wrapper/gradle-wrapper.jar" ]; then
    GRADLE="$ROOT/gradlew"
else
    GRADLE_HOME="$TOOLS/gradle-$GRADLE_VERSION"
    if [ ! -x "$GRADLE_HOME/bin/gradle" ]; then
        echo "==> Gradle $GRADLE_VERSION downloaden"
        curl -fL -o "$TOOLS/gradle.zip" "https://services.gradle.org/distributions/gradle-$GRADLE_VERSION-bin.zip"
        unzip -q "$TOOLS/gradle.zip" -d "$TOOLS"
        rm -f "$TOOLS/gradle.zip"
    fi
    GRADLE="$GRADLE_HOME/bin/gradle"
    echo "==> Gradle wrapper genereren (gradlew)"
    "$GRADLE" wrapper --gradle-version "$GRADLE_VERSION" -q || true
fi

# --- Bouwen ---
if [ "$MODE" = release ]; then
    TASK=assembleRelease; OUT=app/build/outputs/apk/release
else
    TASK=assembleDebug; OUT=app/build/outputs/apk/debug
fi
echo "==> Bouwen ($TASK)"
"$GRADLE" "$TASK" --stacktrace

APK="$(ls "$ROOT/$OUT"/*.apk | head -1)"
cp "$APK" "$ROOT/system-monitor-$MODE.apk"
echo
echo "Klaar: $ROOT/system-monitor-$MODE.apk"
echo "Installeren op je telefoon: adb install -r system-monitor-$MODE.apk (of kopieer het bestand en open het)"
