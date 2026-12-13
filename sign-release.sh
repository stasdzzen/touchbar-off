#!/bin/sh
# Sign only the already packaged arm64 release. Never export the signing key.
set -eu
cd -- "$(dirname -- "$0")"
./prepare-sparkle.sh
account=local.touchbaroff.menubar
bin=build/sparkle/bin
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
build=$(plutil -extract CFBundleVersion raw Info.plist)
archive="Mac-Cleanup-$version-arm64.zip"
feed=dist/appcast.xml
test "$("$bin/generate_keys" --account "$account" -p)" = "$(plutil -extract SUPublicEDKey raw Info.plist)"
(cd dist && shasum -a 256 -c "$archive.sha256")
echo "Подпись ZIP"
signature=$("$bin/sign_update" --account "$account" -p "dist/$archive") || { printf "%s\n" "$signature" >&2; exit 1; }
"$bin/sign_update" --account "$account" --verify "dist/$archive" "$signature"
length=$(stat -f %z "dist/$archive")
cat > "$feed" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Mac Cleanup</title>
    <item>
      <title>Mac Cleanup $version</title>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
      <description xml:lang="en" sparkle:descriptionFormat="plain-text">Setup now checks Accessibility. Disk Cleanup adds local scans for large files, duplicates, caches and app data. If Accessibility is already on but cleaning fails, choose Restore Access… and grant access again.</description>
      <description xml:lang="ru" sparkle:descriptionFormat="plain-text">При первом запуске проверьте доступ. В разделе «Очистка диска» можно найти большие файлы, дубликаты, кеши и остатки приложений. Если доступ включён, а чистка не работает, нажмите «Восстановить доступ…» и разрешите доступ заново.</description>
      <enclosure url="https://github.com/stasdzzen/touchbar-off/releases/download/v$version/$archive" sparkle:edSignature="$signature" length="$length" type="application/octet-stream"/>
    </item>
  </channel>
</rss>
XML
"$bin/sign_update" --account "$account" "$feed"
"$bin/sign_update" --account "$account" --verify "$feed"
