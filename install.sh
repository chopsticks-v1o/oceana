#!/bin/bash
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
site_url="${OCEANA_URL:-https://oceana3d.vercel.app/}"
site_url="${site_url%/}/"
origin="$(printf '%s' "$site_url" | sed -E 's#^(https?://[^/]+).*#\1#')"
stage="$here/stage"
app="$stage/Oceana.app"
dest="$HOME/Applications/Oceana.app"

say() { printf '==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<USAGE
usage: ./install.sh            build, sign, install to ~/Applications and open
       ./install.sh --refresh  re-download the page into the installed app
       ./install.sh --mirror DIR  only download the page into DIR
USAGE
}

fetch() {
    curl -fsSL --retry 3 --connect-timeout 15 -A "Oceana-installer" "$1" -o "$2"
}

clean_ref() {
    local ref="$1"
    ref="${ref%%#*}"
    ref="${ref%%\?*}"
    case "$ref" in
        "$origin"/*) ref="${ref#"$origin"}" ;;
        //*|http:*|https:*|data:*|blob:*|mailto:*|javascript:*|about:*|"") return 1 ;;
    esac
    ref="${ref#./}"
    ref="${ref#/}"
    case "$ref" in
        *..*|"") return 1 ;;
    esac
    printf '%s\n' "$ref" | grep -Eq '^[A-Za-z0-9._~%@/+-]+$' || return 1
    printf '%s\n' "$ref"
}

refs_in_html() {
    grep -oE '(src|href|data-src|poster)="[^"]+"' "$1" | sed -E 's/^[a-z-]+="//; s/"$//' || true
    grep -oE "(src|href)='[^']+'" "$1" | sed -E "s/^[a-z]+='//; s/'\$//" || true
}

refs_in_code() {
    grep -oE '["'"'"'`(](\./|/)?assets/[A-Za-z0-9._~%@/+-]+' "$1" | sed -E 's/^.//' || true
    grep -oE 'url\([^)]+\)' "$1" | sed -E 's/^url\(["'"'"']?//; s/["'"'"']?\)$//' || true
    grep -oE '["'"'"'`]/[A-Za-z0-9._~%@/+-]+\.(js|mjs|css|json|glb|gltf|bin|png|jpe?g|webp|avif|ktx2|basis|hdr|exr|wasm|mp3|ogg|wav|m4a|mp4|webm|svg|ttf|otf|woff2?)["'"'"'`]' "$1" | sed -E 's/^.//; s/.$//' || true
}

sibling_refs() {
    local dir
    dir="$(dirname "$2")"
    if [ "$dir" = "." ]; then
        return 0
    fi
    grep -oE '["'"'"'`]\./[A-Za-z0-9._~%@+-]+\.(js|mjs|css|wasm|json)["'"'"'`]' "$1" | sed -E "s#^.\\./#${dir}/#; s/.\$//" || true
}

relative_prefix() {
    local dir
    dir="$(dirname "$1")"
    if [ "$dir" = "." ]; then
        printf './'
    else
        printf '%s' "$dir" | sed -E 's#[^/]+#..#g; s#$#/#'
    fi
}

rewrite_paths() {
    local file="$1" rel="$2" prefix
    prefix="$(relative_prefix "$rel")"
    sed -E \
        -e "s#(src|href)=\"/([^/\"][^\"]*)\"#\1=\"./\2\"#g" \
        -e "s#url\\(([\"']?)/([^/][^)]*)\\)#url(\1${prefix}\2)#g" \
        -e "s#([\"'\`])/assets/#\1./assets/#g" \
        -e 's#(<(script|link)[^>]*) crossorigin(="[^"]*")?#\1#g' \
        -e 's/__OCEAN_FPS=[0-9]+/__OCEAN_FPS=60/g' \
        -e 's/__OCEAN_FPS\?\?30/__OCEAN_FPS??60/g' \
        "$file" > "$file.tmp"
    mv "$file.tmp" "$file"
}

mirror() {
    local out="$1" queue seen rel ref target count=0 failed=0
    if [ -e "$out" ] && [ ! -f "$out/index.html" ]; then
        die "$out already exists and isn't an Oceana mirror, pick another folder"
    fi
    rm -rf "$out.partial"
    mkdir -p "$out.partial"
    queue="$out.partial/.queue"
    seen="$out.partial/.seen"
    : > "$queue"
    : > "$seen"

    say "Downloading $site_url"
    fetch "$site_url" "$out.partial/index.html" || die "couldn't download $site_url"
    printf 'index.html\n' >> "$seen"

    refs_in_html "$out.partial/index.html" >> "$queue"
    refs_in_code "$out.partial/index.html" >> "$queue"

    while [ -s "$queue" ]; do
        ref="$(head -n 1 "$queue")"
        tail -n +2 "$queue" > "$queue.tmp"
        mv "$queue.tmp" "$queue"
        rel="$(clean_ref "$ref")" || continue
        grep -Fxq "$rel" "$seen" && continue
        printf '%s\n' "$rel" >> "$seen"
        target="$out.partial/$rel"
        mkdir -p "$(dirname "$target")"
        if fetch "$origin/$rel" "$target"; then
            count=$((count + 1))
            printf '    %s\n' "$rel"
            case "$rel" in
                *.js|*.mjs|*.css|*.html|*.json)
                    refs_in_code "$target" >> "$queue"
                    sibling_refs "$target" "$rel" >> "$queue"
                    ;;
            esac
        else
            failed=$((failed + 1))
            rm -f "$target"
            printf '    skipped %s\n' "$rel"
        fi
    done

    while IFS= read -r rel; do
        case "$rel" in
            *.html|*.js|*.mjs|*.css)
                if [ -f "$out.partial/$rel" ]; then
                    rewrite_paths "$out.partial/$rel" "$rel"
                fi
                ;;
        esac
    done < "$seen"

    rm -f "$queue" "$seen"
    grep -q '<html' "$out.partial/index.html" || die "index.html doesn't look like a web page"
    rm -rf "$out"
    mv "$out.partial" "$out"
    say "Saved index.html and $count more file(s) to $out ($failed skipped)"
}

need() {
    command -v "$1" >/dev/null 2>&1 || die "$1 not found. $2"
}

write_plist() {
    cat > "$1" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>Oceana</string>
    <key>CFBundleIdentifier</key>
    <string>com.chopsticks.oceana</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Oceana</string>
    <key>CFBundleDisplayName</key>
    <string>Oceana</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST
}

stop_running() {
    if pgrep -x Oceana >/dev/null 2>&1; then
        say "Quitting the running copy"
        osascript -e 'tell application id "com.chopsticks.oceana" to quit' >/dev/null 2>&1 || pkill -x Oceana || true
        sleep 1
        pkill -x Oceana >/dev/null 2>&1 || true
    fi
}

check_mac() {
    [ "$(uname -s)" = "Darwin" ] || die "this part only runs on macOS"
    need curl "It ships with macOS."
    need swiftc "Install the Command Line Tools with: xcode-select --install"
    need codesign "Install the Command Line Tools with: xcode-select --install"
}

build() {
    check_mac
    say "Making the app bundle"
    rm -rf "$app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    write_plist "$app/Contents/Info.plist"
    plutil -lint "$app/Contents/Info.plist" >/dev/null
    printf 'APPL????' > "$app/Contents/PkgInfo"

    mirror "$app/Contents/Resources/site"

    say "Compiling Oceana.swift"
    swiftc -O -target arm64-apple-macos13 \
        -framework AppKit -framework WebKit -framework ServiceManagement \
        "$here/Oceana.swift" -o "$app/Contents/MacOS/Oceana"

    say "Signing"
    codesign --force --deep -s - "$app"
    codesign --verify --deep "$app"

    say "Installing to $dest"
    stop_running
    mkdir -p "$HOME/Applications"
    rm -rf "$dest"
    ditto "$app" "$dest"

    say "Opening Oceana"
    open "$dest"
    say "Done. Look for 🌊 in the menu bar."
}

refresh() {
    check_mac
    [ -d "$dest" ] || die "$dest isn't installed yet, run ./install.sh first"
    mirror "$stage/site-refresh"
    stop_running
    rm -rf "$dest/Contents/Resources/site"
    mv "$stage/site-refresh" "$dest/Contents/Resources/site"
    codesign --force --deep -s - "$dest"
    open "$dest"
    say "Offline copy refreshed"
}

case "${1:-}" in
    "") build ;;
    --refresh) refresh ;;
    --mirror)
        [ -n "${2:-}" ] || { usage; exit 1; }
        need curl "Install curl."
        mirror "$2"
        ;;
    -h|--help) usage ;;
    *) usage; exit 1 ;;
esac
