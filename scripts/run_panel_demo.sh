#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
./scripts/build.sh debug
bin_path=$(swift build --disable-sandbox -c debug --show-bin-path)
exec "$bin_path/GPULantern" --panel-demo "$@"
