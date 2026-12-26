<img src="Assets/Supercruise.png" width="84" alt="Supercruise">

# Supercruise

Supercruise keeps your MacBook awake with the lid closed, even on battery. Press a keyboard shortcut, wait for the red **SUPERCRUISE MODE** badge, then close the lid while a download or long task finishes. Press the shortcut again to restore normal sleep. Opening the lid leaves Supercruise on.

Requires an Apple silicon MacBook with macOS 14 or later. Keep it ventilated and turn Supercruise off before putting it in a bag.

On battery, Supercruise restores normal sleep at **15% charge or less**. It also restores normal sleep if macOS reports **serious or critical heat**, even while plugged in.

## Set up Apple Shortcuts

1. If you use a SidePulse Pro with a custom `LEDS.LED` file, back it up before starting Supercruise. Copy **Supercruise.app** to **Applications**.
2. In **Shortcuts → Settings → Advanced**, enable **Allow Running Scripts**.
3. Double-click **Create Shortcut.command** in this folder. Type **y** and press **Return** to send the shortcut to Apple for signing. When Shortcuts opens, click **Add Shortcut**.
4. Open **Supercruise** in Shortcuts. Leave **Run as Administrator** unchecked. Open **Shortcut Details** ⓘ, click **Add Keyboard Shortcut**, and press an unused combination such as **Control–Option–Command–S**.
5. Press your shortcut. Allow the script if prompted, choose **Set Up Once**, and approve the administrator prompt. Check that the badge appears, then press again to make it disappear.

**Manual alternative to step 3**

In Shortcuts, click **+**, name it **Supercruise**, and add one **Run Shell Script** action. Select **zsh**, paste the following line, then continue with step 4.

```sh
/usr/bin/open -g -a "/Applications/Supercruise.app" 'supercruise-mode://toggle'
```

## Optional SidePulse Pro

The SidePulse Pro puts eight lights in your MacBook’s SD card slot. By default, a red light travels across the strip and back every two seconds while Supercruise is on. Click the badge → **SidePulse Lighting…** to change colors, animations and timing.

**Automatic detection is on by default.** Supercruise checks local Codex task status while lighting and Supercruise are on. It never reads your prompts or replies. Look in **Agent Activity…** for a green working light, blue for two or more agents and a rainbow when work finishes. An orange failure keeps flashing even if another agent starts working. If you stop your only task and the app receives an interruption, the lights flash cyan for ten seconds before returning to red.

**The first matching rule wins.** Use the arrows to reorder rules. **Persistent** hides the duration. **Timeout** lets you choose 1–600 seconds. **Expires on timeout** also applies the shared **Expire after** limit, which defaults to one hour. It starts checked for every rule except **Supercruise active**.

**Optional hooks improve coverage**, especially permission alerts. Leave **Receive local agent and custom events** on and choose **Set Up Codex… → Create Hooks**. Restart Codex and review the commands in **Settings → Hooks** or `/hooks` in Terminal. Turning off the receiver still lets **Agent Activity…** show automatically detected tasks.

For SidePulse feedback in a new ChatGPT or Codex desktop chat, choose **Run on my computer** when offered. Cloud chats can leave no local record and send no hooks. Open **Agent Activity… → Work Mode…** for an optional workaround.

See [START-HERE.md](START-HERE.md) for SidePulse setup, automatic shutoff, troubleshooting, and removing the one-time authorization.
