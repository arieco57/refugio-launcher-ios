#!/bin/bash
# The whole Refugio.ipa on Linux, no Mac and no GitHub: the same steps as ../workflow.yml.
#   build_ipa.sh [step...]     steps: deps sf forest converter raft app   (default: all)
# Needs: ~/.local/ios-toolchain/swift (Swift for Linux) and `xtool sdk install Xcode.xip` done once;
#   the sources packed by "StickFight Recomp/ios/prepare.sh" and "Forest Recomp/ios/prepare.sh".
# Work folder: $IOS_BUILD (~/.cache/ios-build). It holds game code: never publish it.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
LAUNCHER="${LAUNCHER_DIR:-$ROOT/Refugio Launcher}"
B="${IOS_BUILD:-$HOME/.cache/ios-build}"
J="${JOBS:-12}"
. "$HERE/shims/env.sh"
export PATH="$HERE/shims:$PATH"
export CMAKE_TOOLCHAIN_FILE="$HERE/toolchain.cmake"
mkdir -p "$B" "$RES/lib"
ln -sfn "$IOS_TOOLCHAIN/swift/usr/lib/clang/21/include" "$RES/include"
ln -sfn "$XCLIB/clang/21.0.0/lib/darwin" "$RES/lib/darwin"
STEPS="${*:-deps sf forest converter raft app}"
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
raft)
    step "Raft (after the converter step, which starts its folders over)"
    R="$ROOT/Raft Recomp"
    # the game's code must be there: "Raft Recomp/ios/prepare.sh" makes it
    RAFT_FRAMEWORK=1 python3 "$R/ios/engine/build.py" | grep -v '^compiled'
    # its shader translator, one more module for the converter's Python
    X="$B/python-ios/Python.xcframework/ios-arm64"; M=_raft_dxbc2glsl; FW="$B/converter/Frameworks/$M.framework"; mkdir -p "$FW"
    H="$B/sf/convert/hlslcc"
    xcrun --sdk iphoneos clang++ -target arm64-apple-ios16.0 -isysroot "$(xcrun --sdk iphoneos --show-sdk-path)" -O2 -std=c++14 \
        -stdlib=libc++ -fvisibility=hidden -ffile-prefix-map="$R=." -ffile-prefix-map="$B=." -I"$X/Python.framework/Headers" \
        -I"$H" -I"$H/include" -I"$H/src" -I"$H/src/internal_includes" -I"$H/src/cbstring" -I"$R/tools" \
        "$R/ios/convert/raft_dxbc2glsl_module.cpp" "$B/converter/obj/hlslcc/libhlslcc.a" -dynamiclib \
        -install_name @rpath/$M.framework/$M -F"$X" -framework Python -o "$FW/$M"
    cp "$B/converter/Frameworks/SFConvert.framework/Info.plist" "$FW/Info.plist"
    plutil -replace CFBundleExecutable -string $M "$FW/Info.plist"
    plutil -replace CFBundleIdentifier -string com.refugio.raft-dxbc2glsl "$FW/Info.plist"
    L=python/lib/python3.14/lib-dynload
    echo "Frameworks/$M.framework/$M" > "$B/converter/root/$L/$M.fwork"
    echo "$L/$M.fwork" > "$FW/$M.origin"
    # the converter's scripts, and what belongs to the code inside the app
    cp "$ROOT/StickFight Recomp/ios/convert/sf_ios.py" "$B/converter/root/sfconvert/scripts/"
    C="$B/raftconvert"; rm -rf "$C"; mkdir -p "$C"
    for f in android_convert compact_ress convert_shaders convert_shaders_metal dxbc fast glsl_patches hlslcc_fast \
             phone_pack set_platform shrink_textures uparams ushader patch_buildsettings; do cp "$R/tools/$f.py" "$C/"; done
    cp "$R/ios/cubemaps.py" "$R/ios/convert/raft_ios.py" "$C/"
    cp "$ROOT/SonsOfTheForest Recomp/tools/compute_metal.py" "$ROOT/Forest Recomp/tools/fast_unitypy.py" "$C/"
    cp "$ROOT/Forest Recomp/tools/shrink_textures.py" "$C/forest_textures.py"
    cp -R "$R/ios/build/metadata" "$C/il2cpp"
    cp "$R/unity/ios-dl/ios/Editor/Data/PlaybackEngines/iOSSupport/Trampoline/Data/unity default resources" "$C/"
    ;;
app)
    step "the launcher around the games"
    # a converter older than the game's code ships data that does not match it: the game crashes as it opens
    cmp -s "$B/sf/convert/res/il2cpp/Metadata/global-metadata.dat" "$B/converter/root/sfconvert/il2cpp/Metadata/global-metadata.dat" \
        || { echo "the converter is older than Stick Fight: run the converter step too"; exit 1; }
    rm -rf "${B:?}/refugio"; mkdir -p "$B/refugio/web"
    cp -R "$LAUNCHER/ios" "$LAUNCHER/res" "$B/refugio/"
    cp -R "$LAUNCHER/web/dist" "$B/refugio/web/"
    rm -f "$B/refugio/web/dist/account.json"
    # public build: no Refugio account server (SUPABASE_URL empty)
    export SUPABASE_URL="" SUPABASE_KEY=""
    rm -rf "${B:?}/forestmeta"; cp -R "$B/forest/metadata" "$B/forestmeta"
    GAMES="$(echo "$HOME"/.cache/raft-ios/framework/Frameworks/*.framework) $B/build-sf/SFGame.framework $B/build-forest/ForestGame.framework $B/build-forest/ForestFMOD.framework $(echo "$B"/converter/Frameworks/*.framework)" \
    RESOURCES="$B/converter/root/python $B/converter/root/sfconvert $B/forestmeta $B/forest/forestconvert $B/raftconvert" \
    ZSTD="$B/zstd-1.5.7/lib" bash "$B/refugio/ios/build.sh"
    ls -la "$B/refugio/ios/build/Refugio.ipa"
    ;;
*) echo "unknown step $s"; exit 1 ;;
esac; done
step "done"
