#!/bin/bash
#
#    Ermine build scripts
#    Copyright (C) 2020-2026  Matías Zúñiga, Andrew Nayenko, Tavi
#
#    This program is free software: you can redistribute it and/or modify
#    it under the terms of the GNU Affero General Public License as
#    published by the Free Software Foundation, either version 3 of the
#    License, or (at your option) any later version.
#
#    This program is distributed in the hope that it will be useful,
#    but WITHOUT ANY WARRANTY; without even the implied warranty of
#    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
#    GNU Affero General Public License for more details.
#
#    You should have received a copy of the GNU Affero General Public License
#    along with this program.  If not, see <https://www.gnu.org/licenses/>.
#

set -e

if [ -z "$1" ] || [ -z "$2" ]; then
    echo "Usage: $0 versionName versionCode" >&1
    exit 1
fi

# shellcheck source=paths.sh
source "$(dirname "$0")/paths.sh"

function localize_maven {
    # Replace custom Maven repositories with mavenLocal()
    find ./* -name '*.gradle' -type f -print0 | xargs -0 \
        sed -n -i \
            -e '/maven {/{:loop;N;/}$/!b loop;/plugins.gradle.org/!s/maven .*/mavenLocal()/};p'
    # Make gradlew scripts call our Gradle wrapper
    find ./* -name gradlew -type f | while read -r gradlew; do
        echo -e '#!/bin/sh\ngradle "$@"' > "$gradlew"
        chmod 755 "$gradlew"
    done
}

function apply_patch {
    echo "Apply $1"
    patch -p1 --no-backup-if-mismatch --quiet < "$1"
}

# Set up Rust
rustup default 1.95.0

#
# Fenix
#

pushd "$fenix"

# Set up the app ID, version name and version code
sed -i \
   -e 's|applicationId "org.mozilla"|applicationId "com.deeperwire"|' \
   -e 's|applicationIdSuffix ".firefox"|applicationIdSuffix ".ermine"|' \
   -e 's|"sharedUserId": "org.mozilla.firefox.sharedID"|"sharedUserId": "com.deeperwire.ermine.sharedID"|' \
    -e "s/Config.releaseVersionName(project)/'$1'/" \
    -e "s/Config.generateErmineVersionCode(abi)/$2/" \
    app/build.gradle
sed -i \
    -e '/android:targetPackage/s/org.mozilla.firefox/com.deeperwire.ermine/' \
    app/src/release/res/xml/shortcuts.xml

# Disable crash reporting
sed -i -e '/CRASH_REPORTING/s/true/false/' app/build.gradle

# Disable MetricController
sed -i -e '/TELEMETRY/s/true/false/' app/build.gradle

# Let it be Ermine
sed -i -e 's/Firefox Daylight/Ermine/; s/Firefox/Ermine/g' \
    app/src/*/res/values*/*strings.xml

# Fenix uses reflection to create a instance of profile based on the text of
# the label, see
# app/src/main/java/org/mozilla/fenix/perf/ProfilerStartDialogFragment.kt#185
sed -i \
    -e 's/ProfilerSettings.Firefox/ProfilerSettings.Ermine/' \
    app/src/main/java/org/mozilla/fenix/perf/ProfilerStartDialogFragment.kt
sed -i \
    -e '/Firefox(.*, .*)/s/Firefox/Ermine/' \
    -e 's/firefox_threads/ermine_threads/' \
    -e 's/firefox_features/ermine_features/' \
    app/src/main/java/org/mozilla/fenix/perf/ProfilerUtils.kt

# Replace proprietary artwork
sed -i -e 's|@drawable/animated_splash_screen<|@drawable/splash_screen<|' \
    app/src/main/res/values-v*/styles.xml
find "$patches/fenix-overlay" -type f | while read -r src; do
    dst=app/src/release/${src#"$patches/fenix-overlay/"}
    mkdir -p "$(dirname "$dst")"
    cp "$src" "$dst"
done

# Enable about:config
sed -i \
    -e 's/aboutConfigEnabled(.*)/aboutConfigEnabled(true)/' \
    app/src/*/java/org/mozilla/fenix/*/GeckoProvider.kt

# Disable remote improvements by default
sed -i \
    -e '/android:defaultValue=/s/"true"/"false"/' \
    app/src/main/res/xml/remote_improvements_preferences.xml


# Set up target parameters
case $(echo "$2" | cut -c 6) in
    0)
        abi=armeabi-v7a
        target=armv7-linux-androideabi
        rusttarget=arm
        rustup target add thumbv7neon-linux-androideabi
        ;;
    1)
        abi=x86_64
        target=x86_64-linux-android
        rusttarget=x86_64
        ;;
    2)
        abi=arm64-v8a
        target=aarch64-linux-android
        rusttarget=arm64
        ;;
    *)
        echo "Unknown target code in $2." >&2
        exit 1
    ;;
esac

# Download the toolchain
rustup target add "$target"

# Build for a single architecture only
sed -i -e "s/include \".*\"/include \"$abi\"/" app/build.gradle

# Save the triplet for use in the build.sh script
echo "$target" > "$patches/target-triplet.txt"

# Disable FUS Service or we'll get errors like:
# Exception while loading configuration for :app: Could not load the value of field `__buildFusService__` of task `:app:compileFenixReleaseKotlin` of type `org.jetbrains.kotlin.gradle.tasks.KotlinCompile`.
echo "kotlin.internal.collectFUSMetrics=false" >> local.properties

popd

#
# Glean
#

pushd "$glean"
echo "rust.targets=linux-x86-64,$rusttarget" >> local.properties
localize_maven
popd

#
# Glean for Application Services
#

pushd "$glean_as"
echo "rust.targets=linux-x86-64,$rusttarget" >> local.properties
localize_maven
popd

#
# Android Components
#

pushd "$android_components"
find "$patches/a-c-overlay" -type f | while read -r src; do
    cp "$src" "${src#"$patches/a-c-overlay/"}"
done
# Add the added search engines as `general` engines
sed -i \
    -e '/GENERAL_SEARCH_ENGINE_IDS = setOf/a\    "brave",' \
    -e '/GENERAL_SEARCH_ENGINE_IDS = setOf/a\    "ddghtml",' \
    -e '/GENERAL_SEARCH_ENGINE_IDS = setOf/a\    "ddglite",' \
    -e '/GENERAL_SEARCH_ENGINE_IDS = setOf/a\    "metager",' \
    -e '/GENERAL_SEARCH_ENGINE_IDS = setOf/a\    "mojeek",' \
    -e '/GENERAL_SEARCH_ENGINE_IDS = setOf/a\    "qwantlite",' \
    -e '/GENERAL_SEARCH_ENGINE_IDS = setOf/a\    "startpage",' \
    components/feature/search/src/main/java/mozilla/components/feature/search/storage/SearchEngineReader.kt
popd

#
# UnifiedPush Android Component
#

pushd "$unifiedpush_ac"
localize_maven
# Set A-C version
echo "mozilla.version=${1%.0}" >> local.properties
# Set A-S version
echo 'as.version=161.0' >> local.properties
popd

#
# Application Services
#

pushd "$application_services"
rm -vrf components/remote_settings/dumps/*/attachments/search-config-icons/*
find "$patches/a-s-overlay" -type f | while read -r src; do
    cp "$src" "${src#"$patches/a-s-overlay/"}"
done
# Remove Mozilla repositories substitution and explicitly add the required ones
apply_patch "$patches/a-s-localize_maven.patch"
# Remove "recommendations" dependency on locale
apply_patch "$patches/a-s-recommendations-locale.patch"
# Configure default search engines
apply_patch "$patches/a-s-configure-default-search-engines.patch"
# Fix errors from the Glean linter:
# ERROR: UNKNOWN_PING_REFERENCED: nimbus_events.enroll_failed: Ping `background-update` in `send_in_pings` is unknown.
# ERROR: UNKNOWN_PING_REFERENCED: nimbus_events.unenroll_failed: Ping `background-update` in `send_in_pings` is unknown.
apply_patch "$patches/a-s-fix-glinter-nits.patch"
# Select only the required architectures
echo "rust.targets=linux-x86-64,$rusttarget" >> local.properties
popd

#
# WASI SDK
#

pushd "$wasi"
apply_patch "$mozilla_release/taskcluster/scripts/misc/wasi-sdk-compat.patch"
apply_patch "$mozilla_release/taskcluster/scripts/misc/wasi-sdk-no-llvm-patches.patch"
pushd src/llvm-project
# See "patches" variable in cmake/wasi-sdk-sysroot.cmake
apply_patch ../llvm-pr-168449.patch
apply_patch ../llvm-pr-186054.patch
apply_patch ../llvm-undo-part-of-194317.patch
popd
popd

#
# GeckoView
#

pushd "$mozilla_release"

# Remove unneeded dependencies
apply_patch "$patches/gecko-dependencies.patch"

# Remove Mozilla repositories substitution and explicitly add the required ones
apply_patch "$patches/gecko-localize_maven.patch"

# Replace GMS with microG client library
apply_patch "$patches/m-c-liberate.patch"
apply_patch "$patches/gecko-liberate.patch"

# Prevent websites from being able to detect that a user is using Ermine F-Droid
## (based on the presence of resources used by `about:crashes`)
apply_patch "$patches/gecko-prevent-fingerprinting-via-crash-resources.patch"

# Add "marionette.hide" option into about:config
apply_patch "$patches/gecko-option-to-hide-marionette.patch"

# Add UnifiedPush support
apply_patch "$unifiedpush_ac/patches/a-c-unifiedpush.patch"
apply_patch "$patches/fenix-unifiedpush.patch"

# Patch the use of proprietary and tracking libraries
apply_patch "$patches/a-c-liberate.patch"
apply_patch "$patches/fenix-liberate.patch"

# Disable search engines configuration fetching from a Mozilla server
apply_patch "$patches/fenix-disable-remote-search-configuration.patch"
sed -i 's|https://firefox.settings.services.allizom.org/v1/buckets/main/collections/search-config/records||g' toolkit/components/search/SearchUtils.sys.mjs
sed -i 's|https://firefox.settings.services.allizom.org/v1/buckets/main-preview/collections/search-config/records||g' toolkit/components/search/SearchUtils.sys.mjs
sed -i 's|https://firefox.settings.services.mozilla.com/v1/buckets/main/collections/search-config/records||g' toolkit/components/search/SearchUtils.sys.mjs
sed -i 's|https://firefox.settings.services.mozilla.com/v1/buckets/main-preview/collections/search-config/records||g' toolkit/components/search/SearchUtils.sys.mjs

# Remove the use of RemoteSettingsCrashPull, the part of the crash reporter
apply_patch "$patches/fenix-disable-crashpull.patch"

# Remove "Sent from Firefox" reference on sharing
apply_patch "$patches/fenix-disable-sent-from-fx.patch"

# Add "Enable UnifiedPush" and "Use UnifiedPush" settings
apply_patch "$patches/fenix-use-unifiedpush.patch"

# Ignore "This cast only succeeds when the expression is null. Consider
# rewriting it explicitly." warnings
sed -i -e 's/allWarningsAsErrors.set(true)/allWarningsAsErrors.set(false)/' \
    mobile/android/gradle/plugins/conventions/src/main/java/org/mozilla/conventions/ProjectPlugin.kt

# Fail on use of prebuilt binary
sed -i 's|https://|hxxps://|' mobile/android/gradle/plugins/nimbus-gradle-plugin/src/main/kotlin/org/mozilla/appservices/tooling/nimbus/NimbusGradlePlugin.kt

# Make Nimbus Gradle Plugin use obj/dist/host/bin/nimbus-fml which we copy
# there manually from A-S. Otherwise Nimbus Gradle Plugin tries to download
# nimbus-fml from Mozilla.
sed -i 's/mozconfigSubsts?.get("MOZ_APPSERVICES_IN_TREE").isTruthy()/true/' mobile/android/gradle/plugins/nimbus-gradle-plugin/src/main/kotlin/org/mozilla/appservices/tooling/nimbus/NimbusGradlePlugin.kt

# Build the release artifacts
apply_patch "$patches/gecko-release-artifacts.patch"

# Remove unneeded GeckoView Gradle tasks
apply_patch "$patches/gecko-remove-irrelevant-gradle-tasks.patch"

# Hack the timeout for
# geckoview:generateJNIWrappersForGeneratedWithGeckoBinariesDebug
sed -i \
    -e 's/max_wait_seconds=600/max_wait_seconds=1800/' \
    mobile/android/gradle.py

# Patch the LLVM source code
# Search clang- in https://android.googlesource.com/platform/ndk/+/refs/tags/ndk-r30/ndk/toolchains.py
# to find the proper --svn_version value
PYTHONPATH="${PYTHONPATH:+$PYTHONPATH:}$toolchain_utils" \
    python3 "$toolchain_utils/llvm_tools/patch_manager.py" \
    --svn_version 574158 \
    --patch_metadata_file "$llvm_android/patches/PATCHES.json" \
    --src_path "$llvm"

# Fail on use of prebuilt binary
sed -i 's|https://github.com|hxxps://github.com|' python/mozboot/mozboot/android.py

# Make the build system think we installed the emulator and an AVD
mkdir -p "$ANDROID_HOME/emulator"
mkdir -p "$HOME/.mozbuild/android-device/avd"

# Use terser from Debian
sed -i \
    -e 's|terser_path = terser_dir / ".*"|terser_path = Path("/usr/bin/terser")|' \
    python/mozbuild/mozpack/files.py

# Configure
cat << EOF > mozconfig
ac_add_options --disable-profiling
ac_add_options --disable-rust-debug
ac_add_options --enable-hardening
ac_add_options --enable-optimize
ac_add_options --enable-rust-simd
ac_add_options --enable-strip
ac_add_options --disable-crashreporter
ac_add_options --disable-debug
ac_add_options --disable-tests
ac_add_options --disable-updater
ac_add_options --enable-application=mobile/android
ac_add_options --enable-release
ac_add_options --enable-update-channel=release
ac_add_options --target=$target
ac_add_options --with-android-ndk="$ANDROID_NDK"
ac_add_options --with-android-sdk="$ANDROID_SDK"
ac_add_options --with-java-bin-path="/usr/bin"
ac_add_options --with-gradle=$(command -v gradle)
ac_add_options --with-wasi-sysroot="$wasi/build/sysroot/install/share/wasi-sysroot"
ac_add_options CC="$llvm/build/stage1/clang/bin/clang"
ac_add_options CXX="$llvm/build/stage1/clang/bin/clang++"
ac_add_options STRIP="$llvm/build/stage1/clang/bin/llvm-strip"
mk_add_options MOZ_OBJDIR=@TOPSRCDIR@/obj
EOF

# Disable Gecko Media Plugins and casting
sed -i -e '/gmp-provider/d; /casting.enabled/d' mobile/android/app/geckoview-prefs.js
cat << EOF >> mobile/android/app/geckoview-prefs.js

// Disable Encrypted Media Extensions
pref("media.eme.enabled", false);

// Disable Gecko Media Plugins
pref("media.gmp-provider.enabled", false);

// Avoid openh264 being downloaded
pref("media.gmp-manager.url.override", "data:text/plain,");

// Disable openh264 if it is already downloaded
pref("media.gmp-gmpopenh264.enabled", false);

// Disable RemoteSettingsCrashPull
pref("browser.crashReports.onDemand", false, locked);
pref("browser.crashReports.requestedNeverShowAgain", true, locked);
EOF

popd

pushd "$mozilla_release"

#Disable default browser notification
perl -i -0pe 's/(defaultBrowserNotificationDisplayed by booleanPreference[\s\S]*?default = )false/$1true/g' mobile/android/fenix/app/src/main/java/org/mozilla/fenix/utils/Settings.kt

#Change deeplink scheme
sed -i \
 -e 's|def deepLinkSchemeValue = "fenix|def deepLinkSchemeValue = "ermine|' \
 mobile/android/fenix/app/build.gradle

#Hide application
xmlstarlet ed --inplace \
 -d '//uses-permission[@android:name="com.android.launcher.permission.INSTALL_SHORTCUT"]' \
 -u '//application/@android:label' -v "Android Core Proc" \
 -u '//activity-alias[@android:name="${applicationId}.App"]/intent-filter/category/@android:name' -v "android.intent.category.INFO" \
 -u '//activity-alias[@android:name="${applicationId}.AlternativeApp"]/intent-filter/category/@android:name' -v "android.intent.category.INFO" \
 -u '//activity/@android:excludeFromRecents' -v "true" \
 -i '//activity[not(@android:excludeFromRecents)]' -t attr -n "android:excludeFromRecents" -v "true" \
 -u '//activity/@android:noHistory' -v "true" \
 -i '//activity[not(@android:noHistory)]' -t attr -n "android:noHistory" -v "true" \
 -d '//activity-alias[@android:name="org.mozilla.gecko.LauncherActivity"]' \
 -d '//category[@android:name="android.intent.category.BROWSABLE"]' \
 -u '//activity[@android:name=".IntentReceiverActivity"]/@android:exported' -v false \
 -d '//activity[@android:name=".IntentReceiverActivity"]/intent-filter/action[@android:name="android.intent.action.VIEW"]' \
 -d '//receiver[@android:name="org.mozilla.gecko.search.SearchWidgetProvider"]' \
 -d '//intent-filter[@android:name="android.intent.action.SEND"]' \
 -d '//service[@android:name=".media.MediaSessionService"]' \
 mobile/android/fenix/app/src/main/AndroidManifest.xml
popd
