#!/bin/bash
# Install or rebuild the public version from a checkout or an extracted source ZIP.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
unset CDPATH
umask 077
cd -P -- "$(dirname "$0")"
fail() { printf 'Bambu Control — %s\n' "$1" >&2; exit 1; }
[[ $(uname -s) == Darwin ]] || fail "Open this installer on your Mac."
folder="$HOME/Applications/Bambu Control"
marker="$folder/Bambu Control.app/Contents/Resources/AppUpdateKeys.json"
if [[ -e "$marker" || -L "$marker" ]]; then
    fail 'A private copy of Bambu Control is installed. Update it from within that app. The public installer will not replace it.'
fi
[[ -f Package.swift && -f Info.plist && -f scripts/build-mac.sh && -f scripts/finish-install.sh ]] ||
    fail 'Extract the entire source ZIP and run this installer from inside the extracted folder.'
for path in "$HOME/Applications" "$folder" "$folder/Files" "$folder/Files/Backups"; do
    [[ ! -L "$path" ]] || fail "A link was found at $path. No apps were replaced."
    mkdir -p "$path"
done
if pgrep -x -u "$(id -u)" BambuControl >/dev/null; then
    osascript -e 'display dialog "Quit Bambu Control from its menu bar icon. Your printers will keep running. Then click Continue." buttons {"Cancel", "Continue"} default button "Continue" with title "Bambu Control"' >/dev/null
    ! pgrep -x -u "$(id -u)" BambuControl >/dev/null || fail 'Quit Bambu Control before installing.'
fi
stage="$(mktemp -d "$folder/Files/.install.XXXXXXXX")"
cleanup() {
    if [[ ! -e "$stage/Previous" && ! -e "$stage/OldSource.zip" ]]; then
        rm -rf -- "$stage"
    fi
}
trap cleanup EXIT
echo 'Preparing Bambu Control in your Applications folder…'
# Archive a clean, rebuildable source tree. Keep checkout metadata and previous builds out.
inputs=(Package.swift Info.plist LICENSE README.md Compatibility.md 'Install Bambu Control.command'
    scripts/build-mac.sh scripts/finish-install.sh Sources Tests artwork
    Resources/AppIcon.icns Resources/Notices.txt Resources/ha-bambulab-LICENSE.txt
    Resources/hms_en.json Resources/filaments.json Resources/Certificates/*.pem)
if [[ -f .gitignore ]]; then inputs+=(.gitignore); fi
zip -qr "$stage/Source.zip" "${inputs[@]}" -x '*.DS_Store' '*/.env*' '*.key' '*.seed'
unzip -tqq "$stage/Source.zip"
ditto -x -k "$stage/Source.zip" "$stage/Source"
/bin/bash "$stage/Source/scripts/build-mac.sh" --prepare
/bin/bash "$stage/Source/scripts/finish-install.sh" "$stage" 0
