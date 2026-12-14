#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
toolchain="$(xcode-select -p)"
if [[ "$toolchain" == */CommandLineTools ]]; then
    frameworks="$toolchain/Library/Developer/Frameworks"
    macro="$toolchain/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
    swift test --build-system native --disable-xctest \
        -Xswiftc "-F$frameworks" -Xswiftc -load-plugin-library -Xswiftc "$macro" \
        -Xlinker -rpath -Xlinker "$frameworks"
else
    swift test --disable-xctest
fi
