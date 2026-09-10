#!/bin/bash
# Converts the test clips and checks every result with ffprobe.
# Usage: check.sh <clips folder>   (make them with make-clips.sh)
set -uo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
[ -d "${1:-}" ] || { echo "usage: check.sh <clips folder>" >&2; exit 2; }
clips="$(cd "$1" && pwd)"
bin="${TINYCLIP:-$here/.build/release/tinyclip}"
out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT
export bin clips out

one() { # clip|limit in MB
  local clip="${1%|*}" max="${1#*|}" dir size info status
  dir="$(mktemp -d "$out/XXXXXX")"; ln "$clips/$clip" "$dir/$clip" 2>/dev/null || cp "$clips/$clip" "$dir/$clip"
  perl -e 'alarm 300; exec @ARGV' "$bin" "$dir/$clip" --max "$max" --force > "$dir/log" 2>&1; status=$?
  local made; made="$(find "$dir" -name '*(*MB*).mp4' | head -1)"
  if [ $status -ne 0 ] || [ -z "$made" ]; then echo "FAIL $clip max=$max exit=$status: $(tr '\n' ' ' < "$dir/log")"; return; fi
  size=$(stat -f %z "$made")
  info=$(ffprobe -v error -show_entries stream=codec_name,width,height,avg_frame_rate,color_transfer,duration -of csv=p=0 "$made" | tr '\n' ' ')
  local verdict=ok
  awk "BEGIN{exit !($size > $max*1000000)}" && verdict="FAIL over limit"
  [[ "$info" == *h264*bt709* ]] || verdict="FAIL not H.264 in standard colour"
  [ "$(find "$dir" -type f | wc -l)" -ne 3 ] && verdict="FAIL extra file left"
  echo "$verdict $clip max=$max size=$size | $info| $(grep -o '[0-9.]* s, .*' "$dir/log")"
}
export -f one
printf '%s\0' "noisy.mov|5" "noisy.mov|10" "noisy.mov|25" "silent.mov|10" "fps60.mp4|10" "fps60.mp4|25" \
  "hdr0.mov|10" "hdr portrait.mov|10" "hdr portrait.mov|3" "long.mp4|50" "screen.mov|3" "still.mov|0.5" "wide.mov|10" \
  "phone.mov|5" "phone portrait.mov|10" "short.mov|0.2" "odd size, long audio.mp4|1" "late, short audio.mov|2" \
  "two pictures.mov|3" "vp9.mp4|0.8" "ten bit.mp4|1" \
  "untagged hd.mp4|1" "untagged sd.mp4|1" "american sd.mp4|1" "european sd.mp4|1" \
  "pcm audio.mov|2" "opus audio.mp4|2" "alac audio.m4v|2" ${EXTRA:+"real1.mov|10" "real1.mov|25" "real2.mov|20"} \
  | xargs -0 -P 4 -I{} bash -c 'one "$1"' _ {} | tee "$out/results"
! grep -q '^FAIL' "$out/results"
