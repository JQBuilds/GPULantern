#!/bin/sh
set -eu

cd "$(dirname "$0")/.."

regenerate_icon=0
qa_mode=0
skip_dmg=0
for arg in "$@"; do
    case "$arg" in
        --regenerate-icon) regenerate_icon=1 ;;
        --qa) qa_mode=1 ;;
        --skip-dmg) skip_dmg=1 ;;
        *) printf 'Unknown argument: %s\n' "$arg" >&2; exit 64 ;;
    esac
done

if [ "$regenerate_icon" -eq 1 ] || [ "${GPULANTERN_REGENERATE_ICON:-0}" = "1" ] || [ ! -f Resources/AppIcon.icns ]; then
    swift scripts/GenerateAppIcon.swift Resources/AppIcon.icns
fi

./scripts/build.sh release
products=$(swift build --disable-sandbox -c release --show-bin-path)
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
build_number=$(plutil -extract CFBundleVersion raw Resources/Info.plist)
case "$version" in
    ''|*[!0-9.]*) printf '%s\n' 'Invalid GPULantern bundle version' >&2; exit 1 ;;
esac
case "$build_number" in
    ''|*[!0-9]*) printf '%s\n' 'Invalid GPULantern build number' >&2; exit 1 ;;
esac

binary="$products/GPULantern"
archs=$(lipo -archs "$binary")
case " $archs " in
    *" arm64 "*) ;;
    *) printf 'Expected arm64 binary, got: %s\n' "$archs" >&2; exit 1 ;;
esac

app_name="GPULantern"
bundle_id=$(plutil -extract CFBundleIdentifier raw Resources/Info.plist)
suffix=""
if [ "$qa_mode" -eq 1 ]; then
    bundle_id="${bundle_id}.qa"
    suffix="-qa"
fi

zip_name="${app_name}-${version}${suffix}-macOS-arm64.zip"
dmg_name="${app_name}-${version}${suffix}-macOS-arm64.dmg"
sign_identity="${GPULANTERN_SIGN_IDENTITY:--}"
mkdir -p dist
stage=$(mktemp -d "$PWD/dist/.gpulantern-package.XXXXXX")
cleanup() {
    rm -rf "$stage"
}
trap cleanup EXIT

app="$stage/${app_name}.app"
resources="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$resources"
install -m 755 "$binary" "$app/Contents/MacOS/${app_name}"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
if [ "$qa_mode" -eq 1 ]; then
    plutil -replace CFBundleIdentifier -string "$bundle_id" "$app/Contents/Info.plist"
    plutil -replace CFBundleDisplayName -string "GPU Lantern QA" "$app/Contents/Info.plist"
fi
install -m 644 Resources/AppIcon.icns "$resources/AppIcon.icns"
printf 'APPL????' > "$app/Contents/PkgInfo"
for bundle in "$products"/GPULantern_*.bundle; do
    if [ -d "$bundle" ]; then
        ditto "$bundle" "$resources/$(basename "$bundle")"
    fi
done

plutil -lint "$app/Contents/Info.plist"

# Explicit bottom-up signing (no deprecated `codesign --deep`).
# Defaults to ad-hoc (`-`) unnotarized preview build; never strips quarantine or alters Gatekeeper.
if [ "$sign_identity" = "-" ]; then
    for bundle in "$resources"/*.bundle; do
        if [ -d "$bundle" ]; then
            codesign --force --sign - "$bundle"
        fi
    done
    codesign --force --sign - "$app"
else
    for bundle in "$resources"/*.bundle; do
        if [ -d "$bundle" ]; then
            codesign --force --timestamp --options runtime --sign "$sign_identity" "$bundle"
        fi
    done
    codesign --force --timestamp --options runtime --sign "$sign_identity" "$app"
fi
codesign --verify --strict "$app"

ditto -c -k --keepParent --norsrc "$app" "$stage/$zip_name"

if [ "$skip_dmg" -eq 0 ]; then
    mkdir "$stage/dmg-root"
    ditto "$app" "$stage/dmg-root/${app_name}.app"
    ln -s /Applications "$stage/dmg-root/Applications"
    hdiutil create -volname "GPU Lantern ${version}" -srcfolder "$stage/dmg-root" \
        -ov -format UDZO -imagekey zlib-level=9 "$stage/$dmg_name"
    hdiutil verify "$stage/$dmg_name"
    (cd "$stage" && shasum -a 256 "$zip_name" "$dmg_name" > SHA256SUMS.txt && shasum -a 256 -c SHA256SUMS.txt)
    rm -rf "dist/${app_name}.app" "dist/$zip_name" "dist/$dmg_name" "dist/SHA256SUMS.txt"
    mv "$app" "dist/${app_name}.app"
    mv "$stage/$zip_name" "dist/$zip_name"
    mv "$stage/$dmg_name" "dist/$dmg_name"
    mv "$stage/SHA256SUMS.txt" "dist/SHA256SUMS.txt"
else
    (cd "$stage" && shasum -a 256 "$zip_name" > SHA256SUMS.txt && shasum -a 256 -c SHA256SUMS.txt)
    rm -rf "dist/${app_name}.app" "dist/$zip_name" "dist/SHA256SUMS.txt"
    mv "$app" "dist/${app_name}.app"
    mv "$stage/$zip_name" "dist/$zip_name"
    mv "$stage/SHA256SUMS.txt" "dist/SHA256SUMS.txt"
fi

printf 'Version: %s (build %s, %s, bundle: %s, sign: %s)\n' "$version" "$build_number" "$archs" "$bundle_id" "$sign_identity"
printf '%s\n' "dist/${app_name}.app" "dist/$zip_name"
if [ "$skip_dmg" -eq 0 ]; then
    printf '%s\n' "dist/$dmg_name"
fi
printf '%s\n' 'dist/SHA256SUMS.txt'
