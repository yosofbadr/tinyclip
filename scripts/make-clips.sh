#!/bin/bash
# Generates test clips with ffmpeg. Usage: make-clips.sh <folder>
set -euo pipefail
mkdir -p "$1"; cd "$1"
ff() { ffmpeg -hide_banner -loglevel error -nostdin -y "$@"; }
tone() { echo "sine=440:d=$1"; }
ff -f lavfi -i "testsrc2=s=1920x1080:r=30:d=40,noise=alls=12:allf=t" -f lavfi -i "$(tone 40)" -c:v h264_videotoolbox -b:v 40M -c:a aac noisy.mov &
ff -f lavfi -i "testsrc2=s=1920x1080:r=60:d=40" -f lavfi -i "$(tone 40)" -c:v h264_videotoolbox -b:v 30M -c:a aac fps60.mp4 &
ff -f lavfi -i "testsrc2=s=1920x1080:r=30:d=20,format=p010le,setparams=color_primaries=bt2020:color_trc=arib-std-b67:colorspace=bt2020nc" -f lavfi -i "$(tone 20)" \
  -c:v hevc_videotoolbox -profile:v main10 -b:v 25M -tag:v hvc1 -color_primaries bt2020 -color_trc arib-std-b67 -colorspace bt2020nc -c:a aac hdr0.mov &
ff -f lavfi -i "testsrc2=s=640x360:r=30:d=900" -f lavfi -i "$(tone 900)" -c:v h264_videotoolbox -b:v 1M -c:a aac long.mp4 &
# Screen recordings: frames only when something moves, a MacBook's odd shape, and two audio tracks.
ff -f lavfi -i "testsrc2=s=3024x1964:r=60:d=12,select='lt(t,2)+between(t,8,9)+eq(n,719)'" -f lavfi -i "$(tone 12)" -f lavfi -i "sine=880:d=12" \
  -map 0 -map 1 -map 2 -fps_mode vfr -c:v h264_videotoolbox -b:v 20M -c:a aac screen.mov &
ff -f lavfi -i "testsrc2=s=3024x1964:r=1/10:d=60" -c:v h264_videotoolbox -b:v 20M still.mov &
ff -f lavfi -i "testsrc2=s=5120x1440:r=60:d=4" -c:v hevc_videotoolbox -b:v 40M -tag:v hvc1 wide.mov &
# Phone video: 4K at 60 fps in HDR.
ff -f lavfi -i "testsrc2=s=3840x2160:r=60:d=4,format=p010le,setparams=color_primaries=bt2020:color_trc=arib-std-b67:colorspace=bt2020nc" -f lavfi -i "$(tone 4)" \
  -c:v hevc_videotoolbox -profile:v main10 -b:v 50M -tag:v hvc1 -color_primaries bt2020 -color_trc arib-std-b67 -colorspace bt2020nc -c:a aac phone.mov &
ff -f lavfi -i "testsrc2=s=1920x1080:r=30:d=0.4" -f lavfi -i "$(tone 0.4)" -c:v h264_videotoolbox -b:v 20M -c:a aac short.mov &
ff -f lavfi -i "testsrc2=s=1081x607:r=30:d=5,format=yuv420p" -f lavfi -i "$(tone 9)" -c:v libx264 -preset ultrafast -c:a aac "odd size, long audio.mp4" &
ff -f lavfi -i "testsrc2=s=1280x720:r=30:d=8" -itsoffset 2 -f lavfi -i "$(tone 3)" -c:v h264_videotoolbox -b:v 8M -c:a aac "late, short audio.mov" &
# A second picture that players ignore because its track is switched off.
ff -f lavfi -i "testsrc=s=640x480:r=30:d=4" -f lavfi -i "testsrc2=s=1920x1080:r=30:d=4" -map 0 -map 1 -c:v h264_videotoolbox -b:v 20M \
  -disposition:v:0 0 -disposition:v:1 default "two pictures.mov" &
ff -f lavfi -i "testsrc2=s=1280x720:r=30:d=4" -c:v libvpx-vp9 -deadline realtime -cpu-used 8 -b:v 4M vp9.mp4 &
ff -f lavfi -i "testsrc2=s=1280x720:r=30:d=4,format=yuv420p10le" -c:v libx264 -preset veryfast "ten bit.mp4" &
# Colour bars. Two don't say how their colours are stored. By convention that means BT.709 in HD and BT.601 below.
# The other two are tagged the way American and European standard definition is.
# The constant bitrate pads them, or they would be small enough to send as they are.
bars() { # size|matrix|tags for primaries and matrix|tag for transfer|file
  ff -f lavfi -i "smptehdbars=s=$1:r=30:d=2" -vf "format=gbrp,scale=out_color_matrix=$2:out_range=tv,format=yuv420p,setparams=color_primaries=$3:color_trc=$4:colorspace=$3" \
    -c:v libx264 -preset ultrafast -b:v 8M -minrate 8M -maxrate 8M -bufsize 8M -x264-params nal-hrd=cbr "$5"
}
bars 1280x720 bt709 unknown unknown "untagged hd.mp4" &
bars 1024x576 bt601 unknown unknown "untagged sd.mp4" &
bars 720x480 bt601 smpte170m smpte170m "american sd.mp4" &
bars 720x576 bt601 bt470bg bt709 "european sd.mp4" &
# Sound that many phones and browsers won't play.
ff -f lavfi -i "testsrc2=s=1280x720:r=30:d=4" -f lavfi -i "$(tone 4)" -c:v h264_videotoolbox -b:v 6M -c:a pcm_s16le "pcm audio.mov" &
ff -f lavfi -i "testsrc2=s=1280x720:r=30:d=4" -f lavfi -i "$(tone 4)" -c:v h264_videotoolbox -b:v 6M -c:a libopus "opus audio.mp4" &
ff -f lavfi -i "testsrc2=s=1280x720:r=30:d=4" -f lavfi -i "$(tone 4)" -c:v h264_videotoolbox -b:v 6M -c:a alac "alac audio.m4v" &
wait
ff -display_rotation 90 -i phone.mov -c copy "phone portrait.mov"
ff -display_rotation 90 -i hdr0.mov -c copy -movflags use_metadata_tags -metadata com.apple.quicktime.location.ISO6709="+37.3300-122.0300/" "hdr portrait.mov"
ff -i noisy.mov -an -c copy silent.mov
ff -t 3 -i noisy.mov -c copy tiny.mkv
