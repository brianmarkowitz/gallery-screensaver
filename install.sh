#!/bin/bash
# Install for the current user only. Do not change the user's active screen saver.
set -euo pipefail
cd "$(dirname "$0")"
if [[ $EUID == 0 ]]; then echo "Run this as your normal macOS account." >&2; exit 1; fi
if [[ $# -gt 1 || ($# -eq 1 && $1 != --no-open) ]]; then echo "Usage: ./install.sh [--no-open]" >&2; exit 1; fi
umask 077
app="$HOME/Applications/Gallery Settings.app"
saver="$HOME/Library/Screen Savers/Gallery.saver"
cache="$HOME/Pictures/Gallery Screen Saver"
label=io.github.brianmarkowitz.gallery.sync
job="$HOME/Library/LaunchAgents/$label.plist"
domain="gui/$(id -u)"
for path in "$app" "$saver"; do
    bundle="build/$(basename "$path")"
    if [[ ! -d "$bundle" ]]; then echo "Run ./build.sh first." >&2; exit 1; fi
    codesign --verify --strict "$bundle"
    if [[ -e "$path" ]]; then
        old=$(plutil -extract CFBundleIdentifier raw "$path/Contents/Info.plist" || true)
        new=$(plutil -extract CFBundleIdentifier raw "$bundle/Contents/Info.plist")
        if [[ $old != "$new" ]]; then echo "An unrelated installation exists at $path. Move it before installing." >&2; exit 1; fi
    fi
done
if [[ -L "$cache" || (-e "$cache" && ! -f "$cache/.gallery-cache") ]]; then
    echo "The cache path is already in use: $cache" >&2; exit 1
fi
mkdir -p "$HOME/Applications" "$HOME/Library/Screen Savers" "$HOME/Library/LaunchAgents" "$cache"
touch "$cache/.gallery-cache"
stage=$(mktemp -d "$HOME/Library/.Gallery-install.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
ditto "build/Gallery Settings.app" "$stage/app"
ditto "build/Gallery.saver" "$stage/saver"
plist="$stage/agent.plist"
plutil -create xml1 "$plist"
plutil -insert Label -string "$label" "$plist"
plutil -insert ProgramArguments -json '["--sync"]'  "$plist"
plutil -insert ProgramArguments.0 -string "$app/Contents/MacOS/GallerySettings" "$plist"
plutil -insert StartInterval -integer 600 "$plist"
plutil -insert RunAtLoad -bool YES "$plist"
plutil -insert ProcessType -string Background "$plist"
plutil -lint "$plist"
launchctl bootout "$domain/$label" 2>/dev/null || true
replace() {
    if [[ -e "$2" ]]; then mv "$2" "$1.old"; fi
    if ! mv "$1" "$2"; then
        if [[ -e "$1.old" ]]; then mv "$1.old" "$2"; fi
        return 1
    fi
}
replace "$stage/app" "$app"
replace "$stage/saver" "$saver"
install -m 600 "$plist" "$job"
launchctl bootstrap "$domain" "$job"
echo "Gallery installed. Choose photos in Gallery Settings and select Gallery in System Settings."
if [[ $# == 0 ]]; then open "$app"; fi
