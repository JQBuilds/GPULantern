#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
swift test --disable-sandbox --package-path Shared/NVBeaconCore "$@"
exec swift test --disable-sandbox "$@"
