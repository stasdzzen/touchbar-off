#!/bin/sh
set -eu
cd -- "$(dirname -- "$0")/.."
./prepare-sparkle.sh
mkdir -p build/tests
xcrun clang -Fbuild/sparkle -framework Sparkle -Wl,-rpath,"$PWD/build/sparkle" -Os -Wall -Wextra -Werror -fobjc-arc -framework Cocoa -framework ServiceManagement -framework ApplicationServices tests/test-app.m KeyboardLock.m -o build/tests/test-app
build/tests/test-app
xcrun clang -Fbuild/sparkle -framework Sparkle -Wl,-rpath,"$PWD/build/sparkle" -Os -Wall -Wextra -Werror -fobjc-arc -framework Cocoa -framework ServiceManagement -framework ApplicationServices tests/test-menu.m KeyboardLock.m -o build/tests/test-menu
test_bundle="build/tests/MenuTests.app/Contents"
mkdir -p "$test_bundle/MacOS" "$test_bundle/Resources"
cp build/tests/test-menu "$test_bundle/MacOS/"
cp assets/mac-cleanup.png "$test_bundle/Resources/AppIcon.png"
cp -R en.lproj ru.lproj "$test_bundle/Resources/"
plutil -lint en.lproj/*.strings ru.lproj/*.strings
plutil -replace CFBundleIdentifier -string local.maccleanup.menutests -o "$test_bundle/Info.plist" Info.plist
plutil -replace CFBundleExecutable -string test-menu "$test_bundle/Info.plist"
for lang in en ru; do
    "$test_bundle/MacOS/test-menu" -AppleLanguages "($lang)" -TestLanguage "$lang"
done
xcrun clang -Fbuild/sparkle -framework Sparkle -Wl,-rpath,"$PWD/build/sparkle" -Os -Wall -Wextra -Werror -fobjc-arc -framework Cocoa -framework ServiceManagement -framework ApplicationServices tests/test-keyboard.m KeyboardLock.m -o build/tests/test-keyboard
build/tests/test-keyboard
plutil -lint Info.plist
sh -n build.sh build-app.sh package.sh tests/run.sh
xcrun swiftc -target arm64-apple-macos13.0 -module-cache-path build/modules Storage.swift tests/StorageTests.swift -o build/storage-tests
build/storage-tests
