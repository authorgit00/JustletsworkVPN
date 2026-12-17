#!/usr/bin/env bash
# Compatible with macOS Bash 3.2. Run separately for each architecture.
set -euo pipefail
cd "$(dirname "$0")/.."
release_arch="${1:-}"
case "$release_arch" in
  macos-arm64|macos-x64) ;;
  *) echo "Usage: $0 macos-arm64|macos-x64" >&2; exit 64 ;;
esac
app_path="dist/WorkVPN.app"
background_path="build_tools/dmg/background_dmg_panels.tiff"
final_dmg="release/WorkVPN-${release_arch}.dmg"
volume_name=WorkVPN
mount_point="/Volumes/$volume_name"
[[ -d "$app_path" ]] || { echo "Missing $app_path" >&2; exit 66; }
[[ -f "$background_path" ]] || { echo "Missing $background_path" >&2; exit 66; }
mkdir -p build release
work="$(mktemp -d "$PWD/build/dmg-${release_arch}.XXXXXXXX")"
stage="$work/stage"
rw="$work/WorkVPN.rw.dmg"
out="$work/WorkVPN.dmg"
mounted=0
cleanup() {
  if [[ "$mounted" == 1 ]]; then
    if ! hdiutil detach "$mount_point"; then
      echo "Image may still be mounted. Preserving $work" >&2
      return 0
    fi
  fi
  rm -rf "$work"
}
trap cleanup EXIT
mkdir -p "$stage/.background"
ditto "$app_path" "$stage/WorkVPN.app"
cp "$background_path" "$stage/.background/background.tiff"
ln -s /Applications "$stage/Applications"

plain_dmg() {
  echo "::warning::Using direct compressed DMG creation without Finder layout."
  rm -f "$out"
  hdiutil create -volname "$volume_name" -srcfolder "$stage" -fs HFS+ \
    -format UDZO -imagekey zlib-level=9 -ov "$out"
}

if [[ -e "$mount_point" ]]; then
  # Never unmount or customize someone else's WorkVPN volume.
  plain_dmg
else
  hdiutil create -volname "$volume_name" -srcfolder "$stage" -fs HFS+ \
    -fsargs "-c c=64,a=16,e=16" -format UDRW -ov "$rw"
  hdiutil attach -readwrite -noverify -noautoopen -nobrowse -mountpoint "$mount_point" "$rw"
  mounted=1
  if ! osascript <<'OSA'
tell application "Finder"
  tell disk "WorkVPN"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {100, 100, 720, 520}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 92
    set background picture of viewOptions to file ".background:background.tiff"
    set position of item "WorkVPN.app" of container window to {130, 215}
    set position of item "Applications" of container window to {475, 215}
    close
    open
    update without registering applications
    delay 1
    close
  end tell
end tell
OSA
  then
    echo "::warning::Finder layout could not be fully applied."
  fi
  sync
  for attempt in 1 2 3 4 5; do
    echo "Detach attempt $attempt/5"
    if hdiutil detach "$mount_point"; then
      mounted=0
      break
    fi
    if [[ "$attempt" != 5 ]]; then sleep 3; fi
  done
  if [[ "$mounted" == 1 ]]; then
    echo "::error::Could not detach $mount_point. Refusing to convert a mounted image." >&2
    exit 1
  fi
  sleep 3
  converted=0
  for attempt in 1 2 3 4 5; do
    echo "Convert attempt $attempt/5"
    rm -f "$out"
    if hdiutil convert "$rw" -format UDZO -imagekey zlib-level=9 -ov -o "$out"; then
      converted=1
      break
    fi
    if [[ "$attempt" != 5 ]]; then sleep 5; fi
  done
  if [[ "$converted" == 0 ]]; then plain_dmg; fi
fi
test -s "$out"
hdiutil verify "$out"
mv -f "$out" "$final_dmg"
echo "Release: $final_dmg"
