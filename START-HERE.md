# Supercruise Mode 0.3.0

**Apple silicon · macOS 14 or later**

## Install or update

1. Turn off any active session. If version 0.1.0 gave a startup error, dismiss it and quit **Supercruise** in Activity Monitor if it is still running. That version can stay open without a badge.
2. Drag **Supercruise Mode.app** from this folder to **Applications** and choose **Replace**. Select the installed app in Finder and press **Command–I** to verify version **0.3.0**.
3. Use your existing shortcut. Leave **Run as Administrator** unchecked. If you have no shortcut yet, follow the setup instructions below.
4. Read the permission prompt. Choose **Set Up Once** and approve the macOS administrator dialog if you want password-free toggles. The red badge appears when the power controller confirms the change.
5. Toggle off, then on again. Verify the badge disappears and reappears without another password prompt.

This local build is ad hoc signed. If macOS blocks the download, build the app from the included source using the instructions below.

## What Set Up Once authorizes

Supercruise adds a file named `supercruise-<numeric user ID>` to `/private/etc/sudoers.d`. The rule allows any process running under your Mac account to run these two commands as root without a password.

```sh
/usr/bin/pmset -a disablesleep 1
/usr/bin/pmset -a disablesleep 0
```

The installer validates the rule with macOS's visudo. Supercruise stores no password. During use, the app runs its monitor under your account and checks the sleep setting directly through IOKit. If a policy blocks the command, the app reports the error.

**To revoke access** turn Supercruise off, open it directly from Applications, choose **Remove Authorization…** and authenticate. Do this before deleting the app. The permission file persists independently of the app. If you already deleted the app, reinstall the same version and use Remove Authorization.

## Set up a new keyboard shortcut

Double-click **Create Shortcut.command**. With your confirmation, it asks Apple to sign the one-action shortcut and opens it for import. Choose **Add Shortcut**, open its details, click **Add Keyboard Shortcut**, and press an unused combination such as **Control–Option–Command–S**.

For manual setup, create a shortcut named **Supercruise Mode**. Add a **Run Shell Script** action, paste this line, and assign the keyboard shortcut as above.

```sh
/usr/bin/open -g -a "/Applications/Supercruise Mode.app" 'supercruise-mode://toggle'
```

If Shortcuts blocks shell scripts, enable **Allow Running Scripts** in **Shortcuts → Settings → Advanced**. Keep **Run as Administrator** off.

## Everyday use

- **Start** by pressing your hotkey. Wait for the red **SUPERCRUISE MODE** badge before closing the lid.
- **Close the lid** to request display sleep. Supercruise skips the request while an external display is online because it could blank that screen too. Opening the lid keeps your session active.
- **Check the display** by clicking the badge after reopening. “Display sleep observed” means macOS reported sleep during the closure. “Unconfirmed” means the command ran but the app could not verify that the panel slept. The app makes up to three attempts per closure and can reissue the request after a screen wake.
- **Stop** by pressing the same hotkey or clicking the badge and choosing **Turn Off Supercruise Mode**. Click outside the menu to keep working. The app verifies that normal sleep is allowed, removes the badge and exits.

## First battery test

Use the unplugged Mac without an external display. Keep it ventilated. Turn on Supercruise and start this in Terminal. Close the lid for about 45 seconds after the first two timestamps appear.

```sh
for i in {1..15}; do
    sleep 2
    date '+%H:%M:%S'
done
```

After reopening, look for 15 timestamps roughly two seconds apart and check the badge menu for display sleep. They measure separate outcomes. To inspect recent display events, run `pmset -g log | grep -i 'Display is turned' | tail -10` and compare the times. Tasks using a network connection or interacting with an unlocked screen may pause if those become unavailable.

## Automatic shutoff and recovery

Supercruise prevents system sleep until you stop it or a safeguard ends the session. Keep the Mac out of enclosed bags while it is working.

- On battery, the cutoff is **15% or lower**. On AC power a low charge alone allows the session to continue. Serious or critical thermal pressure ends the session on either power source.
- Repeated sensor failures or repeated errors from the display command end the session. An unconfirmed display request is shown in the menu. Automatic shutoff restores macOS sleep behavior and allows running tasks to pause.
- A separate watchdog restores the sleep setting if the app exits unexpectedly or stops checking in for about 30 seconds. The app and watchdog run only during a session. The watchdog uses a lock in your account’s temporary folder to prevent overlapping sessions.
- If system sleep was already disabled, the app declines to start. After a failed restore, use the badge to retry. If a hard shutdown interrupted both processes, run `pmset -g` in Terminal. If you see `SleepDisabled 1` from Supercruise, run `sudo pmset -a disablesleep 0` to restore normal sleep.

## Build locally

From the expanded folder in Terminal, with Xcode command-line tools installed, run the following. It creates a fresh app in a separate build directory. Move that app into Applications.

```sh
bundle="Build/Supercruise Mode.app"
mkdir -p "$bundle/Contents/MacOS"
cp Source/Info.plist "$bundle/Contents/Info.plist"
swiftc -parse-as-library -O -target arm64-apple-macosx14.0 \
    Source/*.swift -o "$bundle/Contents/MacOS/Supercruise"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
```
