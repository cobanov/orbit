#!/bin/zsh
# Archive orbit, export it signed for the App Store and upload it to App Store Connect (TestFlight). Mac mini only:
# the distribution certificate lives in its cobanov-signing keychain.
#   ~/bin/signing-run zsh tools/testflight.sh             # build and upload
#   ~/bin/signing-run zsh tools/testflight.sh --no-upload
#   ~/bin/signing-run zsh tools/testflight.sh --mac       # the Mac app (Mac Catalyst): a .pkg for the Mac App Store
# The archive is signed the everyday way (automatic, development); the export re-signs it with Apple Distribution
# and the "orbit App Store" or "orbit Mac App Store" profile from `uv run tools/store.py setup`; the Mac .pkg is signed
# with the Mac installer certificate. Build number: the commit count, so every upload is higher than the last;
# BUILD_NUMBER=n overrides it.
set -e
TEAM=6U58AKY6F8
APP_ID=dev.cobanov.orbit
# The API key's IDs: from the environment or ~/.appstoreconnect/orbit.env (ASC_KEY_ID=…, ASC_ISSUER_ID=…).
[[ -f ~/.appstoreconnect/orbit.env ]] && source ~/.appstoreconnect/orbit.env
KEY_ID=${ASC_KEY_ID:?set ASC_KEY_ID or put it in ~/.appstoreconnect/orbit.env}
ISSUER=${ASC_ISSUER_ID:?set ASC_ISSUER_ID or put it in ~/.appstoreconnect/orbit.env}
KEY_ID=${ASC_KEY_ID:-$KEY_ID}
ISSUER=${ASC_ISSUER_ID:-$ISSUER}
KEY=$HOME/.appstoreconnect/private_keys/AuthKey_$KEY_ID.p8
[[ -n $KEY_ID && -n $ISSUER && -s "$KEY" ]] || { echo "Missing App Store Connect signing credentials"; exit 1; }
KEYCHAIN=$HOME/Library/Keychains/cobanov-signing.keychain-db
CERT=$(security find-identity -v -p codesigning "$KEYCHAIN" | awk '/Apple Distribution/ {print $2; exit}')
[[ -n $CERT ]] || { echo "no Apple Distribution identity in $KEYCHAIN (run through ~/bin/signing-run)"; exit 1 }
UPLOAD=1
MAC=
for arg in "$@"; do
  case $arg in
    --no-upload) UPLOAD= ;;
    --mac) MAC=1 ;;
    *) echo "unknown option $arg"; exit 1 ;;
  esac
done
if [[ -n $MAC ]]; then
  PROFILE="orbit Mac App Store"
  DESTINATION="generic/platform=macOS,variant=Mac Catalyst"
  INSTALLER=$(security find-identity -v "$KEYCHAIN" | awk '/Mac Developer Installer|Mac Installer Distribution/ {print $2; exit}')
  [[ -n $INSTALLER ]] || { echo "no Mac installer identity in $KEYCHAIN"; exit 1 }
  INSTALLER_KEY="<key>installerSigningCertificate</key><string>$INSTALLER</string>"
  KIND=pkg TYPE=macos
else
  PROFILE="orbit App Store"
  DESTINATION="generic/platform=iOS"
  INSTALLER_KEY=
  KIND=ipa TYPE=ios
fi
ROOT=${0:A:h:h}
BUILD=$ROOT/build/testflight${MAC:+-mac}
cd "$ROOT"
xcodegen -q
rm -rf "$BUILD"
mkdir -p "$BUILD"
NUMBER=${BUILD_NUMBER:-$(git rev-list --count HEAD)}
AUTH=(-allowProvisioningUpdates -authenticationKeyPath "$KEY" -authenticationKeyID $KEY_ID -authenticationKeyIssuerID $ISSUER)

echo "==> archive, build $NUMBER"
xcodebuild archive -quiet -project Orbit.xcodeproj -scheme Orbit -configuration Release \
  -destination "$DESTINATION" -archivePath "$BUILD/Orbit.xcarchive" -derivedDataPath "$BUILD/dd" \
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
    $INSTALLER_KEY
    <key>provisioningProfiles</key>
    <dict><key>$APP_ID</key><string>$PROFILE</string></dict>
    <key>destination</key><string>export</string>
    <key>uploadSymbols</key><true/>
    <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
EOF
echo "==> export .$KIND"
# /usr/bin first: Homebrew's rsync in PATH breaks the IPA step ("--extended-attributes: unknown option").
PATH="/usr/bin:$PATH" xcodebuild -exportArchive -quiet -archivePath "$BUILD/Orbit.xcarchive" -exportPath "$BUILD/export" \
  -exportOptionsPlist "$BUILD/ExportOptions.plist"
PACKAGE=$(find "$BUILD/export" -maxdepth 1 -name "*.$KIND" | head -1)
ls -lh "$PACKAGE"
[[ -n $MAC ]] && pkgutil --check-signature "$PACKAGE" | grep -E "Status|Installer" || codesign -dvv "$PACKAGE" 2>&1 | grep -E "Authority=Apple Distribution" || true
[[ -z $UPLOAD ]] && { echo "BUILT $PACKAGE (build $NUMBER), not uploaded"; exit 0 }
echo "==> upload"
xcrun altool --upload-package "$PACKAGE" --type $TYPE --api-key $KEY_ID --api-issuer $ISSUER
echo "UPLOADED build $NUMBER"
