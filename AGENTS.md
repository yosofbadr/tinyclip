# TinyClip

A Mac app, a command and a Raycast extension that make videos small enough to send. The README describes what they do.

## Code

- `Sources/TinyClipCore`: reading, planning and encoding. No interface code.
- `Sources/TinyClipApp`: the windows, the Finder service, `tinyclip://` links and the Shortcuts action.
- `Sources/tinyclip`: the command. `scripts/build-app.sh` puts it in the app at `Contents/Helpers/tinyclip`.
- `raycast`: the extension. It gets forecasts from the command's `--forecast` JSON and converts through `tinyclip://` links, so changing either can break it.

## Commands

- `just setup` installs the extension's packages.
- `just dev` builds the app and opens it.
- `just check` runs what CI runs. It skips every test that converts a video.
- `just check-clips` makes test clips and runs those tests too. It needs ffmpeg. Run it after changing `TinyClipCore` or `Sources/tinyclip`.

Set `TINYCLIP_SHOTS` to a folder when running `swift test` to save pictures of every window. `App/screenshots` shows the same windows as `window-choosing-preview-dark.png` and `window-finished-dark.png`, but with a slow drift across NASA's `art002e014066` photo, saved as ProRes, instead of a test clip.

## Rules

- A converted file must never be over the limit, and the original must never change.
- When you change a service limit in `Destination.swift`, update its source in the comment above it.
- Destination ids are stored in preferences and used in links. Don't rename them.
- `scripts/make-icon.swift` draws the icon. `App/AppIcon.icns`, `App/AppIcon.png` and `raycast/assets/icon.png` are made from it.
