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
    -u '//activity/@android:excludeFromRecents' -v "true" \
    -i '//activity[not(@android:excludeFromRecents)]' -t attr -n "android:excludeFromRecents" -v "true" \
    -u '//activity/@android:noHistory' -v "true" \
    -i '//activity[not(@android:noHistory)]' -t attr -n "android:noHistory" -v "true" \
    -d '//category[@android:name="android.intent.category.BROWSABLE"]' \
    -u '//activity[@android:name=".IntentReceiverActivity"]/@android:exported' -v false \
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
rm -f "${RELEASE_RES}/drawable/ic_launcher_foreground.xml" \
    "${RELEASE_RES}/drawable/ic_launcher_private_foreground.xml" \
    "${RELEASE_RES}/drawable/ic_launcher_monochrome.xml"
sed -i \
    -e '/<monochrome /d' \
    -e 's#@drawable/ic_launcher_private_foreground#@mipmap/ic_launcher_foreground#' \
    -e 's#@drawable/ic_launcher_foreground#@mipmap/ic_launcher_foreground#' \
    "${RELEASE_RES}"/mipmap-anydpi-v26/*.xml

BITMAP='<?xml version="1.0" encoding="utf-8"?>
<bitmap xmlns:android="http://schemas.android.com/apk/res/android" android:src="@mipmap/ic_launcher_foreground" />'
printf '%s\n' "${BITMAP}" > "${RELEASE_RES}/drawable/animated_splash_screen.xml"
for dir in "${FENIX_DIRS[@]}"; do
    printf '%s\n' "${BITMAP}" > "${dir}/app/src/main/res/drawable/ic_firefox.xml"
    printf '%s\n' "${BITMAP}" > "${dir}/app/src/main/res/drawable/ic_splash_logo.xml"
    cp "${ARTWORK}/ic_status_logo.xml" "${dir}/app/src/main/res/drawable/ic_ironfox_status_logo.xml"
done

echo "Ermine patch applied"
