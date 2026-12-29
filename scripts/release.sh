#!/bin/sh
set -eu

cd "$(dirname "$0")/.."

usage() {
    cat <<'EOF'
Usage: ./scripts/release.sh <version> [--notes-file PATH] [--yes]

Bumps Resources/Info.plist, builds the arm64 DMG/ZIP, commits and tags the
release, then pushes main/tag and creates the GitHub Release with gh.

  --notes-file PATH  Release notes passed to `gh release create --notes-file`.
  --yes              Skip the confirmation prompt before pushing/publishing.
EOF
}

if [ "$#" -lt 1 ]; then
    usage >&2
    exit 64
fi

case "$1" in
    -h|--help)
        usage
        exit 0
        ;;
esac

version="$1"
shift
notes_file=""
assume_yes=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        --notes-file)
            [ "$#" -ge 2 ] || { usage >&2; exit 64; }
            notes_file="$2"
            shift 2
            ;;
        --yes)
            assume_yes=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            printf 'Unknown argument: %s\n' "$1" >&2
            exit 64
            ;;
    esac
done

case "$version" in
    *[!0-9.]*|''|.*|*.|*..*)
        printf 'Invalid version: %s (expected MAJOR.MINOR.PATCH)\n' "$version" >&2
        exit 64
        ;;
esac
if ! printf '%s\n' "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'; then
    printf 'Invalid version: %s (expected MAJOR.MINOR.PATCH)\n' "$version" >&2
    exit 64
fi

if [ -n "$(git status --porcelain)" ]; then
    printf 'Working tree is not clean. Commit or stash changes before releasing.\n' >&2
    exit 1
fi
branch="$(git rev-parse --abbrev-ref HEAD)"
if [ "$branch" != "main" ]; then
    printf 'Releases must be created from main (current branch: %s).\n' "$branch" >&2
    exit 1
fi
if git rev-parse -q --verify "refs/tags/v$version" >/dev/null; then
    printf 'Tag v%s already exists.\n' "$version" >&2
    exit 1
fi
if ! command -v gh >/dev/null 2>&1; then
    printf 'GitHub CLI (gh) is required to publish a release.\n' >&2
    exit 1
fi
if [ -n "$notes_file" ] && [ ! -f "$notes_file" ]; then
    printf 'Release notes file not found: %s\n' "$notes_file" >&2
    exit 1
fi

current_version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
if ! python3 - "$current_version" "$version" <<'PY'
import sys
cur = tuple(int(x) for x in sys.argv[1].split('.'))
new = tuple(int(x) for x in sys.argv[2].split('.'))
sys.exit(0 if new > cur else 1)
PY
then
    printf 'New version %s must be greater than current version %s.\n' "$version" "$current_version" >&2
    exit 1
fi

build_number="$(plutil -extract CFBundleVersion raw Resources/Info.plist)"
case "$build_number" in
    ''|*[!0-9]*)
        printf 'Invalid CFBundleVersion: %s\n' "$build_number" >&2
        exit 1
        ;;
esac
next_build="$((build_number + 1))"

printf 'Releasing GPU Lantern %s (build %s)...\n' "$version" "$next_build"
plutil -replace CFBundleShortVersionString -string "$version" Resources/Info.plist
plutil -replace CFBundleVersion -string "$next_build" Resources/Info.plist

./scripts/package.sh
(cd dist && shasum -a 256 -c SHA256SUMS.txt)

git add Resources/Info.plist
git commit -m "Release GPU Lantern $version"
git tag -a "v$version" -m "GPU Lantern $version"

if [ "$assume_yes" -ne 1 ]; then
    printf 'Push main, tag v%s, and create the GitHub Release? [y/N] ' "$version"
    read -r answer
    case "$answer" in
        y|Y|yes|YES) ;;
        *)
            printf 'Stopped before pushing. Commit and tag v%s exist locally.\n' "$version"
            exit 0
            ;;
    esac
fi

git push origin main
git push origin "v$version"

set -- \
    "v$version" \
    "dist/GPULantern-${version}-macOS-arm64.dmg" \
    "dist/GPULantern-${version}-macOS-arm64.zip" \
    "dist/SHA256SUMS.txt" \
    --title "GPU Lantern ${version} — macOS (build ${next_build})"
if [ -n "$notes_file" ]; then
    set -- "$@" --notes-file "$notes_file"
else
    set -- "$@" --generate-notes
fi
gh release create "$@" --repo JQBuilds/GPULantern

printf 'Published https://github.com/JQBuilds/GPULantern/releases/tag/v%s\n' "$version"
