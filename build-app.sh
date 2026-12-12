#!/bin/sh
set -eu
cd -- "$(dirname -- "$0")"
./prepare-sparkle.sh
app_bundle="${1:-$PWD/build/Mac Cleanup.app}"
mkdir -p "$app_bundle/Contents/MacOS" "$app_bundle/Contents/Resources" build/icons
xcrun clang -Os -Wall -Wextra -Werror -fobjc-arc -framework Cocoa render-icons.m -o build/render-icons
build/render-icons build/icons
iconutil -c icns build/icons/AppIcon.iconset -o "$app_bundle/Contents/Resources/AppIcon.icns"
cp build/icons/MenuIcon.png build/icons/MenuIcon@2x.png "$app_bundle/Contents/Resources/"
mkdir -p "$app_bundle/Contents/Frameworks"
ditto build/sparkle/Sparkle.framework "$app_bundle/Contents/Frameworks/Sparkle.framework"
cp build/sparkle/LICENSE "$app_bundle/Contents/Resources/Sparkle-LICENSE"
xcrun clang -Fbuild/sparkle -framework Sparkle -Wl,-rpath,@executable_path/../Frameworks -Os -Wall -Wextra -Werror -fobjc-arc -mmacosx-version-min=13.0 -framework Cocoa -framework ServiceManagement -framework ApplicationServices TouchBarApp.m KeyboardLock.m -o "$app_bundle/Contents/MacOS/TouchBarApp"
cp -R en.lproj ru.lproj "$app_bundle/Contents/Resources/"
cp Info.plist "$app_bundle/Contents/Info.plist"
cp LICENSE "$app_bundle/Contents/Resources/LICENSE"
codesign --force --sign - "$app_bundle"
codesign --verify --deep --strict "$app_bundle"
printf 'Готово: %s\n' "$app_bundle"
