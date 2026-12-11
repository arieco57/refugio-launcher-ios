# Where the Linux iOS toolchain lives (Swift for Linux + the SDK that `xtool sdk install Xcode.xip` unpacked)
IOS_TOOLCHAIN="${IOS_TOOLCHAIN:-$HOME/.local/ios-toolchain}"
SWIFTBIN="$IOS_TOOLCHAIN/swift/usr/bin"
BUNDLE="${IOS_BUNDLE:-$HOME/.swiftpm/swift-sdks/darwin.artifactbundle}"
SDK="$(echo "$BUNDLE"/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS[0-9]*.sdk)"
XCLIB="$BUNDLE/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib"
RES="$IOS_TOOLCHAIN/clang-res"        # the Linux clang's headers + Apple's compiler runtime
