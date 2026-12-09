#!/bin/sh
# Builds OneThing.apk inside the Docker image from ./Dockerfile. Usage: see README.md
set -eu
[ "${PERSONAL:-0}" != 1 ] || printf '\n*** PERSONAL BUILD: do not share ***\n\n'
[ -d habit_tracker ] || flutter create --no-pub --org com.vkant --project-name habit_tracker --platforms android habit_tracker
cd habit_tracker
# Replace all Dart sources, including leftovers from an earlier personal build.
find lib -maxdepth 1 -name '*.dart' -type f -delete
cp ../app_src/*.dart lib/
if [ "${PERSONAL:-0}" = 1 ]; then
  for source in ../personal/*.dart; do
    [ ! -f "$source" ] || cp "$source" lib/
  done
fi
cp -r ../app_src/res/. android/app/src/main/res/
find android/app/src/main/res -type f -name 'ic_quick_add*' -delete
mkdir -p assets && cp -r ../assets/. assets/
mkdir -p assets/robots assets/world assets/nature assets/treasures assets/upgrades
cp ../locked/pubspec.yaml ../locked/pubspec.lock .
cp ../android_src/*.kt android/app/src/main/kotlin/com/vkant/habit_tracker/
rm -rf test && cp -r ../app_test test
flutter pub get --enforce-lockfile

M=android/app/src/main/AndroidManifest.xml
sed -i 's#android:label="habit_tracker"#android:label="One Thing"#' $M
python3 - "$M" <<'PY'
from pathlib import Path
import re
import sys
path = Path(sys.argv[1])
text = path.read_text()
def single_task(match):
    tag = re.sub(r'\s+android:launchMode="[^"]*"', '', match[0])
    if tag.endswith('/>'):
        return tag[:-2] + ' android:launchMode="singleTask"/>'
    return tag[:-1] + ' android:launchMode="singleTask">'
text, count = re.subn(r'<activity\b(?=[^>]*android:name="(?:com\.vkant\.habit_tracker)?\.MainActivity")[^>]*>', single_task, text)
if count != 1:
    raise SystemExit('Expected exactly one MainActivity')
path.write_text(text)
PY

if ! grep -q POST_NOTIFICATIONS $M; then
  sed -i 's#<application#<uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>\n    <uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED"/>\n    <application#' $M
  # Receivers that show scheduled nudges and restore them after a reboot or app update
  P=com.dexterous.flutterlocalnotifications
  sed -i "s#</application>#    <receiver android:exported=\"false\" android:name=\"$P.ScheduledNotificationReceiver\"/>\n        <receiver android:exported=\"false\" android:name=\"$P.ScheduledNotificationBootReceiver\">\n            <intent-filter>\n                <action android:name=\"android.intent.action.BOOT_COMPLETED\"/>\n                <action android:name=\"android.intent.action.MY_PACKAGE_REPLACED\"/>\n            </intent-filter>\n        </receiver>\n    </application>#" $M
fi

if ! grep -q allowBackup $M; then
  # Privacy: no backups, no network even if a plugin asks for it, no leftover receiver open to adb
  T='tools:node="remove"'
  sed -i 's#<manifest #<manifest xmlns:tools="http://schemas.android.com/tools" #' $M
  sed -i "s#<application#<uses-permission android:name=\"android.permission.INTERNET\" $T/><uses-permission android:name=\"android.permission.ACCESS_NETWORK_STATE\" $T/><application android:allowBackup=\"false\" android:dataExtractionRules=\"@xml/no_backup\"#" $M
  sed -i "s#</application>#<receiver android:name=\"androidx.profileinstaller.ProfileInstallReceiver\" $T/></application>#" $M
fi

# Replace the old launcher entry too, including in an already-generated project.
perl -0777 -i -pe 's#<activity\b(?=[^>]*android:name="[^"]*QuickAddActivity")[^>]*?(?:/>|>.*?</activity>)##sg; s#</application>#<activity android:name=".QuickAddActivity" android:exported="false" android:label="Say a task" android:theme="\@android:style/Theme.Translucent.NoTitleBar" android:taskAffinity="" android:excludeFromRecents="true"/></application>#' "$M"
perl -0777 -i -pe 's#<activity\b(?=[^>]*android:name="[^"]*GoActivity")[^>]*?(?:/>|>.*?</activity>)##sg; s#</application>#<activity android:name=".GoActivity" android:exported="false" android:theme="\@android:style/Theme.NoDisplay" android:taskAffinity="" android:excludeFromRecents="true"/></application>#' "$M"

if ! grep -q WorldWidget $M; then
  # Home screen widgets, and an exact alarm so a focus session ends on time
  sed -i 's#<application#<uses-permission android:name="android.permission.USE_EXACT_ALARM"/><application#' $M
  for W in "WorldWidget widget_world Town" "MicWidget widget_mic Say_a_task"; do
    set -- $W
    sed -i "s#</application>#<receiver android:name=\".$1\" android:exported=\"false\" android:label=\"$(echo $3 | tr _ ' ')\"><intent-filter><action android:name=\"android.appwidget.action.APPWIDGET_UPDATE\"/></intent-filter><meta-data android:name=\"android.appwidget.provider\" android:resource=\"@xml/$2\"/></receiver></application>#" $M
  done
fi

# Shuts Instagram and Snapchat in Focus mode with usage access and a block screen, not an accessibility
# service, so banking and UPI apps keep working. Rewritten every build so older projects lose the old service.
rm -f android/app/src/main/res/xml/shield.xml
perl -0777 -i -pe 's#<service\b(?=[^>]*android:name="[^"]*ShieldService")[^>]*?(?:/>|>.*?</service>)##sg; s#<activity\b(?=[^>]*android:name="[^"]*BlockedActivity")[^>]*?(?:/>|>.*?</activity>)##sg; s#</application>#<service android:name=".ShieldService" android:exported="false" android:foregroundServiceType="specialUse"><property android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE" android:value="Blocks Instagram and Snapchat during a focus session the user started"/></service></application>#' "$M"
if ! grep -q PACKAGE_USAGE_STATS $M; then
  sed -i 's#<application#<uses-permission android:name="android.permission.PACKAGE_USAGE_STATS" tools:ignore="ProtectedPermissions"/><uses-permission android:name="android.permission.SYSTEM_ALERT_WINDOW"/><uses-permission android:name="android.permission.FOREGROUND_SERVICE"/><uses-permission android:name="android.permission.FOREGROUND_SERVICE_SPECIAL_USE"/><application#' $M
fi


# Keep this separate so upgrades of an already-generated project get the third widget too.
if ! grep -q 'android:name=".NudgeWidget"' $M; then
  sed -i 's#</application>#<receiver android:name=".NudgeWidget" android:exported="false" android:label="Nudge"><intent-filter><action android:name="android.appwidget.action.APPWIDGET_UPDATE"/></intent-filter><meta-data android:name="android.appwidget.provider" android:resource="@xml/widget_nudge"/></receiver></application>#' $M
fi

# Quiet mode uses policy access, never a notification listener. Apply on upgrades too.
if ! grep -q ACCESS_NOTIFICATION_POLICY $M; then
  sed -i 's#<application#<uses-permission android:name="android.permission.ACCESS_NOTIFICATION_POLICY"/><application#' $M
fi
if ! grep -q 'android:name=".QuietReceiver"' $M; then
  sed -i 's#</application>#<receiver android:name=".QuietReceiver" android:exported="false"><intent-filter><action android:name="android.intent.action.BOOT_COMPLETED"/></intent-filter></receiver></application>#' $M
fi

G=android/app/build.gradle.kts
sed -i 's/targetSdk = .*/targetSdk = 36/' $G
if ! grep -q coreLibraryDesugaring $G; then
  # The notifications plugin needs desugaring; shrinking would strip its saved schedules and icon
  sed -i 's#compileOptions {#compileOptions {\n        isCoreLibraryDesugaringEnabled = true#; s#^\( *\)release {#\1release {\n            isMinifyEnabled = false\n            isShrinkResources = false#' $G
  printf '\ndependencies {\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")\n}\n' >> $G
fi

python3 ../apk_gate.py
flutter analyze --no-pub --fatal-infos --fatal-warnings lib test
flutter test --no-pub
flutter build apk --no-pub --release --target-platform android-arm64
python3 -m unittest discover -s ../app_test -p '*_test.py'
python3 ../app_test/pacing_check.py

# Gradle normally caches these while building the APK. Failed checks fail the build.
KOTLIN=$(find /root/.gradle/caches -name 'kotlin-compiler-embeddable-*.jar' -type f | sort | tail -1)
if [ -n "$KOTLIN" ]; then
  CP=$(find /root/.gradle/caches -name '*.jar' -type f | paste -sd : -)
  CHECK_DIR=$(mktemp -d)
  for check in mood deadline; do
    case "$check" in
      mood) source=../android_src/Mood.kt; main=Mood_checkKt ;;
      deadline) source=../android_src/Deadline.kt; main=Deadline_checkKt ;;
    esac
    java -cp "$KOTLIN:$CP" org.jetbrains.kotlin.cli.jvm.K2JVMCompiler -no-stdlib -no-reflect -classpath "$CP" \
      -d "$CHECK_DIR/$check.jar" "$source" "../app_test/${check}_check.kt"
    java -cp "$CHECK_DIR/$check.jar:$CP" "com.vkant.habit_tracker.$main"
  done
  rm -rf "$CHECK_DIR"
else
  echo 'Kotlin checks skipped: compiler jars are not in the Gradle cache'
fi


# Refuse to ship an APK that gained a permission or an exposed component
APK=build/app/outputs/flutter-apk/app-release.apk
AAPT=$(ls /opt/android-sdk-linux/build-tools/*/aapt2 | tail -1)
PERMS=$($AAPT dump permissions $APK)
echo "$PERMS"
echo "$PERMS" | grep -q POST_NOTIFICATIONS || { echo "BLOCKED: could not read permissions"; exit 1; }
if echo "$PERMS" | grep '^uses-permission' | grep -vE "'(android.permission.(POST_NOTIFICATIONS|RECEIVE_BOOT_COMPLETED|VIBRATE|USE_EXACT_ALARM|ACCESS_NOTIFICATION_POLICY|PACKAGE_USAGE_STATS|SYSTEM_ALERT_WINDOW|FOREGROUND_SERVICE|FOREGROUND_SERVICE_SPECIAL_USE)|com.vkant.habit_tracker.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION)'"; then
  echo "BLOCKED: unexpected permission"; exit 1
fi
TREE=$($AAPT dump xmltree --file AndroidManifest.xml $APK)
[ "$(echo "$TREE" | grep -c 'android:exported.*=true')" = 1 ] || { echo "BLOCKED: only the main app may be exported"; exit 1; }
echo "$TREE" | grep -q 'android:allowBackup.*=false' || { echo "BLOCKED: backups are on"; exit 1; }
printf '%s\n' "$TREE" > build/gate-manifest.txt
python3 ../apk_gate.py build/gate-manifest.txt
if echo "$TREE" | grep -q 'android:debuggable.*=true'; then echo "BLOCKED: debuggable"; exit 1; fi
echo "Privacy checks passed"
if [ "${PERSONAL:-0}" = 1 ]; then
  printf '\n*** PERSONAL BUILD: do not share ***\n\n'
  cp "$APK" ../OneThing-personal.apk
else
  cp "$APK" ../OneThing.apk
fi
