#!/bin/sh
# Builds and runs the DJCore tests with the host C++ compiler. Works on Linux and macOS.
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
core="$root/Packages/DJKit/Sources/DJCore"
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT

${CXX:-c++} -std=c++17 -O2 -g -Wall -Wextra -Werror \
    -I"$core/include" -I"$core" \
    "$core"/*.cpp "$root/CoreTests/core_tests.cpp" \
    -o "$out/core_tests"

${TEST_WRAPPER:-} "$out/core_tests"
