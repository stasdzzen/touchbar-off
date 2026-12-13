#!/bin/sh
set -eu
cd -- "$(dirname -- "$0")/.."
./prepare-sparkle.sh
work=$(mktemp -d "$PWD/build/update-test.XXXXXX")
echo "$work"
app="$work/UpdateTest.app"
plist="$app/Contents/Info.plist"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks" "$work/web"
ditto build/sparkle/Sparkle.framework "$app/Contents/Frameworks/Sparkle.framework"
cp -R en.lproj ru.lproj "$app/Contents/Resources/"
cp Info.plist "$plist"
xcrun clang -Os -Wall -Wextra -Werror -fobjc-arc -Fbuild/sparkle -framework Sparkle -Wl,-rpath,@executable_path/../Frameworks -framework Cocoa -framework ServiceManagement -framework ApplicationServices tests/update-smoke.m KeyboardLock.m -o "$app/Contents/MacOS/TouchBarApp"
umask 077
# A fresh test-only key, never the release identity.
cat > "$work/key.swift" <<'SWIFT'
import Foundation
import CryptoKit
let key = Curve25519.Signing.PrivateKey()
try key.rawRepresentation.base64EncodedString().write(toFile:CommandLine.arguments[1],atomically:true,encoding:.utf8)
print(key.publicKey.rawRepresentation.base64EncodedString())
SWIFT
xcrun swiftc "$work/key.swift" -o "$work/key"
"$work/key" "$work/test.key" > "$work/public"
python3 -u -m http.server 18743 --bind 127.0.0.1 --directory "$work/web" > "$work/server.log" 2>&1 &
server=$!
trap 'kill "$server" 2>/dev/null || true; unlink "$work/test.key"' EXIT
base=http://127.0.0.1:18743
plutil -replace CFBundleIdentifier -string "local.maccleanup.test.$(basename "$work")" "$plist"
plutil -replace CFBundleName -string UpdateTest "$plist"
plutil -replace CFBundleDisplayName -string UpdateTest "$plist"
plutil -replace SUFeedURL -string "$base/appcast.xml" "$plist"
plutil -replace SUPublicEDKey -string "$(cat "$work/public")" "$plist"
plutil -replace CFBundleVersion -string 15 "$plist"
plutil -replace CFBundleShortVersionString -string 2.0.1 "$plist"
codesign --force --sign - "$app"
ditto -c -k --norsrc --noextattr --noqtn --keepParent "$app" "$work/web/test.zip"
sig=$(build/sparkle/bin/sign_update -f "$work/test.key" "$work/web/test.zip")
cat > "$work/web/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><title>Test</title><item>
<title>Test 2.0.1</title><sparkle:version>15</sparkle:version><sparkle:shortVersionString>2.0.1</sparkle:shortVersionString>
<description sparkle:descriptionFormat="plain-text">Local installation test</description>
<enclosure url="$base/test.zip" type="application/octet-stream" $sig/>
</item></channel></rss>
XML
build/sparkle/bin/sign_update -f "$work/test.key" "$work/web/appcast.xml"
plutil -replace CFBundleIdentifier -string "local.maccleanup.test.$(basename "$work")" "$plist"
plutil -replace CFBundleVersion -string 14 "$plist"
plutil -replace CFBundleShortVersionString -string 2.0.0 "$plist"
codesign --force --sign - "$app"
kill -0 "$server"
"$app/Contents/MacOS/TouchBarApp" >"$work/app.log" 2>&1 &
pid=$!
for i in $(seq 1 50); do
    if [ -f "$work/restarted" ]; then
        test "$(cat "$work/restarted")" = 15
        test "$(plutil -extract CFBundleVersion raw "$plist")" = 15
        test "$(plutil -extract CFBundleIdentifier raw "$plist")" = "local.maccleanup.test.$(basename "$work")"
        codesign --verify --deep --strict "$app"
        echo "OK: Sparkle 14 -> 15, signed download, installation, relaunch"
        exit 0
    fi
    sleep 1
done
kill "$pid" 2>/dev/null || true
tail -20 "$work/app.log"
exit 1
