#!/bin/bash
# Records the demo video: tests/demo/record.sh OUT_DIR, from the repository root; about 2 minutes, 1 to 2 cores while rendering. Makes demo.cast, amh-nvim.gif, amh-nvim.mp4 and sheet.png (1 frame every 4 s: look at it before publishing).
# Needs asciinema 3 and agg (github.com/asciinema, single files) and ffmpeg: ASCIINEMA, AGG and FFMPEG name them. The voice core must be downloaded in XDG_DATA_HOME.
set -eu
out=$1; mkdir -p "$out"; export DEMO_ERR=$out/error.txt; rm -f "$DEMO_ERR"
env -u TMUX TERM=xterm-256color COLORTERM=truecolor "${ASCIINEMA:-asciinema}" rec --headless --window-size 120x28 --overwrite -f asciicast-v2 -c "nvim --clean -u tests/demo/init.lua" "$out/demo.cast" > "$out/rec.log" 2>&1
last=$(grep -n "?1049l" "$out/demo.cast" | tail -1 | cut -d: -f1); head -n $((last - 1)) "$out/demo.cast" > "$out/cut" && mv "$out/cut" "$out/demo.cast"   # without the empty screen after Neovim's exit
[ ! -e "$DEMO_ERR" ] || { cat "$DEMO_ERR"; exit 1; }
nice "${AGG:-agg}" -q --idle-time-limit 4 --font-size 18 --theme github-light --fps-cap 10 --last-frame-duration 3 "$out/demo.cast" "$out/amh-nvim.gif"
nice "${FFMPEG:-ffmpeg}" -v error -y -i "$out/amh-nvim.gif" -vf 'scale=trunc(iw/2)*2:trunc(ih/2)*2' -c:v libx264 -crf 22 -pix_fmt yuv420p -movflags +faststart -threads 2 "$out/amh-nvim.mp4"
nice "${FFMPEG:-ffmpeg}" -v error -y -i "$out/amh-nvim.mp4" -vf 'fps=1/4,scale=700:-1,tile=3x5' -frames:v 1 "$out/sheet.png"
ls -l "$out"
