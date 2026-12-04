#!/bin/zsh
# Archive orbit, export it signed for the App Store and upload it to App Store Connect (TestFlight). Mac mini only:
# the distribution certificate lives in its cobanov-signing keychain.
#   ~/bin/signing-run zsh tools/testflight.sh             # build and upload
#   ~/bin/signing-run zsh tools/testflight.sh --no-upload
# The archive is signed the everyday way (automatic, development); the export re-signs it with Apple Distribution
# and the "orbit App Store" profile from `uv run tools/store.py setup`. Build number: the commit count, so every
# upload is higher than the last.
set -e
TEAM=6U58AKY6F8
APP_ID=dev.cobanov.orbit
KEY_ID=LS38TKZZ5U
ISSUER=93179d25-e1b9-4256-941e-27126dcc7ea6
KEY=$HOME/.appstoreconnect/private_keys/AuthKey_$KEY_ID.p8
PROFILE="orbit App Store"
KEYCHAIN=$HOME/Library/Keychains/cobanov-signing.keychain-db
CERT=$(security find-identity -v -p codesigning "$KEYCHAIN" | awk '/Apple Distribution/ {print $2; exit}')
[[ -n $CERT ]] || { echo "no Apple Distribution identity in $KEYCHAIN (run through ~/bin/signing-run)"; exit 1 }
ROOT=${0:A:h:h}
BUILD=$ROOT/build/testflight
cd "$ROOT"
xcodegen -q
rm -rf "$BUILD"
mkdir -p "$BUILD"
NUMBER=$(git rev-list --count HEAD)
AUTH=(-allowProvisioningUpdates -authenticationKeyPath "$KEY" -authenticationKeyID $KEY_ID -authenticationKeyIssuerID $ISSUER)

echo "==> archive, build $NUMBER"
xcodebuild archive -quiet -project Orbit.xcodeproj -scheme Orbit -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$BUILD/Orbit.xcarchive" -derivedDataPath "$BUILD/dd" \
  -packageAuthorizationProvider netrc "${AUTH[@]}" CURRENT_PROJECT_VERSION=$NUMBER COMPILER_INDEX_STORE_ENABLE=NO

cat > "$BUILD/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>app-store-connect</string>
    <key>teamID</key><string>$TEAM</string>
    <key>signingStyle</key><string>manual</string>
    <key>signingCertificate</key><string>$CERT</string>
    <key>provisioningProfiles</key>
    <dict><key>$APP_ID</key><string>$PROFILE</string></dict>
    <key>destination</key><string>export</string>
    <key>uploadSymbols</key><true/>
    <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
EOF
echo "==> export .ipa"
# /usr/bin first: Homebrew's rsync in PATH breaks the IPA step ("--extended-attributes: unknown option").
PATH="/usr/bin:$PATH" xcodebuild -exportArchive -quiet -archivePath "$BUILD/Orbit.xcarchive" -exportPath "$BUILD/export" \
  -exportOptionsPlist "$BUILD/ExportOptions.plist"
IPA=$(find "$BUILD/export" -maxdepth 1 -name '*.ipa' | head -1)
ls -lh "$IPA"
codesign -dvv "$IPA" 2>&1 | grep -E "Authority=Apple Distribution" || true
[[ $1 == --no-upload ]] && { echo "BUILT $IPA (build $NUMBER), not uploaded"; exit 0 }
echo "==> upload"
xcrun altool --upload-package "$IPA" --type ios --api-key $KEY_ID --api-issuer $ISSUER
echo "UPLOADED build $NUMBER"
