#!/bin/zsh
# Builds both apps into build/ with system frameworks only.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="0.1.0"
mkdir -p build
build_app() {
  local name=$1 dir=$2 id=$3 app="build/$1.app"
  rm -rf "$app"
  mkdir -p "$app/Contents/MacOS"
  swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos13.0" \
    Sources/Shared/Shared.swift "Sources/$dir/main.swift" -o "$app/Contents/MacOS/$name"
  sed -e "s/@NAME@/$name/g" -e "s/@ID@/$id/g" -e "s/@VERSION@/$VERSION/g" Resources/Info.plist.in > "$app/Contents/Info.plist"
  codesign --force --sign - "$app"
}
build_app MXRingTrigger Trigger local.mxcrossmac.trigger &
P1=$!
build_app MXRingReceiver Receiver local.mxcrossmac.receiver &
P2=$!
wait $P1; wait $P2
echo "Built build/MXRingTrigger.app and build/MXRingReceiver.app"
