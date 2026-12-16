# Changelog

## [1.0.1]

- Restored a separate, compact editor header below the macOS window controls. The appearance and language buttons now fit even at the minimum window width.
- Fixed manual hour selection in Time. Turning off Automatic time hides Hour offset and uses the selected hour directly. Switching back restores the saved offset.
- Added a drag-and-drop disk image. Open Grain.dmg and drag Grain to Applications.
- Added support for signed DMG updates in the built-in updater. When upgrading from v1.0, quit Grain and replace the old copy manually this once.

## [1.0]

Grain is a native wallpaper editor for macOS 15 and later. Create a textured gradient, preview it at your chosen aspect ratio and use it as a static or animated desktop background.

### Editor and preview

- Preview changes in real time with Metal rendering and smooth transitions between compositions.
- Keep the preview visible while switching between Editor, Preset and Favorites. The compact title bar puts generation, favorites, language and appearance beside the window controls.
- Generate new colors, new parameters or both. Enter a seed to reproduce a composition or shuffle the layout without changing the palette.
- Adjust chaos and grain intensity. Advanced controls include grain size, density, variance, black level, gamma and white level.

### Palettes and presets

- Edit two to six colors. Reorder swatches, enter HEX values, adjust HSL, open the macOS color picker or import a Coolors URL or list of colors.
- Build a five-color palette from two points on a color wheel. Adjust brightness and saturation independently for each point. The other markers glide into place when you release a point.
- Browse 65 static presets and two dynamic options across Dynamic, Colors, Holidays, Seasons, Time and Pantone Year.
- Try nine holiday palettes, four seasons, eleven times of day and 28 palettes inspired by Pantone Colors of the Year from 2000 through 2027.
- Match the macOS accent or use Time to follow 24 hourly palettes. Choose an hour manually or shift the system time by up to 12 hours in either direction.

### Favorites and desktop

- Save favorites with editable English names suggested from their colors. Reopen them from thumbnails or remove them from the context menu.
- Rotate all favorites or a selected subset in order or at random. Switch on screen lock or set an interval from one minute to 24 hours.
- Apply a wallpaper once or enable Auto to follow edits. For animated wallpapers, adjust speed from 0.2× to 3× and set a target of 1 to 120 frames per second.
- Keep wallpapers running when the editor closes. Use the menu bar to reopen Grain, hide its wallpaper or quit. Grain periodically saves a static desktop snapshot during playback.

### Export and preferences

- Export the current frame as an sRGB PNG with Command-S. Choose a desktop, ultrawide, phone or tablet size, swap dimensions or enter up to 8192 pixels per side.
- Switch between English and Russian. Follow the system appearance or choose light or dark. Control accents adapt to the palette.
- Restore saved edits, export size, favorites and playback preferences on launch.
- Check GitHub Releases at startup or manually, read release notes, skip a version and install signed updates through Sparkle.
