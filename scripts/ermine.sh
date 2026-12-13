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

echo "Changing application identity"
sed -i \
    -e 's/applicationId "[^"]*"/applicationId "com.deeperwire.ermine"/' \
    -e 's/org\.ironfoxoss\.ironfox\.sharedID/com.deeperwire.ermine.sharedID/g' \
    "${FENIX}/app/build.gradle"

echo "Changing application branding"
while IFS= read -r -d '' file; do
    # Only rename the standalone brand name; identifiers such as IronFoxSettingsFragment
    # or IronFox_OLEDTheme must stay in sync with the resources that define them
    perl -pi -e 's/IronFox(?![\w]|\.[A-Za-z])/Ermine/g' "${file}"
done < <(find "${FENIX}/app/src/main" "${FENIX}/app/src/release" \
    -type f -print0 2>/dev/null | while IFS= read -r -d '' file; do
        if grep -Iq . "${file}"; then
            printf '%s\0' "${file}"
        fi
    done)

echo "Changing deep-link scheme"
sed -i 's/def deepLinkSchemeValue = "fenix/def deepLinkSchemeValue = "ermine/' \
    "${FENIX}/app/build.gradle"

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
make -C "${ARTWORK}" \
    "resdir=${FENIX}/app/src/release/res" \
    "flidir=${FENIX}/fastlane/metadata/android/en-US/images"

echo "Ermine patch applied"
