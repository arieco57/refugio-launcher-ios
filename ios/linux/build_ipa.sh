#!/bin/bash
# The whole Refugio.ipa on Linux, no Mac and no GitHub: the same steps as ../workflow.yml.
#   build_ipa.sh [step...]     steps: deps sf forest converter bo3 app   (default: all)
# Needs: ~/.local/ios-toolchain/swift (Swift for Linux) and `xtool sdk install Xcode.xip` done once;
#   the sources packed by "StickFight Recomp/ios/prepare.sh" and "Forest Recomp/ios/prepare.sh";
#   a copy of the private repo with Black Ops' sources in $IOS_BUILD/bo3 (runtime/ ppc/ tools/ CMakeLists.txt).
# Work folder: $IOS_BUILD (~/.cache/ios-build). It holds game code: never publish it.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
LAUNCHER="$ROOT/Refugio Launcher"
B="${IOS_BUILD:-$HOME/.cache/ios-build}"
J="${JOBS:-12}"
. "$HERE/shims/env.sh"
export PATH="$HERE/shims:$PATH"
export CMAKE_TOOLCHAIN_FILE="$HERE/toolchain.cmake"
mkdir -p "$B" "$RES/lib"
ln -sfn "$IOS_TOOLCHAIN/swift/usr/lib/clang/21/include" "$RES/include"
ln -sfn "$XCLIB/clang/21.0.0/lib/darwin" "$RES/lib/darwin"
STEPS="${*:-deps sf forest converter bo3 app}"
step() { echo "== $1 ($(date +%H:%M:%S))"; }

engine() {   # <game folder> <output>: the Unity iOS engine, arm64 only
    [ -f "$2" ] || lipo -thin arm64 "$ROOT/$1/unity/ios-dl/ios/\$INSTDIR\$_59_/Trampoline/Libraries/libiPhone-lib-il2cpp.a" -output "$2"
}
unpack() {   # <tarball> <folder>: again only when the tarball is newer
    if [ ! -f "$2/.stamp" ] || [ "$1" -nt "$2/.stamp" ]; then
        mkdir -p "$2" && tar --zstd -xf "$1" -C "$2" && touch "$2/.stamp"
    fi
}
unity_game() {   # <source folder> <build folder> <engine>
    cmake -S "$1" -B "$2" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_FLAGS_RELEASE=-O2 -DCMAKE_CXX_FLAGS_RELEASE=-O2 \
        -DUNITY_LIB="$3" -DCMAKE_SHARED_LINKER_FLAGS='-Wl,-exported_symbol,_refugio_*'
    cmake --build "$2" -- -j"$J"
}

for s in $STEPS; do case "$s" in
deps)
    step "zstd and Python for iOS"
    [ -f "$B/zstd-1.5.7/lib/zstd.h" ] || curl -sfL https://github.com/facebook/zstd/releases/download/v1.5.7/zstd-1.5.7.tar.gz | tar xz -C "$B"
    if [ ! -d "$B/python-ios/Python.xcframework" ]; then
        mkdir -p "$B/python-ios"
        curl -sfL https://github.com/beeware/Python-Apple-support/releases/download/3.14-b15/Python-3.14-iOS-support.b15.tar.gz | tar xz -C "$B/python-ios"
    fi
    ;;
sf)
    step "Stick Fight"
    engine "StickFight Recomp" "$B/unity-arm64.a"
    unpack "$ROOT/StickFight Recomp/ios/build/sf-src.tar.zst" "$B/sf"
    unity_game "$B/sf" "$B/build-sf" "$B/unity-arm64.a"
    ;;
forest)
    step "The Forest"
    engine "Forest Recomp" "$B/unity-forest-arm64.a"
    unpack "$ROOT/Forest Recomp/ios/build/forest-src.tar.zst" "$B/forest"
    unity_game "$B/forest" "$B/build-forest" "$B/unity-forest-arm64.a"
    ;;
converter)
    step "the phone's converter"
    bash "$B/sf/convert/build_ios.sh" "$B/sf/convert" "$B/python-ios/Python.xcframework" "$B/converter"
    ;;
bo3)
    step "Black Ops III"
    cd "$B/bo3"
    [ -f thirdparty/ffmpeg-ios/lib/libavcodec.a ] || bash "$HERE/ffmpeg.sh" "$B/bo3"
    mkdir -p thirdparty/ffmpeg-src && cp -R thirdparty/ffmpeg-ios/include/* thirdparty/ffmpeg-src/
    [ -f .patched ] || { tools/ios_patch_ppc.sh ppc/zm && tools/ios_patch_ppc.sh ppc/mp && touch .patched; }
    # the Refugio account's server: from the previous build ($B/account.json), never in git
    acc() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$B/account.json" "$1"; }
    cmake -S . -B "$B/build-bo3" -G Ninja -DCMAKE_BUILD_TYPE=Release -DBO3_PUBLIC=ON \
        -DCMAKE_SHARED_LINKER_FLAGS='-Wl,-exported_symbol,_refugio_*' -DBO3_BUILD_NUMBER="${BUILD_NUMBER:-100}" \
        -DBO3_DEFAULT_SUPABASE_URL="$(acc url)" -DBO3_DEFAULT_SUPABASE_KEY="$(acc key)"
    cmake --build "$B/build-bo3" --target bo3_zm bo3_mp -- -j"$J"
    cd "$ROOT"
    ;;
app)
    step "the launcher around the games"
    rm -rf "${B:?}/refugio"; mkdir -p "$B/refugio/web"
    cp -R "$LAUNCHER/ios" "$LAUNCHER/res" "$B/refugio/"
    cp -R "$LAUNCHER/web/dist" "$B/refugio/web/"
    rm -f "$B/refugio/web/dist/account.json"
    # public build: no Refugio account server (SUPABASE_URL empty), no Black Ops III
    export SUPABASE_URL="" SUPABASE_KEY=""
    rm -rf "${B:?}/forestmeta"; cp -R "$B/forest/metadata" "$B/forestmeta"
    GAMES="$B/build-sf/SFGame.framework $B/build-forest/ForestGame.framework $B/build-forest/ForestFMOD.framework $(echo "$B"/converter/Frameworks/*.framework)" \
    RESOURCES="$B/bo3/thirdparty/ios-fonts/font.ttf $B/bo3/thirdparty/ios-fonts/font-bold.ttf $B/converter/root/python $B/converter/root/sfconvert $B/forestmeta $B/forest/forestconvert" \
    ZSTD="$B/zstd-1.5.7/lib" bash "$B/refugio/ios/build.sh"
    ls -la "$B/refugio/ios/build/Refugio.ipa"
    ;;
*) echo "unknown step $s"; exit 1 ;;
esac; done
step "done"
