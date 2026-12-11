#!/bin/bash
# Refugio.ipa (unsigned: iloader / AltStore sign it when installing). Needs macOS with Xcode.
#   web/dist must be built (npm run build in ../web)
#   GAMES="a.framework b.framework ..." (full paths): the games that go inside; RESOURCES="file ..." what they read
#   from the app's root (fonts)
set -e
cd "$(dirname "$0")"
[ -f ../web/dist/index.html ] || { echo "build the page first: (cd ../web && npm install && npm run build)"; exit 1; }
APP=build/Payload/Refugio.app
rm -rf build; mkdir -p "$APP/web"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
# the C helpers of the Steam client, with zstd's decompressor (ZSTD: its lib/ folder)
[ -f "$ZSTD/zstd.h" ] || { echo "set ZSTD to zstd's lib folder"; exit 1; }
mkdir -p build/obj
for c in native/*.c "$ZSTD"/common/*.c "$ZSTD"/decompress/*.c; do
    xcrun --sdk iphoneos clang -target arm64-apple-ios16.0 -isysroot "$SDK" -O2 -DZSTD_DISABLE_ASM \
        -I native -I "$ZSTD" -I "$ZSTD/common" -c "$c" -o "build/obj/$(basename "${c%.c}").o"
done
xcrun --sdk iphoneos swiftc -target arm64-apple-ios16.0 -sdk "$SDK" \
    -parse-as-library -O -swift-version 5 -import-objc-header native/steam_native.h \
    Sources/*.swift Sources/Steam/*.swift build/obj/*.o -lz -Xlinker -stack_size -Xlinker 0x1000000 -o "$APP/Refugio"   # Black Ops runs on the main thread: 16 MB
cp Info.plist "$APP/"
cp -r ../web/dist/. "$APP/web/"
# the Refugio account's server (SUPABASE_URL / SUPABASE_KEY: repository secrets, never in git)
if [ -n "$SUPABASE_URL" ]; then printf '{"url":"%s","key":"%s"}' "$SUPABASE_URL" "$SUPABASE_KEY" > "$APP/web/account.json"; fi
cp ../res/drawable/app_icon.png "$APP/AppIcon.png"
for r in $RESOURCES; do cp -R "$r" "$APP/"; done
for g in $GAMES; do
    mkdir -p "$APP/Frameworks"; cp -R "$g" "$APP/Frameworks/"
    n="$(basename "$g" .framework)"
    case "$n" in ForestGame|SFGame|bo3_zm|bo3_mp)
        # the function names are a third of the app and only serve to read crash reports: kept aside in build/symbols
        mkdir -p build/symbols
        xcrun nm -n "$APP/Frameworks/$n.framework/$n" | gzip -9 > "build/symbols/$n.sym.gz"
        xcrun strip -x "$APP/Frameworks/$n.framework/$n" ;;
    esac
    codesign --force --sign - "$APP/Frameworks/$(basename "$g")"
done
codesign --force --sign - "$APP"
(cd build && zip -q -9 -r Refugio.ipa Payload)
ls -la build/Refugio.ipa
