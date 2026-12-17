#!/usr/bin/env bash
# Builds Cruise Kiosk without Gradle: aapt2 → javac → d8 → zipalign → apksigner.
# Uses the Android SDK at C:\Android\Sdk and the JDK inside Android Studio.
# Output: build/CruiseKiosk.apk  (install with: adb install -r -t build/CruiseKiosk.apk)
set -euo pipefail
D="$(cd "$(dirname "$0")" && pwd)"
SDK=/c/Android/Sdk; BT=$SDK/build-tools/35.0.0; JAR=$SDK/platforms/android-35/android.jar
JBR="/c/Program Files/Android/Android Studio/jbr/bin"
export JAVA_HOME="C:/Program Files/Android/Android Studio/jbr"; export PATH="$JBR:$PATH"
OUT=$D/build; rm -rf "$OUT"; mkdir -p "$OUT/gen" "$OUT/classes"
"$BT/aapt2.exe" compile --dir "$D/res" -o "$OUT/res.zip"
"$BT/aapt2.exe" link -o "$OUT/base.apk" -I "$JAR" --manifest "$D/AndroidManifest.xml" --java "$OUT/gen" \
  --min-sdk-version 28 --target-sdk-version 34 --debug-mode "$OUT/res.zip"
"$JBR/javac.exe" -nowarn -Xlint:-options -source 8 -target 8 -classpath "$JAR" -d "$OUT/classes" \
  $(find "$D/src" "$OUT/gen" -name '*.java')
"$BT/d8.bat" --min-api 28 --lib "$JAR" --output "$OUT" $(find "$OUT/classes" -name '*.class')
python - "$OUT" <<'PY'
import sys, zipfile, shutil
out = sys.argv[1]
shutil.copy(out + '/base.apk', out + '/unsigned.apk')
with zipfile.ZipFile(out + '/unsigned.apk', 'a', zipfile.ZIP_DEFLATED) as z:
    z.write(out + '/classes.dex', 'classes.dex')
PY
"$BT/zipalign.exe" -f 4 "$OUT/unsigned.apk" "$OUT/aligned.apk"
KS="$D/kiosk.keystore"
if [ ! -f "$KS" ]; then
  "$JBR/keytool.exe" -genkeypair -keystore "$KS" -alias kiosk -keyalg RSA -keysize 2048 -validity 10000 \
    -storepass cruisekiosk -keypass cruisekiosk -dname "CN=Cruise Kiosk" >/dev/null 2>&1
fi
"$BT/apksigner.bat" sign --ks "$KS" --ks-pass pass:cruisekiosk --key-pass pass:cruisekiosk \
  --out "$OUT/CruiseKiosk.apk" "$OUT/aligned.apk"
"$BT/apksigner.bat" verify "$OUT/CruiseKiosk.apk" && ls -la "$OUT/CruiseKiosk.apk"
