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

You need macOS 14 or later and Xcode. There's no download yet, so clone this repo and build it:

```sh
scripts/build-app.sh --install
```

This puts TinyClip in `~/Applications`. The Shortcuts action is only included if you build with Xcode 27 or later.

For the command, link it into a folder on your `PATH`:

```sh
ln -s ~/Applications/TinyClip.app/Contents/Helpers/tinyclip ~/.local/bin/tinyclip
tinyclip video.mov --for discord
```

The Raycast extension isn't in the Store yet. Run `just setup`, then `npm run dev` in `raycast` to load it.

## Good to know

- The new file is never over the limit, and the original is never changed.
- TinyClip warns you first if the result will look bad.
- The app deletes its copies after a day, or an hour or a week if you change it in Settings. To keep one, click **Keep File** or save it next to the original. The command never deletes anything.
- It can't open MKV, WebM or AVI files.

## Develop

You need Xcode and [just](https://just.systems). Run `just setup` once. `just dev` builds the app and opens it, and `just check` runs every check.

[MIT licence](LICENSE). The service logos are [trademarks of their owners](App/Logos/NOTICE.md). The nebula in the screenshot is a [Webb photo](https://images.nasa.gov/details/carina_nebula) by NASA, ESA, CSA and STScI.
