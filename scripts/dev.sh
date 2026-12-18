#!/bin/zsh
# dev.sh build|test [args]: SwiftPM with the Command Line Tools and the 26.5 SDK, like the release build.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build-vendor.sh >/dev/null
export REWARP_LAME="$PWD/Vendor/lame/lame" REWARP_FONTS="$PWD/Vendor/fonts"
# Swift Testing comes with Xcode only, so tests run on its toolchain in a build folder of their own.
if [[ $1 == test ]]; then shift; exec swift test --scratch-path .build-test "$@"; fi
export DEVELOPER_DIR=/Library/Developer/CommandLineTools SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
what=$1; shift
swift $what --build-system native "$@"
