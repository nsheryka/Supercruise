#!/bin/zsh
set -eu
cd -- "$(dirname "$0")"
sample="$PWD/Codex-hooks.example.json"
targetdir="$HOME/.codex"
target="$targetdir/hooks.json"
app="/Applications/Supercruise Mode.app/Contents/MacOS/Supercruise"
if [[ -n "${CODEX_HOME:-}" && "$CODEX_HOME" != "$targetdir" ]]; then
    print 'Custom CODEX_HOME detected. Use the manual merge instructions in START-HERE.md.'
    exit 1
fi
if [[ -L "$target" || -L "$targetdir" ]]; then
    print 'Symbolic link detected. No changes made.'
    exit 1
fi
if [[ -e "$target" ]]; then
    if [[ ! -f "$target" ]] || ! /usr/bin/cmp -s "$target" "$sample"; then
        print 'There is already a different hooks.json. No changes made. See START-HERE.md.'
        exit 1
    fi
    print "Remove the unchanged Supercruise event definitions in $target? Type REMOVE to confirm."
    read -r answer
    if [[ "$answer" == REMOVE ]] && /usr/bin/cmp -s "$target" "$sample"; then
        /bin/rm "$target"
        print 'Removed. Restart local Codex sessions.'
    fi
    exit 0
fi
if [[ ! -x "$app" || "$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "/Applications/Supercruise Mode.app/Contents/Info.plist")" != "0.4.0" ]]; then
    print 'Install Supercruise Mode 0.4.0 in Applications first.'
    exit 1
fi
if [[ -f "$targetdir/config.toml" ]] && /usr/bin/grep -Eq '^[[:space:]]*\[\[?[[:space:]]*hooks([.[:space:]]|\])' "$targetdir/config.toml"; then
    print 'Inline hooks detected. Review your existing configuration manually. No changes made.'
    exit 1
fi
/usr/bin/plutil -convert xml1 -o - "$sample" >/dev/null
print "This adds six user-wide command hooks to $target."
print 'Codex sends event JSON to Supercruise. The command reads event and session ID and saves no raw content.'
print 'The command is invoked even when lighting is off. No receiver runs while Supercruise is inactive.'
print 'Review these hooks before proceeding.'
/bin/cat "$sample"
print 'Type ADD to create the file. Any other response cancels.'
read -r answer
if [[ "$answer" == ADD ]]; then
    umask 077
    /bin/mkdir -p "$targetdir"
    setopt NO_CLOBBER
    /bin/cat "$sample" > "$target"
    print 'Restart Codex and review the commands in /hooks. Run this script again to remove the unchanged file.'
fi
