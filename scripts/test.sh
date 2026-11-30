#!/bin/zsh
# Runs the core tests. Command Line Tools ship swift-testing outside the default search path.
set -e
cd "${0:a:h}/.."
F=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
L=/Library/Developer/CommandLineTools/Library/Developer/usr/lib
if xcode-select -p | grep -q Xcode.app; then exec swift test "$@"; fi
exec swift test -Xswiftc -F$F -Xlinker -F$F -Xlinker -rpath -Xlinker $F -Xlinker -rpath -Xlinker $L "$@"
