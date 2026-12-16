# Grain

Grain is a native SwiftUI and AppKit wallpaper editor for macOS 15 or later.
Run commands from the repository root. These guidelines apply to the whole project.

## Build and verify

Use Xcode with the macOS SDK and a Metal-capable Mac.

```sh
xcodebuild -project Grain.xcodeproj -scheme Grain -configuration Release -derivedDataPath .build build
open .build/Build/Products/Release/Grain.app
```

For UI tests, build Debug with PRODUCT_BUNDLE_IDENTIFIER=com.foxonwave.grain.preview
to isolate preferences. Avoid changing the user's wallpaper during tests.
Check the affected flows, including relaunch for persisted settings. Report
what was verified and any untested behavior.

## Project map

- Grain/GrainApp.swift owns the scene, inspector, preview and commands.
- Grain/Wallpaper.swift defines palettes, presets and saved models. Keep
  previous favorites and preferences readable when changing storage.
- Grain/WallpaperLibrary.swift contains thumbnails and HSL controls.
- Grain/WallpaperRenderer.swift and Grain/Wallpaper.metal share a parameter
  layout. Keep both in sync. The app loads Metal source from its bundle.
  Check preview and PNG output after changing the renderer.
- Grain/DesktopWallpaper.swift manages playback and desktop snapshots.
  Grain/WallpaperSurface.swift displays frames and transitions.
- Register new source and resource files in Grain.xcodeproj. Keep translated
  interface text in separate English and Russian resources.

## Conventions

Keep the preview visible across inspector tabs. Derive controls from the
active palette and check contrast in both appearances. Prefer native controls
and SF Symbols. Do not add code comments or emoji. Use a hyphen instead of
an em dash. Preserve the MIT attribution in LICENSE-Omarchy.txt.
Keep build output, personal settings and signing keys out of Git.

## Commits

Use one atomic commit per change. Review git diff --cached and run
git diff --cached --check. Use an English type(scope): title of up to
50 characters and a body wrapped at 72 characters. When asked to push
each change, push to the current upstream before starting the next one.

## Release checks

Grain/Updates.swift reads GitHub Releases and the changelog for the
release tag. Test the checker with mocked responses after resolving
Sparkle through Xcode.

```sh
frameworks="$PWD/.build/SourcePackages/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64"
swiftc -enable-bare-slash-regex -F "$frameworks" -Xlinker -rpath -Xlinker "$frameworks" \
  Grain/Localization.swift Grain/Updates.swift Tests/UpdateCheck.swift -o .build/UpdateCheck
.build/UpdateCheck
```

Keep the public key in Grain/Info.plist. Keep the corresponding private
key in the macOS Keychain. Follow README.md when packaging releases.
Only publish a release when explicitly requested.
