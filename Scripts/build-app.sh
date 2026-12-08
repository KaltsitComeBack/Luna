#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]]; then
    echo "LumaView requires macOS and its SDK." >&2
    exit 1
fi
case "${1:-}" in
    "") install_app=false ;;
    --install) install_app=true ;;
    *) echo "Usage: bash Scripts/build-app.sh [--install]" >&2; exit 2 ;;
esac

export MACOSX_DEPLOYMENT_TARGET=26.0
xcrun --sdk macosx --show-sdk-path >/dev/null
xcrun swift build -c release --product LumaView
bin_dir="$(xcrun swift build -c release --show-bin-path)"
mkdir -p dist
staging="$(mktemp -d "$PWD/dist/.package.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
bundle="$staging/LumaView.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
install -m 755 "$bin_dir/LumaView" "$bundle/Contents/MacOS/LumaView"
install -m 644 Packaging/Info.plist "$bundle/Contents/Info.plist"
install -m 644 Packaging/LumaView.icns "$bundle/Contents/Resources/LumaView.icns"
install -m 644 THIRD_PARTY_NOTICES.md "$bundle/Contents/Resources/THIRD_PARTY_NOTICES.md"
/usr/bin/ditto Docs "$bundle/Contents/Resources/Docs"
/usr/bin/plutil -lint "$bundle/Contents/Info.plist"
/usr/bin/codesign --force --sign - "$bundle"
/usr/bin/codesign --verify --strict --verbose=2 "$bundle"
publish() (
    set -e
    parent="$1"
    mkdir -p "$parent"
    candidate="$(mktemp -d "$parent/.lumaview.XXXXXX")"
    target="$parent/LumaView.app"
    # Keep an existing bundle intact until its replacement has passed verification.
    /usr/bin/ditto "$bundle" "$candidate/new.app" || { rm -rf "$candidate"; exit 1; }
    /usr/bin/codesign --verify --strict "$candidate/new.app" || { rm -rf "$candidate"; exit 1; }
    if [[ -e "$target" ]]; then
        previous_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$target/Contents/Info.plist" 2>/dev/null || true)"
        if [[ "$previous_id" != local.lumaview.viewer ]]; then
            echo "A different item already exists at $target" >&2
            rm -rf "$candidate"
            exit 1
        fi
        mv "$target" "$candidate/previous.app"
    fi
    if ! mv "$candidate/new.app" "$target"; then
        if [[ -e "$candidate/previous.app" ]]; then mv "$candidate/previous.app" "$target"; fi
        exit 1
    fi
    rm -rf "$candidate"
)
publish "$PWD/dist"
echo "Built $PWD/dist/LumaView.app"
if $install_app; then
    publish "$HOME/Applications"
    echo "Installed $HOME/Applications/LumaView.app"
fi
