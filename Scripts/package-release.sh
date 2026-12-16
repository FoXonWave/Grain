set -euo pipefail

app="${1:-.build/Build/Products/Release/Grain.app}"
tools=".build/SourcePackages/artifacts/sparkle/Sparkle/bin"
info="$app/Contents/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw "$info")
identifier=$(plutil -extract CFBundleIdentifier raw "$info")
test "$identifier" = com.foxonwave.grain
test "$(plutil -extract SUPublicEDKey raw "$info")" = "$("$tools/generate_keys" --account "$identifier" -p)"
grep -Fqx "## [$version]" CHANGELOG.md
codesign --verify --deep --strict "$app"
output=$(mktemp -d ".build/release-$version.XXXXXX")
.build/dmgenv/bin/dmgbuild -s Scripts/dmg-settings.py -D "app=$app" Grain "$output/Grain.dmg"
hdiutil verify "$output/Grain.dmg"
mount=$(mktemp -d "$PWD/.build/verify.XXXXXX")
hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$output/Grain.dmg"
trap 'hdiutil detach "$mount"' EXIT
test "$(readlink "$mount/Applications")" = /Applications
codesign --verify --deep --strict "$mount/Grain.app"
hdiutil detach "$mount"
trap - EXIT
"$tools/generate_appcast" --account "$identifier" \
    --download-url-prefix "https://github.com/FoXonWave/Grain/releases/download/v$version/" "$output"
test -s "$output/appcast.xml"
grep -Fq "releases/download/v$version/Grain.dmg" "$output/appcast.xml"
grep -q 'sparkle:edSignature=' "$output/appcast.xml"
grep -q 'sparkle:bundleIdentifier' "$output/appcast.xml"
printf 'Release v%s\n%s/Grain.dmg\n%s/appcast.xml\n' "$version" "$output" "$output"
