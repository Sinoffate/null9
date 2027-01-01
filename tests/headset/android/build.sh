#!/bin/sh
# Builds headset-trial.apk into the folder named first. Needs ANDROID_HOME and a JDK, and
# nothing from anywhere else.
set -eu
out=$(mkdir -p "$1" && cd "$1" && pwd)
cd "$(dirname "$0")"
tools=$(ls -d "$ANDROID_HOME"/build-tools/3[6-9].* | sort -V | tail -1)
platform=$(ls -d "$ANDROID_HOME"/platforms/android-3[6-9]* | sort -V | tail -1)/android.jar
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir "$work/classes" "$work/dex"
javac -Xlint:all,-options,-serial,-deprecation,-classfile -Werror --release 17 \
  -classpath "$platform" -d "$work/classes" src/io/github/sinoffate/null9/headsettrial/*.java
find "$work/classes" -name '*.class' -exec "$tools/d8" --release --min-api 26 \
  --lib "$platform" --output "$work/dex" {} +
"$tools/aapt2" link --manifest AndroidManifest.xml -I "$platform" -o "$work/trial.apk"
(cd "$work/dex" && zip -q "$work/trial.apk" classes.dex)
"$tools/zipalign" -f 4 "$work/trial.apk" "$work/aligned.apk"
# A key for this one file. Another build can't be installed over it: remove the old one first.
keytool -genkeypair -keystore "$work/key" -storepass password -alias trial -keyalg RSA \
  -dname CN=trial -validity 3650 2> /dev/null
"$tools/apksigner" sign --ks "$work/key" --ks-pass pass:password \
  --out "$out/headset-trial.apk" "$work/aligned.apk"
