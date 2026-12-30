#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
unset CDPATH
umask 077
cd -P -- "$(dirname "$0")/.."

fail() {
    printf 'Bambu Control — %s\n' "$1" >&2
    exit 1
}

mode=${1:---build}
case "$mode" in
    --install) exec /bin/bash "Install Bambu Control.command" ;;
    --build) ;;
    --prepare)
        stage="$(cd -P .. && pwd)"
        [[ "${stage%/*}" == "$HOME/Applications/Bambu Control/Files" &&
           "${stage##*/}" =~ ^\.install\.[A-Za-z0-9-]{8,36}$ &&
           "$PWD" == "$stage/Source" && -O "$stage" &&
           -f "$stage/Source.zip" && ! -L "$stage/Source.zip" ]] || fail 'Invalid installation directory.'
        [[ ! -e "$stage/Ready" && ! -L "$stage/Ready" &&
           ! -e "$stage/Bambu Control.app" && ! -L "$stage/Bambu Control.app" ]] || fail 'This build directory is already in use.'
        ;;
    *) fail 'Use --build or --install.' ;;
esac

[[ "$(uname -s)" == "Darwin" ]] || fail 'Run this installer on your Mac. The app requires AppKit and SwiftUI.'
version="$(sw_vers -productVersion)"
[[ "${version%%.*}" -ge 14 ]] || fail 'This app needs macOS Sonoma 14 or newer.'
if ! xcode-select --print-path >/dev/null 2>&1; then
    printf '%s\n' 'Apple Command Line Tools are needed. Accept the Apple installation prompt and run this file again afterwards.'
    xcode-select --install || true
    exit 1
fi
xcrun --find swift >/dev/null || fail 'Install Apple Command Line Tools 16 or later.'
swift_version="$(xcrun swift --version)"
printf 'macOS %s (%s)\n%s\n' "$version" "$(uname -m)" "$swift_version"
if ! grep -Eq 'Swift version ([6-9]|[1-9][0-9]+)\.' <<< "$swift_version"; then
    fail 'Select Xcode 16 or later, or update Apple Command Line Tools to Swift 6 or later.'
fi
sdk="$(xcrun --sdk macosx --show-sdk-path)"
printf 'Using %s\n' "$sdk"
export MACOSX_DEPLOYMENT_TARGET=14.0

xcrun swift build -c release
binary="$(xcrun swift build -c release --show-bin-path)/BambuControl"
[[ -x "$binary" ]] || fail 'The compiler did not produce an executable.'
platform="$(xcrun --sdk macosx --show-sdk-platform-path 2>/dev/null || true)"
if [[ -n "$platform" && -d "$platform/Developer/Library/Frameworks/XCTest.framework" ]]; then
    xcrun swift test -c release
else
    printf '%s\n' 'XCTest requires full Xcode. Running the bundled offline interface and report checks.'
fi

if [[ "$mode" == --build ]]; then
    mkdir -p build
    stage="$(mktemp -d "$PWD/build/package.XXXXXXXX")"
fi
app="$stage/Bambu Control.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
install -m 755 "$binary" "$contents/MacOS/BambuControl"
install -m 644 Info.plist "$contents/Info.plist"
for file in LICENSE Resources/{AppIcon.icns,Notices.txt,ha-bambulab-LICENSE.txt,hms_en.json,filaments.json}; do
    install -m 644 "$file" "$contents/Resources/"
done
ditto Resources/Certificates "$contents/Resources/Certificates"
plutil -lint "$contents/Info.plist"
codesign --force --timestamp=none --sign - "$app"
codesign --verify --strict --verbose=2 "$app"

# This path exits before starting discovery, opening Keychain or sending any traffic.
"$contents/MacOS/BambuControl" --check-interface "$PWD/Tests/Fixtures"
if [[ "$mode" == --prepare ]]; then
    mv "$app" "$stage/Ready"
else
    ditto -ck --keepParent "$app" "$stage/Bambu Control.zip"
    unzip -tqq "$stage/Bambu Control.zip"
    mv "$app" "$stage/.built"
    mv "$stage/.built/Contents" "$stage/.built/BundleFiles"
    echo "Built $stage/Bambu Control.zip"
fi
