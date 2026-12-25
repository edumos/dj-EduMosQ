#!/bin/bash
# Creates Cabina.xcodeproj with XcodeGen. If XcodeGen is not installed, a
# fixed release is downloaded and checked against its known checksum, which
# is quicker and more dependable in CI than building it with Homebrew.
set -euo pipefail
cd "$(dirname "$0")/.."

if command -v xcodegen >/dev/null 2>&1; then
    exec xcodegen generate
fi

version="2.49.1"
checksum="85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b"
folder="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/xcodegen-$version"

if [ ! -x "$folder/xcodegen/bin/xcodegen" ]; then
    mkdir -p "$folder"
    curl --fail --silent --show-error --location --retry 3 \
        --output "$folder/xcodegen.zip" \
        "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip"
    echo "$checksum  $folder/xcodegen.zip" | shasum -a 256 --check --quiet
    unzip -q -o "$folder/xcodegen.zip" -d "$folder"
fi

exec "$folder/xcodegen/bin/xcodegen" generate
