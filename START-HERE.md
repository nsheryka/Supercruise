# Supercruise Mode 0.4.9

**Apple silicon · macOS 14 or later**

## Install or update

1. Turn off any active session. If you use a SidePulse Pro with a custom `LEDS.LED` file, back it up before starting the app. Supercruise replaces that file when it sends a light pattern.
2. Copy **Supercruise Mode.app** from this folder with **Command–C**. Paste it into **Applications** with **Command–V** and choose **Replace**. Select the installed app in Finder and press **Command–I** to verify version **0.4.9**.
3. Use your existing shortcut. Leave **Run as Administrator** unchecked. If you have no shortcut yet, follow the setup instructions below.
4. Read the permission prompt. Choose **Set Up Once** and approve the macOS administrator dialog if you want password-free toggles. The red badge appears when the power controller confirms the change.
5. Toggle off, then on again. Verify the badge disappears and reappears without another password prompt.

This local build is ad hoc signed. If macOS blocks the download, build the app from the included source using the instructions below.

## SidePulse Pro lighting

Supercruise can control one eight-LED SidePulse Pro. The accessory is optional. Lighting and local event reception start **on**. Codex hook installation requires separate confirmation. No vendor installer, background service, firmware upgrade or extra power authorization is needed.

1. Turn on Supercruise with your usual shortcut. Click the red badge and choose **SidePulse Lighting…**. You can also open the app directly from Finder and choose **SidePulse Lighting…** while Supercruise is inactive.
2. Pick a rule. The eight-light preview works without a card. The **SidePulse default** switch takes effect immediately and saves your choice for future Supercruise sessions. The badge menu changes the same setting. Neither changes sleep control or the card’s power-up animation. Enabling writes the current saved pattern to the card. If macOS asks, allow access to removable volumes. To keep your own light program, turn the switch off before connecting the card.
3. Choose **Test on card · 10s** to temporarily send the selected rule, including unsaved edits. The test returns to the current saved rule on timeout, cancellation or closing the editor. A live warning overrides a test. **Save** applies your rules and event preference. **Cancel** discards these edits. Neither button reverses the immediately applied master switch.
4. Use **+** to add, the two overlapping squares to duplicate, **−** to delete, and the arrows to reorder. Each row keeps its own event, effect, color, speed and enabled state. There is no fixed row count. For multiple rows with the same event, the highest enabled row wins. Use the checkbox to keep alternate versions ready.
5. Select On, Off, Flash, Pulse, Ping Pong, either horizontal direction, center out, edges to center or rainbow scroll. All animated effects have a 0.1–2.0 Hz slider in 0.1 Hz increments. **Ping Pong** moves a single light from one end to the other and back. The default **Supercruise active** rule uses red at **0.5 Hz**, one round trip every two seconds. The card controls timing, so frame rounding and LED brightness can differ slightly from the preview. Scroll directions follow increasing LED indices from left to right. Use the opposite option if the viewing angle reverses the strip.
6. Use the preset chips including orange, the wheel, or precise 0–255 red, green and blue controls. The readout shows the corresponding six-digit hex color. Off and rainbow ignore the individual color.

### How long task results stay lit

In **SidePulse Lighting…**, select a task result, set **Duration** to 1–600 seconds or check **Until next activity**, then click **Save**. The checkbox grays out the seconds field and keeps the value for later. Each rule has its own timer. If more than one rule matches, the first enabled one controls both the pattern and duration.

| Rule | Default | Trigger |
| --- | --- | --- |
| Task completed | 10 seconds | A normal `Stop` event |
| Task failed | 60 seconds | An explicit `error` signal or a sender that reports `StopFailure` |
| Task interrupted | 10 seconds | Cancelling an active turn in a client that sends `Interrupt` |

The next agent reporting work, waiting for input or sending another result replaces the previous result. **Clear Agent Status** clears it immediately. Warnings, custom signals and ongoing work have higher priority. A temporary warning or custom pattern can cover a held result. Timed results continue counting down during that interval. Turning off event reception or ending Supercruise clears results.

**Agent awaiting input** lasts until the agent resumes, ends, expires or is cleared. **Expire after** applies to active agents, independently of result timers. **Frequency** sets animation speed. **Test on card** runs for 10 seconds and **Test Agent Events** runs for 3 seconds per stage. To check an actual timer, finish a task or send a manual signal below.

### SidePulse in Finder

**Hide SidePulse drive from Finder** starts **on**. Open **SidePulse Lighting…** and uncheck it to show the drive again. This choice saves immediately, even if you click **Cancel**. It works independently of the lighting switch and keeps your existing rules. The status beside the checkbox reports the mount result.

Supercruise checks the drive when you start a session, open the lighting editor, wake the Mac during a session or reconnect the card while the app is active. It verifies a single SidePulse Pro and briefly remounts that volume with the macOS `nobrowse` option when needed. The lights still use the mounted drive. To open it directly, press **Command–Shift–G** in Finder and enter `/Volumes/SidePulse` (or the actual volume name). Your other drives and Finder settings stay unchanged.

If the drive is busy, close open files on the card and click **Retry**. Supercruise never forces an unmount. If macOS refuses the hidden mount, it tries a normal mount. If both fail, reconnect the card. The setting persists across restarts, but macOS can show the icon again after a reboot or a reconnect while Supercruise is closed. Start a session or open the lighting editor to reapply it.

### What triggers a light

The badge and shortcut remain responsible for power. Supercruise sends short [LED programs](https://github.com/inteliwear/sidepulse/blob/main/LEDS_FORMAT.md) directly to the existing card file and lets the controller animate them. When the light program stays the same, Supercruise reads a fresh status sector about every 55 seconds. It compares the card’s uptime and identity with the previous reading and resends the current rule after a detected reset or card replacement. A system wake also triggers a refresh. A healthy check leaves an animation running. These checks cannot measure actual LED output. It never writes `INIT.LED`, touches firmware or blocks ejection. The app expects one writable FAT volume named SidePulse or SidePulsePro containing valid Pro status and an existing LEDS.LED. If a write fails, check the badge menu. An active session retries after ten seconds, including after a failed request to switch the lights off. Normal shutdown allows two extra attempts after a failed final write. These retries require a responding card. After ten seconds a delayed operation is flagged in the badge menu and Agent Activity. Writes wait for the current operation to finish so they cannot race a remount. A card error does not hold up the power watchdog.

| Priority | Event | Behavior |
| --- | --- | --- |
| 1 | Low battery or thermal warning | Starts at 20% on battery or fair thermal pressure. At 15% on battery or serious/critical heat automatic shutoff takes priority. The app attempts to send a final warning. Power restoration proceeds without waiting for the disk. |
| 2 | Custom event | Add a custom rule and set its key, for example `build`. Matching local signals display for ten seconds. |
| 3 | Agent awaiting input | A received PermissionRequest takes priority over multiple agents. A different turn cannot dismiss it. An ordinary chat question may send no event. |
| 4 | Multiple agents working | Two or more active identities. Different turns can share a session. Identical session and turn pairs count as one. |
| 5 | Agent working | A prompt or tool event for an active session. |
| 6 | Task completed, interrupted or failed | Rainbow, cyan flash or orange flash, respectively. Each has its own duration or hold option. The six standard hooks do not report a definitive failure. Waiting for permission and idle expiry do not count as interruptions. |
| 7 | Lid closed | Optional additional event while the session continues with the lid closed. |
| 8 | Supercruise active | Default while the red badge is on. |

**Supercruise inactive** is a final command on normal shutdown. By default it turns the lights off. If you choose an animation, the card may continue it while powered. Switching SidePulse off requests a blackout even when you have a different inactive pattern. No listener remains running when Supercruise quits. A disconnection, abrupt exit or disk failure can leave a previous pattern visible, so use the badge to check the real power state.

Firmware 1.1.17 has a [reported sleep/wake filesystem problem](https://github.com/inteliwear/sidepulse/issues/118) on another macOS version. Test with saved work and the lid open first. This app performs serial, in-place writes off the power-monitoring thread and avoids per-frame writes. It cannot guarantee that macOS or the card will never stall.

### Optional local agent events

Supercruise responds to events received on this Mac. Which hooks reach it depends on the client and execution mode. A desktop window alone does not guarantee that the chat runs local hooks. [Cloud-coordinated Work tasks](https://learn.chatgpt.com/docs/config-file/config-sample) can use local tools without running local command hooks.

1. Start Supercruise, turn on **SidePulse default**, select **Receive local agent and custom events** and click **Save**. Reopen **SidePulse Lighting…** and look for **Listening**. Both the app and local senders use the same owner-only channel, including when you start Supercruise from Shortcuts.
2. Click **Test Agent Events**. A separate local sender checks the connection. Once the app hears back, it previews the saved working and completion rules for three seconds each, then restores the current rule. The defaults scroll green from the center outward, then scroll a rainbow. Safety warnings take priority. The test does not need Codex and does not count as a hook. The test reports sender receipt and card writes separately. A confirmed write means the card accepted the program. It cannot verify physical light output.
3. Choose **Set Up Codex…** from the installed copy in Applications. Review the command and select **Create Hooks** to add six user-wide commands to the app’s Codex folder, normally `~/.codex/hooks.json`. Creating hooks is separate from saving or cancelling rule edits. When the hook file matches the template, the button changes to **Review Setup…**. If other hooks exist, follow the manual merge instructions below. Codex still needs your approval before it runs the commands.
4. Restart your local Codex sessions. Review the commands in **Settings → Hooks** in the desktop app or `/hooks` in the terminal. Trust only the commands you recognize. Ask the local client to work for several seconds. Look for **Last hook** with the current time, then **Task completed**. When work and completion arrive together, the working rule gets a brief display interval before completion. Warnings and higher-priority activity still take precedence.
5. Open **Agent Activity…** to compare clients or troubleshoot missing events.

### When Terminal works but a ChatGPT desktop chat is silent

A desktop window can run a local session or a cloud-coordinated session with access to your Mac. Only local sessions run the user’s command hooks. See [OpenAI’s hook support guide](https://learn.chatgpt.com/docs/hooks#hooks-with-cloud-orchestration).

1. Check **Listening** and run **Test Agent Events**. If it works and a Terminal task adds rows in **Agent Activity…**, the local sender and listener are working. Reinstalling hooks will not enable them in a cloud-coordinated chat.
2. For a chat that uses local tools but sends no hooks, open **Agent Activity… → Work Mode… → Copy Instructions**. Paste the text into that chat. The agent can then send explicit signals on this Mac. Use this only in chats without automatic hooks to avoid counting a task twice.
3. Look for **Work signal** in the Source column. These messages do not change **Last hook**. The sender hashes the local thread ID and skips the message if the ID is unavailable. Different thread IDs count separately. The app does not read conversations or watch other windows.

This option depends on the agent following the instructions. It cannot reliably report an unexpected stop, a permission prompt that blocks the agent or a task without local tools. **Clear Agent Status** or idle expiry removes stale activity. Use local Codex for automatic hooks.

### Diagnose two windows

1. Open **Agent Activity…** from the badge. Confirm **Listening**. Use **Clear History** for a fresh event list. It leaves current activity intact. **Clear Agent Status** instead resets active and temporary light states without cancelling any actual work.
2. Start a longer task in window A. Look for **UserPromptSubmit** or **PreToolUse**. Start another in B before A finishes. Compare **Session** and **Turn**. Different complete pairs count separately, even with a shared session. With the defaults, two working agents scroll blue from the edges toward the center.
3. Leave a permission prompt open. Look for **PermissionRequest**. The affected row should read **Awaiting input** and the selected rule should be amber. Another turn can keep working. For the waiting turn, PreToolUse alone keeps the wait active. PostToolUse, a new prompt or a terminal event can end it.
4. If only one window adds rows, check its counterpart’s hook configuration and execution mode. If a prompt adds no PermissionRequest row, Supercruise has no permission signal for that prompt. If both windows have the same pair, the app cannot distinguish them. Source labels are hints from the sender environment. **Local hook** means the client was not identified.
5. **Missing** means no session ID arrived. A turn alone can still distinguish work. A dash in **Turn** means no turn ID was supplied. When both are missing, otherwise unidentified events share a fallback. **Ambiguous ID** means an incomplete event matched several active turns and was ignored.

**Expire after** saves immediately. Choose **15 min**, **30 min**, **1 hr** (default), **2 hr**, **4 hr**, **8 hr** or **24 hr**. Each agent’s timer restarts when Supercruise receives another activity event for it. If the timer runs out, Supercruise removes that agent from the active list and updates the lights. Expiry does not cancel the task.

The top section shows the selected rule and why it won, with hardware confirmation separate from the selection. The active table counts up to 128 concurrent identities. The newest 100 events appear in memory, including self-test results and expiry. Clear History removes the recent list. Active rows keep their latest event until cleared or expired. Switching off reception or ending Supercruise clears both.

**Existing configuration and removal.** Neither installer overwrites existing hooks. If you use inline commands or other definitions, merge the entries from `Codex-hooks.example.json` into the matching arrays without duplicating commands. If a client uses a custom `CODEX_HOME`, check its path against the one shown by setup. To remove the unchanged default file, run **Codex Events.command** from this folder and type `REMOVE`. If you merged hooks, remove only the Supercruise entries. Restart local sessions after changes. Turning the receiver off alone leaves the commands installed. See the [Codex hooks guide](https://developers.openai.com/codex/hooks/).

**Manual signals.** For a quick test with the session active, run one of the following lines at a time in Terminal.

```sh
sc="/Applications/Supercruise Mode.app/Contents/MacOS/Supercruise"
"$sc" --event working one
"$sc" --event working two
"$sc" --event waiting one
"$sc" --event done one
"$sc" --event done two
"$sc" --event interrupted one
"$sc" --event error one
"$sc" --event custom build
```

Once configured, Codex invokes the short-lived sender for each selected event, including when lighting is off. Hook JSON can contain sensitive data. The command reads the event name, session and turn IDs in memory and drops payloads over 4 MiB. The owner-only local pipe carries the event, a source hint and hashed IDs. Only eight characters of each hash are displayed. Manual custom keys are sent as entered. Prompts and tool results are discarded. Event history is never written to disk. Settings are saved locally in the app’s user defaults. No network access is required. Events sent before the listener starts are missed. Use **Clear Agent Status** in the badge menu to reset them.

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

## Test and package

Run `./build.sh` from the repository to compile and verify the app and run all seven suites. Tests use simulated power commands, simulated remounts and isolated event pipes. They do not change live power settings or write to a real SidePulse.

Run `./build.sh release` to also package the signed app, source, tests, setup commands and documentation in `Build/Supercruise-0.4.9.zip`. The script extracts and checks the archive before publishing it locally. It leaves the installed app and the repository app alone. Check the untracked-file warning before committing.

The watchdog arms its exit handler before changing power settings and only restores sleep after a successful change. A separate short-lived copy of the executable handles Finder visibility. It waits for macOS to complete the unmount and remount, even if the main app exits. If macOS stalls, LED writes wait behind the pending operation. Power monitoring and restoration remain independent.

## Build locally

From the expanded folder in Terminal, with Xcode command-line tools installed, run the following. It creates a fresh app in a separate build directory. Move that app into Applications.

```sh
bundle="Build/Supercruise Mode.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp Codex-hooks.example.json "$bundle/Contents/Resources/"
cp Source/Info.plist "$bundle/Contents/Info.plist"
swiftc -parse-as-library -O -target arm64-apple-macosx14.0 \
    Source/*.swift -o "$bundle/Contents/MacOS/Supercruise"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
```
