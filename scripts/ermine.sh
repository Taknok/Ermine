#!/bin/bash

set -euo pipefail

ROOT="${1:-.}"
GECKO="${ROOT}/external/gecko"
FENIX="${GECKO}/mobile/android/fenix"
ARTWORK="${ROOT}/ermine-artwork"

if [[ ! -d "${FENIX}" ]]; then
    echo "ERROR: IronFox sources are not prepared: ${FENIX}" >&2
    exit 1
fi

# build.sh restores build.gradle, main/res and the release strings/shortcuts from a
# snapshot taken by prebuild.sh, so every patch on those files must also hit the snapshot
TEMP_FENIX="${ROOT}/build/tmp/fenix"
FENIX_DIRS=("${FENIX}")
if [[ -d "${TEMP_FENIX}" ]]; then
    FENIX_DIRS+=("${TEMP_FENIX}")
fi

echo "Changing application identity"
# build.sh derives the application ID, shared user ID and display name from these scripts
sed -i \
    -e "s/applicationId \"org\.ironfoxoss\"/applicationId \"com.deeperwire\"/" \
    -e "s/fenix_app_id_suffix='ironfox/fenix_app_id_suffix='ermine/" \
    -e 's/fenix_app_id="org\.ironfoxoss\./fenix_app_id="com.deeperwire./' \
    -e 's/"sharedUserId": "org\.ironfoxoss\.ironfox\.sharedID"/"sharedUserId": "com.deeperwire.ermine.sharedID"/' \
    "${ROOT}/scripts/build-if.sh"
sed -i \
    -e "s/IRONFOX_NAME='IronFox/IRONFOX_NAME='Ermine/" \
    "${ROOT}/scripts/env_common.sh"
# build-if.sh validates IRONFOX_NAME against a hardcoded allow-list, so it must be updated too
sed -i \
    -e "s/\[\[ \"\${IRONFOX_NAME}\" != 'IronFox' \]\]/[[ \"\${IRONFOX_NAME}\" != 'Ermine' ]]/" \
    -e "s/\[\[ \"\${IRONFOX_NAME}\" != 'IronFox Nightly' \]\]/[[ \"\${IRONFOX_NAME}\" != 'Ermine Nightly' ]]/" \
    -e "s/IRONFOX_NAME is set to 'IronFox' or 'IronFox Nightly'/IRONFOX_NAME is set to 'Ermine' or 'Ermine Nightly'/" \
    "${ROOT}/scripts/build-if.sh"
grep -q 'com.deeperwire' "${ROOT}/scripts/build-if.sh" || {
    echo "ERROR: failed to patch the application ID in build-if.sh" >&2
    exit 1
}

# IFConstants.IRONFOX_APP_ID (used by the updater's InstallSource/PackageManager lookups)
# comes from a separate configure-time define, not from the build-if.sh application ID above
IRONFOX_CONFIGURE="${GECKO}/ironfox/ironfox.configure"
if [[ -f "${IRONFOX_CONFIGURE}" ]]; then
    sed -i \
        -e 's/return "org\.ironfoxoss\.ironfox"/return "com.deeperwire.ermine"/' \
        -e 's/return "org\.ironfoxoss\.ironfox\.nightly"/return "com.deeperwire.ermine.nightly"/' \
        "${IRONFOX_CONFIGURE}"
    grep -q 'com.deeperwire.ermine' "${IRONFOX_CONFIGURE}" || {
        echo "ERROR: failed to patch IRONFOX_APP_ID in ironfox.configure" >&2
        exit 1
    }
else
    echo "ERROR: Missing ironfox.configure: ${IRONFOX_CONFIGURE}" >&2
    exit 1
fi

echo "Fixing onboarding artwork resources"
for dir in "${FENIX_DIRS[@]}"; do
    onboarding="${dir}/app/onboarding.fml.yaml"
    if [[ -f "${onboarding}" ]]; then
        sed -i 's/image-res: ic_launcher_foreground/image-res: ic_ironfox_artwork/g' \
            "${onboarding}"
    fi
done

echo "Changing application branding"
for dir in "${FENIX_DIRS[@]}"; do
    while IFS= read -r -d '' file; do
        # Only rename the standalone brand name; identifiers such as IronFoxSettingsFragment
        # or IronFox_OLEDTheme must stay in sync with the resources that define them
        perl -pi -e 's/IronFox(?![\w]|\.[A-Za-z])/Ermine/g' "${file}"
    done < <(find "${dir}/app/src/main" "${dir}/app/src/release" \
        -type f -print0 2>/dev/null | while IFS= read -r -d '' file; do
            if grep -Iq . "${file}"; then
                printf '%s\0' "${file}"
            fi
        done)
done

echo "Changing deep-link scheme"
for dir in "${FENIX_DIRS[@]}"; do
    sed -i 's/def deepLinkSchemeValue = "fenix/def deepLinkSchemeValue = "ermine/' \
        "${dir}/app/build.gradle"
done

echo "Removing default browser notification"
SETTINGS="${FENIX}/app/src/main/java/org/mozilla/fenix/utils/Settings.kt"
if [[ -f "${SETTINGS}" ]]; then
    perl -i -0pe \
        's/(defaultBrowserNotificationDisplayed by booleanPreference[\s\S]*?default = )false/$1true/g' \
        "${SETTINGS}"
fi

echo "Hiding the application from the launcher"
if ! command -v xmlstarlet >/dev/null 2>&1; then
    echo "ERROR: xmlstarlet is required to apply the Ermine manifest patch" >&2
    exit 1
fi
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
    "${FENIX}/app/src/main/AndroidManifest.xml"

echo "Generating Ermine artwork"
if [[ ! -d "${ARTWORK}" ]]; then
    echo "ERROR: Missing Ermine artwork directory: ${ARTWORK}" >&2
    exit 1
fi
# -B: the IronFox overlay already provides these files, so make would consider them up to date
make -B -C "${ARTWORK}" \
    "resdir=${FENIX}/app/src/release/res" \
    "flidir=${FENIX}/fastlane/metadata/android/en-US/images"

echo "Replacing IronFox vector icons"
RELEASE_RES="${FENIX}/app/src/release/res"
for density in mdpi hdpi xhdpi xxhdpi xxxhdpi; do
    for variant in ic_launcher_round ic_launcher_private ic_launcher_private_round; do
        cp "${RELEASE_RES}/mipmap-${density}/ic_launcher.webp" \
            "${RELEASE_RES}/mipmap-${density}/${variant}.webp"
    done
done
BITMAP='<?xml version="1.0" encoding="utf-8"?>
<bitmap xmlns:android="http://schemas.android.com/apk/res/android" android:src="@mipmap/ic_launcher_foreground" />'
# Many launcher aliases and the Nimbus-generated code reference these drawables by name,
# so keep them and point them at the Ermine icon instead of deleting them
for name in ic_launcher_foreground ic_launcher_private_foreground ic_launcher_monochrome; do
    printf '%s\n' "${BITMAP}" > "${RELEASE_RES}/drawable/${name}.xml"
done
printf '%s\n' "${BITMAP}" > "${RELEASE_RES}/drawable/animated_splash_screen.xml"
for dir in "${FENIX_DIRS[@]}"; do
    printf '%s\n' "${BITMAP}" > "${dir}/app/src/main/res/drawable/ic_firefox.xml"
    printf '%s\n' "${BITMAP}" > "${dir}/app/src/main/res/drawable/ic_splash_logo.xml"
    cp "${ARTWORK}/ic_status_logo.xml" "${dir}/app/src/main/res/drawable/ic_ironfox_status_logo.xml"
done

echo "Ermine patch applied"
