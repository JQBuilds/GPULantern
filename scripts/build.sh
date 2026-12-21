#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
case "$#" in
    0) configuration=debug ;;
    1) configuration=$1 ;;
    *) printf '%s\n' "Usage: $0 [debug|release]" >&2; exit 64 ;;
esac
case "$configuration" in
    debug|release) exec swift build --disable-sandbox -c "$configuration" --product GPULantern ;;
    *) printf '%s\n' "Usage: $0 [debug|release]" >&2; exit 64 ;;
esac
