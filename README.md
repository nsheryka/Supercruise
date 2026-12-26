# Supercruise Mode

Supercruise keeps your MacBook awake with the lid closed, even on battery. Press a keyboard shortcut, wait for the red **SUPERCRUISE MODE** badge, then close the lid while a download or long task finishes. Press the shortcut again to restore normal sleep. Opening the lid leaves Supercruise on.

Requires an Apple silicon MacBook with macOS 14 or later. Keep it ventilated and turn Supercruise off before putting it in a bag.

On battery, Supercruise restores normal sleep at **15% charge or less**. It also restores normal sleep if macOS reports **serious or critical heat**, even while plugged in.

## Set up Apple Shortcuts

1. If you use a SidePulse Pro with a custom `LEDS.LED` file, back it up before starting Supercruise. Copy **Supercruise Mode.app** to **Applications**.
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

This eight-light accessory fits in the MacBook’s SD card slot. Lighting and local event reception are on by default. While Supercruise is active, a red light travels across the strip and back every two seconds. Click the red badge → **SidePulse Lighting…** to customize the lights. For **Task completed**, **Task failed** and **Task interrupted**, choose a duration or **Until next activity**, then click **Save**.

To see Codex activity, choose **Set Up Codex… → Create Hooks** in **SidePulse Lighting…**. Restart Codex and review the commands in **Settings → Hooks** or `/hooks` in Terminal. **Review Setup…** means the hooks are already configured.

If Terminal works but a ChatGPT desktop chat shows no events, open **Agent Activity… → Work Mode…**. Cloud-coordinated chats skip local hooks. The guide lets you copy optional instructions for a chat with access to your Mac.

See [START-HERE.md](START-HERE.md) for SidePulse setup, automatic shutoff, troubleshooting, and removing the one-time authorization.
