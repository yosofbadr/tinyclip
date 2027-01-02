<img src="App/AppIcon.png" width="96" alt="TinyClip logo">

# TinyClip

Make a video small enough to send. Pick where it's going, and TinyClip gets it under that limit and copies it, ready to paste.

![Choosing where a video is going in TinyClip](App/screenshots/choose.png)

## How to use it

Right-click a video in Finder and choose **Compress with TinyClip**. It knows the limits of email, Discord, WhatsApp, Messenger, Teams, GitHub and Mastodon, or you can type a size.

- **The [Raycast extension](raycast)** compresses the videos selected in Finder.
- **Shortcuts** has a Compress Video action.
- **The `tinyclip` command** does the same from a terminal, with JSON output for scripts. Run `tinyclip --help` to see it all.

## Install

You need macOS 14 or later on a Mac with Apple silicon.

With [Homebrew](https://brew.sh) (installs both the Mac app and the `tinyclip` command):

```sh
brew install --cask yosofbadr/tap/tinyclip
```

Or install manually from [Releases](https://github.com/yosofbadr/tinyclip/releases/latest):

1. Download and unzip the app, then move TinyClip to your Applications folder.
2. For the command, link it into a folder on your `PATH`: `ln -s /Applications/TinyClip.app/Contents/Helpers/tinyclip ~/.local/bin/tinyclip`

Open TinyClip once to add it to Finder's right-click menu. It isn't notarised yet, so macOS stops it the first time. Allow it under System Settings → Privacy & Security.

```sh
tinyclip video.mov --for discord
```

The Raycast extension isn't in the Store yet. Run `just setup`, then `npm run dev` in `raycast` to load it.

## Good to know

- The new file is never over the limit, and the original is never changed.
- TinyClip warns you first if the result will look bad.
- The app deletes its copies after a day, or an hour or a week if you change it in Settings. To keep one, click **Keep File** or save it next to the original. The command never deletes anything.
- It can't open MKV, WebM or AVI files.
- Optional anonymous usage and error stats are off by default and can be toggled in Settings. Use **Help → Send Feedback…** to report a bug or share feedback.

## Develop

You need Xcode and [just](https://just.systems). Run `just setup` once. `just dev` builds the app and opens it, `just install` puts it in `~/Applications`, and `just check` runs every check. The Shortcuts action is only included if you build with Xcode 27 or later.

[MIT licence](LICENSE). The service logos are [trademarks of their owners](App/Logos/NOTICE.md). The Earth in the screenshot is a [NASA photo](https://images.nasa.gov/details/art002e014066) from Artemis II.

More tools by [Yosof Badr](https://yosofbadr.com).
