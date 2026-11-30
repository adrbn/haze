#!/bin/bash
# Publishes Haze Remote so the iPhone installs it from anywhere (itms-services
# over HTTPS on the tailnet). Only Tailscale needs to be on on the phone.
#
# Local settings in scripts/ota.env (gitignored):
#   HAZE_OTA_HOST  tailnet name of the serving machine (e.g. server.example.ts.net)
#   HAZE_OTA_SSH   ssh target for it (e.g. root@server.example.ts.net)
#   HAZE_OTA_DIR   served directory on it (default /opt/haze-ota)
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f scripts/ota.env ] && . scripts/ota.env
HOST="${HAZE_OTA_HOST:?set HAZE_OTA_HOST in scripts/ota.env}"
TARGET="${HAZE_OTA_SSH:?set HAZE_OTA_SSH in scripts/ota.env}"
DIR="${HAZE_OTA_DIR:-/opt/haze-ota}"
BASE="https://$HOST/haze"
# Team = the one in the distribution certificate (an Apple Development cert
# carries the person's ID instead). Signed with the team's wildcard profile, so
# no Xcode account is needed; the phone must be registered on that profile.
TEAM="${HAZE_TEAM:-$(security find-identity -v -p codesigning | grep -m1 "Developer ID Application" \
       | sed -n 's/.*(\([A-Z0-9]\{10\}\))".*/\1/p')}"
[ -n "$TEAM" ] || { echo "Set HAZE_TEAM in scripts/ota.env." >&2; exit 1; }
PROFILE="${HAZE_PROFILE:-iOS Team Provisioning Profile: *}"

WORK="${TMPDIR:-/tmp}/haze-ota"
ARCHIVE="$WORK/HazeRemote.xcarchive"; EXPORT="$WORK/export"
rm -rf "$WORK"; mkdir -p "$EXPORT"
xcodegen generate -q

# Xcode-managed profiles can't be used by xcodebuild without an account, so
# build unsigned and sign the .app ourselves with the wildcard profile.
PROFILE_FILE=$(grep -lF "<string>$PROFILE</string>" \
  ~/Library/Developer/Xcode/UserData/Provisioning\ Profiles/*.mobileprovision | head -1)
[ -n "$PROFILE_FILE" ] || { echo "Profile '$PROFILE' not found." >&2; exit 1; }
IDENTITY=$(security find-identity -v -p codesigning | grep "Apple Development" | grep -v REVOKED \
  | head -1 | awk '{print $2}')

echo "→ build (team $TEAM)"
xcodebuild archive -quiet -project Haze.xcodeproj -scheme HazeRemote \
  -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" CODE_SIGNING_ALLOWED=NO
APP="$EXPORT/Payload/HazeRemote.app"
mkdir -p "$EXPORT/Payload"; cp -R "$ARCHIVE/Products/Applications/HazeRemote.app" "$APP"
cp "$PROFILE_FILE" "$APP/embedded.mobileprovision"
cat > "$WORK/ent.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>application-identifier</key><string>$TEAM.com.adrbn.haze.remote</string>
  <key>com.apple.developer.team-identifier</key><string>$TEAM</string>
  <key>keychain-access-groups</key><array><string>$TEAM.com.adrbn.haze.remote</string></array>
  <key>get-task-allow</key><true/>
</dict></plist>
PLIST
echo "→ sign"
codesign --force --sign "$IDENTITY" --entitlements "$WORK/ent.plist" "$APP"
(cd "$EXPORT" && zip -qry HazeRemote.ipa Payload)
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Info.plist")
cat > "$EXPORT/manifest.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>items</key><array><dict>
  <key>assets</key><array>
    <dict><key>kind</key><string>software-package</string><key>url</key><string>$BASE/HazeRemote.ipa</string></dict>
    <dict><key>kind</key><string>display-image</string><key>url</key><string>$BASE/icon-57.png</string></dict>
    <dict><key>kind</key><string>full-size-image</string><key>url</key><string>$BASE/icon-512.png</string></dict>
  </array>
  <key>metadata</key><dict>
    <key>bundle-identifier</key><string>com.adrbn.haze.remote</string>
    <key>bundle-version</key><string>$VERSION</string>
    <key>kind</key><string>software</string>
    <key>title</key><string>Haze</string>
  </dict>
</dict></array></dict></plist>
PLIST

ICON=Sources/HazeRemote/Assets.xcassets/AppIcon.appiconset/icon.png
sips -Z 512 "$ICON" --out "$EXPORT/icon-512.png" >/dev/null
sips -Z 57 "$ICON" --out "$EXPORT/icon-57.png" >/dev/null
cat > "$EXPORT/index.html" <<HTML
<!doctype html><html lang="fr"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>Haze Remote</title>
<style>:root{color-scheme:dark}body{background:#0b0b10;color:#fff;font:17px/1.5 -apple-system,sans-serif;
margin:0;min-height:100vh;display:grid;place-content:center;gap:22px;text-align:center}
img{width:96px;height:96px;border-radius:22px;justify-self:center}
a{padding:14px 30px;border-radius:99px;background:#fff;color:#000;text-decoration:none;font-weight:600}
p{color:#888;margin:0;font-size:15px}</style>
<img src="icon-512.png" alt=""><div><strong>Haze Remote</strong><p>$(date '+%d/%m %H:%M')</p></div>
<a href="itms-services://?action=download-manifest&amp;url=$BASE/manifest.plist">Installer</a></html>
HTML

echo "→ upload to $TARGET:$DIR"
ssh -o ConnectTimeout=20 "$TARGET" "mkdir -p '$DIR'"
scp -q "$EXPORT"/{HazeRemote.ipa,manifest.plist,icon-512.png,icon-57.png,index.html} "$TARGET:$DIR/"
ssh "$TARGET" "tailscale serve --bg --set-path /haze '$DIR'" >/dev/null
code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 30 "$BASE/manifest.plist")
[ "$code" = 200 ] || { echo "FAILED: manifest answers $code" >&2; exit 1; }
echo "Haze Remote published — $BASE/"
