#!/bin/zsh -f
set -euo pipefail
cd -- "${0:A:h}"
mode=${1:-test}
[[ "$mode" == test || "$mode" == release ]] || { print -u2 'Usage: ./build.sh [test|release]'; exit 2; }

tmp=$(mktemp -d "${TMPDIR:-/tmp}/supercruise.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$tmp/modules}"
version=$(plutil -extract CFBundleShortVersionString raw -o - Source/Info.plist)
build=$(plutil -extract CFBundleVersion raw -o - Source/Info.plist)
icon=$(plutil -extract CFBundleIconFile raw -o - Source/Info.plist)
[[ "$icon" =~ '^[A-Za-z0-9_-]+\.icns$' ]] || exit 1
[[ "$version" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' && "$build" =~ '^[0-9]+$' ]] || exit 1
name="Supercruise-$version"
root="$tmp/$name"
bundle="Supercruise.app"
app="$root/$bundle"
exe="$app/Contents/MacOS/Supercruise"
runner="$app/Contents/Helpers/sc-run"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Helpers"
swiftc -parse-as-library -O -target arm64-apple-macosx14.0 Source/EventPipe.swift Tools/Run.swift -o "$runner"
codesign --force --sign - --identifier com.supercruise-mode.sc-run "$runner"
cp Source/Info.plist "$app/Contents/"
cp Codex-hooks.example.json "$app/Contents/Resources/"
iconset="$tmp/Supercruise.iconset"
mkdir "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Assets/Supercruise.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    sips -z "$((size*2))" "$((size*2))" Assets/Supercruise.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
swift Tools/BuildIcon.swift "$iconset" "$app/Contents/Resources/$icon"
plutil -convert xml1 -o - Codex-hooks.example.json >/dev/null
for cmd in *.command Tools/*.command; do zsh -n "$cmd"; done
swiftc -parse-as-library -O -target arm64-apple-macosx14.0 Source/*.swift -o "$exe"
codesign --force --sign - "$app"

verify() {
    local contents="$1/Contents"
    codesign --verify --strict "$1"
    [[ -x "$contents/Helpers/sc-run" ]]
    codesign --verify --strict "$contents/Helpers/sc-run"
    cmp "$runner" "$contents/Helpers/sc-run"
    cmp Source/Info.plist "$contents/Info.plist"
    cmp Codex-hooks.example.json "$contents/Resources/Codex-hooks.example.json"
    [[ -s "$contents/Resources/$icon" ]]
    cmp "$app/Contents/Resources/$icon" "$contents/Resources/$icon"
    [[ -x "$contents/MacOS/Supercruise" &&
       "$(plutil -extract CFBundleShortVersionString raw -o - "$contents/Info.plist")" == "$version" &&
       "$(plutil -extract CFBundleVersion raw -o - "$contents/Info.plist")" == "$build" ]]
}
verify "$app"

# Compile each test with the same non-entry-point sources as the app.
sources=(Source/*.swift)
sources=("${(@)sources:#Source/Supercruise.swift}")
for test in Tests/*Tests.swift; do
    print "Running ${test:t:r}"
    swiftc -parse-as-library "$sources[@]" "$test" -o "$tmp/test"
    if [[ "${test:t}" == RunnerTests.swift ]]; then
        "$tmp/test" "$runner"
    elif [[ "${test:t}" == SignalTests.swift ]]; then
        "$tmp/test" "$exe"
    else
        "$tmp/test"
    fi
done
print "Verified Supercruise $version (build $build)"

if [[ "$mode" == release ]]; then
    mkdir -p "$root/Source" "$root/Tests" "$root/Assets" "$root/Tools" Build
    cp Assets/Supercruise.png "$root/Assets/"
    cp -p Tools/BuildIcon.swift Tools/Run.swift Tools/Observation.md Tools/Observe.command "$root/Tools/"
    cp Source/*.swift Source/Info.plist "$root/Source/"
    cp Tests/*.swift "$root/Tests/"
    cp -p build.sh .gitignore README.md START-HERE.md Codex-hooks.example.json *.command "$root/"
    ditto -c -k --norsrc --keepParent "$root" "$tmp/$name.zip"
    ditto -x -k "$tmp/$name.zip" "$tmp/check"
    diff -qr "$root" "$tmp/check/$name"
    verify "$tmp/check/$name/$bundle"
    mv -f "$tmp/$name.zip" "Build/$name.zip"
    print "Verified Build/$name.zip"
fi
if [[ -d .git ]]; then
    missing=$(git ls-files --others --exclude-standard -- Source Tests Assets Tools "$bundle" build.sh .gitignore README.md)
    if [[ -n "$missing" ]]; then
        print -u2 "Include these untracked files before committing:"
        print -u2 -r -- "$missing"
    fi
fi
