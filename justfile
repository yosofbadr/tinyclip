set shell := ["bash", "-euo", "pipefail", "-c"]

clips := "/tmp/tinyclip-clips"

# List the commands
default:
    @just --list

# Install what a fresh clone needs
setup:
    cd raycast && npm ci

# Build the app and open it
dev:
    scripts/build-app.sh
    open build/TinyClip.app

# Build the app and put it in ~/Applications
install:
    scripts/build-app.sh --install

# Pack the app into dist/, the files a release carries
dist:
    scripts/dist.sh

# Run every check CI runs
check:
    swift build
    swift test
    scripts/build-app.sh
    cd raycast && npm run lint && npm test && npm run build

# Convert real videos and check the results, needs ffmpeg
check-clips:
    [ -d {{clips}} ] || scripts/make-clips.sh {{clips}}
    TINYCLIP_CLIPS={{clips}} swift test
    swift build -c release
    scripts/check.sh {{clips}}
    cd raycast && TINYCLIP_CLIPS={{clips}} npm test
