#!/bin/zsh -f
set -eu
app="/Applications/Supercruise Mode.app"
if [[ ! -d "$app" ]]; then
    print "Move Supercruise Mode.app to Applications first, then run this again."
    exit 1
fi
print "This creates a one-action shortcut that toggles Supercruise Mode."
print "Apple receives the shortcut for signing. You can also create it manually using START-HERE.md."
read -r "answer?Create and open the shortcut for import? [y/N] "
[[ "$answer" == [Yy] ]] || exit 0
folder=$(/usr/bin/mktemp -d)
cat > "$folder/input.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>WFWorkflowName</key><string>Supercruise Mode</string>
    <key>WFWorkflowMinimumClientVersion</key><integer>900</integer>
    <key>WFWorkflowTypes</key><array/>
    <key>WFWorkflowActions</key>
    <array>
        <dict>
            <key>WFWorkflowActionIdentifier</key><string>is.workflow.actions.runshellscript</string>
            <key>WFWorkflowActionParameters</key>
            <dict>
                <key>Shell</key><string>/bin/zsh</string>
                <key>Script</key><string>/usr/bin/open -g -a "/Applications/Supercruise Mode.app" 'supercruise-mode://toggle'</string>
            </dict>
        </dict>
    </array>
</dict>
</plist>
PLIST
/usr/bin/plutil -convert binary1 "$folder/input.plist" -o "$folder/input.shortcut"
/usr/bin/shortcuts sign --mode anyone --input "$folder/input.shortcut" --output "$folder/Supercruise Mode.shortcut"
/usr/bin/open "$folder/Supercruise Mode.shortcut"
print "After importing, open Shortcut Details and choose Add Keyboard Shortcut."
