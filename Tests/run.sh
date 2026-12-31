#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
cc -std=c99 -O2 -Wall -Wextra -Werror -pedantic -c Core/Golf.c -o "$build/Golf.o"
cc -std=c99 -Wall -Wextra -Werror -pedantic Tests/PhysicsTests.c "$build/Golf.o" -lm -o "$build/physics"
"$build/physics"
swiftc -frontend -parse HudGolfWorld/*.swift Tests/MenuUITests.swift
swiftc -swift-version 5 -module-cache-path "$build/cache" -import-objc-header Core/Golf.h \
    HudGolfWorld/Game.swift HudGolfWorld/Rival.swift Tests/RivalTests.swift Tests/RoundTests.swift "$build/Golf.o" -o "$build/round"
"$build/round"
