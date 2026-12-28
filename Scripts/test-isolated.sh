#!/bin/bash
# Isolated tests: no real preferences, plugins or audio devices. Run only after "Build complete".
# usage: Scripts/test-isolated.sh build | list | run [--filter X]
R=${ROOT:-$(cd "$(dirname "$0")/.." && pwd)}
B=$R/.build/tests; mkdir -p $B/home $B/tmp $B/modules $B/logs; chmod 700 $B/tmp $B/home
SDK=$(xcrun --sdk macosx --show-sdk-path)
E=(/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME=$B/home TMPDIR=$B/tmp AUDIOSTAGE_TEST_TMP=$B/tmp CLANG_MODULE_CACHE_PATH=$B/modules SDKROOT=$SDK)
A=(-c release --package-path $R --scratch-path $B/scratch --cache-path $B/cache --config-path $B/config --security-path $B/security --disable-xctest --enable-swift-testing -Xswiftc -enable-testing -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc $SDK)
cmd=$1; shift
if [ $cmd = build ]; then "${E[@]}" swift build --build-tests "${A[@]}" 2>&1 | grep -E "error:|Build|Compiling fail" | cut -c1-300 | tail -30
elif [ $cmd = list ]; then "${E[@]}" swift test list --skip-build "${A[@]}" 2>/dev/null
else "${E[@]}" swift test --skip-build "${A[@]}" "$@" 2>&1; fi
