#!/bin/bash
# tools/build_ffmpeg_ios.sh, with the Linux tool names:  ffmpeg.sh <Black Ops source folder>
set -e
H="$(cd "$(dirname "$0")" && pwd)"
# FFmpeg's configure breaks on spaces: the tools through a link next to the sources
S="$(dirname "$1")/shims-link"; ln -sfn "$H/shims" "$S"
sed -e "s#--cc=\"xcrun --sdk iphoneos clang\"#--cc=\"$S/clang\" --ar=\"$S/ar\" --ranlib=\"$S/ranlib\" --nm=\"$S/nm\" --strip=\"$S/strip\" --host-cc=/usr/bin/clang#" "$1/tools/build_ffmpeg_ios.sh" > "$1/tools/.ffmpeg_linux.sh"
PATH="$S:$PATH" bash "$1/tools/.ffmpeg_linux.sh"
