#!/bin/bash
# Run independently of the old menu bar process. Only a checked local build gets here.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
unset CDPATH
umask 077
folder="$HOME/Applications/Bambu Control"
files="$folder/Files"
target="$folder/Bambu Control.app"
stage="$1"
parent="$2"
fail() {
    printf 'Bambu Control — %s\n' "$1" >&2
    if [[ "$parent" != 0 ]]; then
        osascript -e 'display alert "Bambu Control could not finish the update" message "See the update log in Applications → Bambu Control → Files for details." as warning' || true
    fi
    exit 1
}
[[ "$parent" =~ ^[0-9]+$ && "$stage" == "$files/".install.* && "${stage##*/}" =~ ^\.install\.[A-Za-z0-9-]{8,36}$ && "${stage%/*}" == "$files" ]] || fail 'Invalid installation location.'
for path in "$HOME/Applications" "$folder" "$files" "$files/Backups" "$stage" "$stage/Ready" "$stage/Source.zip" "$target" "$files/Source.zip"; do
    [[ ! -L "$path" ]] || fail "Unexpected symbolic link at $path."
done
[[ -O "$stage" && -d "$stage/Ready" && -f "$stage/Source.zip" ]] || fail 'The build is incomplete.'
cd "$folder"
if [[ "$parent" != 0 ]]; then
    for ((i = 0; i < 60; i++)); do
        if ! kill -0 "$parent" 2>/dev/null; then break; fi
        sleep 1
    done
fi
if pgrep -x -u "$(id -u)" BambuControl >/dev/null; then fail 'Quit Bambu Control before installing.'; fi
# Acquire the lock only for the short swap and launch. Never remove another installer's files.
mkdir "$files/.installing" || fail 'Another installation is in progress.'
cleanup() {
    rmdir "$files/.installing" || true
    if [[ "$parent" != 0 && ! -e "$stage/Previous" && ! -e "$stage/OldSource.zip" ]]; then
        rm -rf -- "$stage"
    fi
}
trap cleanup EXIT
# Recheck under the lock in case another installation completed during the build.
marker="$target/Contents/Resources/AppUpdateKeys.json"
if [[ -e "$marker" || -L "$marker" ]]; then
    fail 'A private copy of Bambu Control is installed. Update it from within that app. The public installer will not replace it.'
fi
app_id() { plutil -extract CFBundleIdentifier raw -o - "$1/Contents/Info.plist"; }
build_id() { plutil -extract CFBundleVersion raw -o - "$1/Contents/Info.plist"; }
[[ "$(app_id "$stage/Ready")" == local.BambuControl ]] || fail 'Unexpected application.'
build="$(build_id "$stage/Ready")"
[[ "$build" =~ ^[1-9][0-9]*$ ]] || fail 'Invalid build number.'
mkdir -p "$files/Backups"
if [[ -e "$target" ]]; then
    [[ -d "$target" && -O "$target" && "$(app_id "$target")" == local.BambuControl ]] || fail "Another file occupies $target."
    old="$(build_id "$target")"
    [[ "$old" =~ ^[1-9][0-9]*$ && "$old" -le "$build" ]] || fail 'A newer version is already installed.'
    [[ "$parent" == 0 || "$build" -gt "$old" ]] || fail 'This update is already installed.'
    backup="$(mktemp -d "$files/Backups/Build-$old.XXXXXXXX")"
    ditto -ck --keepParent "$target" "$backup/Bambu Control.zip"
    unzip -tqq "$backup/Bambu Control.zip"
    unzip -p "$backup/Bambu Control.zip" 'Bambu Control.app/Contents/MacOS/BambuControl' | cmp -s - "$target/Contents/MacOS/BambuControl" || fail 'Could not verify the backup.'
    if [[ -f "$files/Source.zip" ]]; then cp -p "$files/Source.zip" "$backup/Source.zip"; fi
elif [[ -e "$files/Source.zip" ]]; then
    fail "Found unexpected source files in $files."
fi
# Keep the old bundle close by until the new menu item is confirmed.
rollback() {
    if [[ -e "$target" ]]; then mv "$target" "$stage/Failed"; fi
    if [[ -d "$stage/Previous" ]]; then mv "$stage/Previous" "$target"; fi
    if [[ -f "$files/Source.zip" && ! -f "$stage/Source.zip" ]]; then mv "$files/Source.zip" "$stage/Source.zip"; fi
    if [[ -f "$stage/OldSource.zip" ]]; then mv "$stage/OldSource.zip" "$files/Source.zip"; fi
    if [[ -d "$target" ]]; then open "$target" || true; fi
    fail 'Installation failed. The previous version was preserved.'
}
if [[ -d "$target" ]]; then mv "$target" "$stage/Previous"; fi
if [[ -f "$files/Source.zip" ]]; then mv "$files/Source.zip" "$stage/OldSource.zip" || rollback; fi
mv "$stage/Ready" "$target" || rollback
mv "$stage/Source.zip" "$files/Source.zip" || rollback
codesign --verify --strict "$target" || rollback
started="$(date +%s)"
open "$target" || rollback
for ((attempt = 1; attempt <= 30; attempt++)); do
    sleep 1
    ready="$(defaults read local.BambuControl LastMenuReady 2>/dev/null || echo 0)"
    launched="$(defaults read local.BambuControl LastMenuBuild 2>/dev/null || echo 0)"
    if [[ "$ready" =~ ^[0-9]+$ && "$ready" -ge "$started" && "$launched" == "$build" ]] && pgrep -x -u "$(id -u)" BambuControl >/dev/null; then
        echo "Installed $target"
        # Previous versions are already preserved as verified ZIP backups.
        if [[ -d "$stage/Previous" ]]; then mv "$stage/Previous" "$stage/Saved"; fi
        if [[ -f "$stage/OldSource.zip" ]]; then mv "$stage/OldSource.zip" "$stage/SavedSource.zip"; fi
        echo 'Bambu Control is ready in the menu bar.'
        exit 0
    fi
done
if ! pgrep -x -u "$(id -u)" BambuControl >/dev/null; then rollback; fi
fail 'The updated application is running but the menu item could not be confirmed. The backup is preserved.'
