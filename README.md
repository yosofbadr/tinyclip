# TinyClip

A Mac app that makes a video small enough to send.

Right-click a video in Finder, choose **Compress with TinyClip**, and pick where it's going. The smaller copy goes straight to the clipboard. Paste it into your message; the TinyClip window closes itself when you leave it.

![Choosing where a video is going, with a preview of the result](App/screenshots/choose.png)

It knows the limits of email, Discord, WhatsApp, Messenger, Teams, GitHub and Mastodon, and takes any size you type.

## Install

There is no download yet, so you build it yourself. You need macOS 14 or later and Xcode. The Shortcuts action needs Xcode 27; the rest works without it.

```sh
scripts/build-app.sh --install
```

This builds the app and puts it in `~/Applications`, which adds the right-click item. To remove it, delete `~/Applications/TinyClip.app`.

## Other ways to use it

- **Drop a video** on the TinyClip window.
- **Shortcuts** has a Compress Video action that passes on the new file.
- **Raycast**: the extension in [`raycast`](raycast) compresses the videos selected in Finder. It isn't in the Raycast Store yet.
- **Links** open TinyClip with a video: `tinyclip://open?file=/path/to/video.mov` asks where it is going, and `tinyclip://convert?file=/path/to/video.mov&for=discord` starts straight away.
- **The command line**, below.

## Command line

The command is inside the app. Link it into a folder on your `PATH`, such as `~/.local/bin`:

```sh
ln -s ~/Applications/TinyClip.app/Contents/Helpers/tinyclip ~/.local/bin/tinyclip
```

```sh
tinyclip video.mov --for discord              # under Discord's limit, beside the original
tinyclip video.mov --max 25 --output /tmp     # under 25 MB, in another folder
tinyclip video.mov --forecast                 # how it would look at each destination, as JSON
tinyclip video.mov --for email --json         # convert, then print the result as JSON
```

It exits with 0 when done, 1 if a video failed, 2 for wrong usage, and 3 if it stopped because the result would look too bad. `--force` converts anyway. `tinyclip --help` lists every option.

## Where files go

- By default the copy is in `~/Library/Application Support/TinyClip/Temporary`. TinyClip deletes copies older than a day when it opens, and hourly while it is open. Settings can change that to an hour or a week. If you never open it again, the last copies stay there.
- **Keep the smaller file next to the original** saves it there instead and never deletes it. The setting is remembered.
- **Keep File**, on the finished screen, does the same for one conversion.
- The command line saves beside the original, or in the `--output` folder, and never deletes the file.

## What it guarantees

- The file is never over the limit. If an encode misses, it tries again with a lower bitrate, then a smaller picture. After six tries it fails and writes nothing.
- The original is never changed.
- Converted files are H.264 in standard colour, so they play nearly everywhere.
- It asks first when the result will look bad.

## Limits

- It reads what macOS can open. MKV, WebM and AVI are not supported.
- The quality forecast is based on bits per pixel, not on the content. The thresholds are in `Sources/TinyClipCore/Planner.swift`.
- Service limits are in `Sources/TinyClipCore/Destination.swift`, with the source and the date each was last checked.
- A build is signed only for the Mac that made it, and only runs on the same kind of processor.

## Development

`just` lists the commands, and [`AGENTS.md`](AGENTS.md) describes the code and the checks.

## Licence

[MIT](LICENSE). The logos are trademarks of their owners, see [`App/Logos/NOTICE.md`](App/Logos/NOTICE.md).
