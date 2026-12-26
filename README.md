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

**When you start a new chat in the ChatGPT desktop app, choose “On your computer” for automatic agent lights.** Check each new chat, even in the same project.

| Where you start the task | Automatic SidePulse agent lights |
| --- | --- |
| ChatGPT or Codex mode → **On your computer** | Yes, for local tasks Supercruise detects on this Mac. |
| ChatGPT or Codex mode → **In the cloud** | No. The lights still show Supercruise status and local tasks. |
| Codex running locally in Terminal | Yes. Start Codex on the same Mac. |

**Automatic detection is on by default.** Supercruise checks local Codex task status while lighting and Supercruise are on. It never reads your prompts or replies. Look in **Job Activity…** for a green working light, blue for two or more working jobs and a rainbow when work finishes. An orange failure keeps flashing even if another agent starts working. If you stop your only task and the app receives an interruption, the lights flash cyan for ten seconds before returning to red.

**The first matching rule wins.** Use the arrows to reorder rules. **Persistent** hides the duration. **Timeout** lets you choose 1–600 seconds. **Expires on timeout** also applies the shared **Expire after** limit, which defaults to one hour. It starts checked for every rule except **Supercruise active**.

**Optional hooks improve coverage**, especially permission alerts. Leave **Receive local job and custom events** on and choose **Set Up Codex… → Create Hooks**. Restart Codex and review the commands in **Settings → Hooks** or `/hooks` in Terminal. Turning off the receiver still lets **Job Activity…** show automatically detected tasks.

### Track a Terminal job

Click the badge → **Job Activity… → Install sc-run**. This copies a small command to `~/.local/bin/sc-run` for your account. Leave **Receive local job and custom events** on. No hooks or custom lighting rules are needed.

Try `sc-run sleep 20` in Terminal. For a real job, put `sc-run` in front of the command you normally use. You can give it a name, for example `sc-run --name "CFD run" ./Allrun`. Each run counts once. With the default lights, one solver is green, a solver plus a working agent is blue, and the last successful finish gives you a rainbow.

If Terminal can’t find the command, open **Job Activity… → Manage sc-run… → Add ~/.local/bin to zsh PATH**, then open a new Terminal window. See [Terminal setup and examples](START-HERE.md#track-terminal-jobs) for details.

See [START-HERE.md](START-HERE.md) for SidePulse setup, [troubleshooting a silent chat](START-HERE.md#when-terminal-works-but-a-chatgpt-desktop-chat-is-silent), automatic shutoff and removing the one-time authorization.

The app icon is a crop of the [XB-1 schlieren photograph](https://boomsupersonic.com/media-assets/xb-1-supersonic-flight) by NASA and Boom Supersonic.
