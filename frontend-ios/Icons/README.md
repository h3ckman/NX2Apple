# The iPhone app's icons

The player picks one of these in Settings > Appearance, on the iPhone or on the Mac. `icons.json` lists them in the order both apps show. The first one, `AppIcon`, is the default. It is edited in Icon Composer as [`AppIcon.icon`](../AppIcon.icon). Every other icon is made from one drawing in this folder.

## Add an icon

1. Save the drawing here as `<Name>.svg`. The name has only letters and digits.
2. Add `<Name>` to `icons.json` with its title in every language of [`frontend/l10n`](../../frontend/l10n).
3. Run `python3 tools/app_icons.py` on a Mac with Xcode 26 or later, look at the preview it draws and commit everything it wrote.

To change an icon, edit its drawing and run the same command. To remove one, delete its drawing and its entry and run it again. A player who had chosen it gets the default icon.

After adding or removing one, run `xcodegen generate --spec frontend-ios/Demo/project.yml` too. The demo app's Xcode project names each icon.

Do not edit what the command writes: the `.icon` folders and `previews.json` here, the previews in [`Sources/ShellUI/Resources/Icons`](../Sources/ShellUI/Resources/Icons) and the list in [`BuiltInIcons.swift`](../LauncherTheme/Sources/LauncherTheme/BuiltInIcons.swift). `python3 tools/app_icons.py --check` fails when they are out of date, and [`tools/tests/test_app_icons.py`](../../tools/tests/test_app_icons.py) runs it.

## The drawing

- A square `viewBox`. The art stays clear of the edges, because iOS rounds the corners.
- The first shape is the background. Its fill is one color, or a `linearGradient` with two stops for the top and the bottom.
- Every other top-level shape or group is one layer of glass, from back to front. Each has its own `id` in small letters. Parts of one color belong in one shape, or a seam shows between them.
- `data-tint` is the layer's gray in iOS's tinted and clear looks, from 0 (black) to 1 (white). Give neighbors different values, or they run together.
- Only shapes. Turn text into outlines, and do not embed pictures.
- Generic gaming things only. No console maker's controller, button symbols, logo or character.
