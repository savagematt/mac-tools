#!/bin/sh
# Tests the history recording and thinning.
set -e
cd "$(dirname "$0")"
mkdir -p build
swiftc $SWIFTFLAGS History.swift tests/main.swift -o build/tests
build/tests
