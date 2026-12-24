# Supercruise Mode

Supercruise keeps your MacBook awake with the lid closed, even on battery. Press a keyboard shortcut, wait for the red **SUPERCRUISE MODE** badge, then close the lid while a download or long task finishes. Press the shortcut again to restore normal sleep. Opening the lid leaves Supercruise on.

Requires an Apple silicon MacBook with macOS 14 or later. Keep it ventilated and turn Supercruise off before putting it in a bag.

## Set up Apple Shortcuts

1. Copy **Supercruise Mode.app** to **Applications**.
2. In **Shortcuts → Settings → Advanced**, enable **Allow Running Scripts**.
3. Double-click **Create Shortcut.command** in this folder. Type **y** and press **Return** to send the shortcut to Apple for signing. When Shortcuts opens, click **Add Shortcut**.
4. Open **Supercruise Mode** in Shortcuts. Leave **Run as Administrator** unchecked. Open **Shortcut Details** ⓘ, click **Add Keyboard Shortcut**, and press an unused combination such as **Control–Option–Command–S**.
5. Press your shortcut. Allow the script if prompted, choose **Set Up Once**, and approve the administrator prompt. Check that the badge appears, then press again to make it disappear.

**Manual alternative to step 3**

In Shortcuts, click **+**, name it **Supercruise Mode**, and add one **Run Shell Script** action. Select **zsh**, paste the following line, then continue with step 4.

```sh
/usr/bin/open -g -a "/Applications/Supercruise Mode.app" 'supercruise-mode://toggle'
```

## Optional SidePulse Pro

This eight-light accessory fits in the MacBook’s SD card slot. With local Codex events enabled, its lights show when an agent is working, waiting for permission, or finished. Click the red badge → **SidePulse Lighting…** to customize the lights. Under **Task completed**, set **Duration** in seconds and click **Save**.

See [START-HERE.md](START-HERE.md) for SidePulse setup, automatic shutoff, troubleshooting, and removing the one-time authorization.
