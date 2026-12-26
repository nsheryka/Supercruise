# Supercruise 0.6.0

**Apple silicon · macOS 14 or later**

## Install

1. Turn off any active session. If you use a SidePulse Pro with a custom `LEDS.LED` file, back it up before starting the app. Supercruise replaces that file when it sends a light pattern.
2. Copy **Supercruise.app** into **Applications**. If there is already a copy with that name, choose **Replace**. Select the installed app and press **Command–I** to verify version **0.6.0**.
3. Follow [Set up a new keyboard shortcut](#set-up-a-new-keyboard-shortcut) to add the toggle in Apple Shortcuts.
4. Leave **Run as Administrator** unchecked. Use your shortcut. If prompted, choose **Set Up Once** and approve the administrator dialog for password-free toggles. Verify the red **SUPERCRUISE MODE** badge appears and disappears when you toggle.

This beta is ad hoc signed and has not been notarized by Apple. If macOS blocks the downloaded app, follow your organization’s software policy. You can also build the app from the included source using the instructions below.

## SidePulse Pro lighting

Supercruise can control one eight-LED SidePulse Pro. The accessory is optional. Lighting, automatic detection and local event reception start **on**. A saved choice to disable detection is respected. Codex hook installation requires separate confirmation. No vendor installer, background service, firmware upgrade or extra power authorization is needed.

### Where agent lights work

In the ChatGPT desktop app, open a **new chat**, choose **ChatGPT** or **Codex** mode, then look for the choice of where to run the task. Select **On your computer** for automatic SidePulse feedback. Two chats in the same project can have different settings.

| Where the task runs | What to expect in Job Activity |
| --- | --- |
| **On your computer** in ChatGPT or Codex mode | **Local detection** can show working and finished tasks. Optional hooks can also report permission requests and other events. |
| **In the cloud** in either mode | No automatic status for that chat. Supercruise cannot follow the cloud task through its local history reader or local command hooks, even if the chat can use tools on your Mac. |
| Codex running locally in Terminal on this Mac | **Local detection** works without a desktop chat. If you enable hooks you may see both sources for the same task. |

The choice affects agent feedback only. The red Supercruise light, battery and heat warnings, and lights for other local tasks still work while you use a cloud chat.

### Set up the lights

1. Turn on Supercruise with your usual shortcut. Click the red badge and choose **SidePulse Lighting…**. You can also open the app directly from Finder and choose **SidePulse Lighting…** while Supercruise is inactive.
2. Pick a rule. The eight-light preview works without a card. The **SidePulse default** switch takes effect immediately and saves your choice for future Supercruise sessions. The badge menu changes the same setting. Neither changes sleep control or the card’s power-up animation. Enabling writes the current saved pattern to the card. If macOS asks, allow access to removable volumes. To keep your own light program, turn the switch off before connecting the card.
3. Choose **Test on card · 10s** to temporarily send the selected rule, including unsaved edits. The test returns to the current saved rule on timeout, cancellation or closing the editor. A live warning overrides a test. **Save** applies your rules and both event checkboxes. **Expire after** saves immediately. **Cancel** discards these edits. Neither button reverses the immediately applied master switch.
4. Use **+** to add, the two overlapping squares to duplicate, **−** to delete, and the arrows to reorder. Each row keeps its own event, effect, color, speed and enabled state. There is no fixed row count. The highest enabled matching rule wins. Keep **Supercruise active** below the events you want to see. For duplicate events or identical custom keys, only the highest enabled preset participates. Disable it to use the next preset.
5. Select On, Off, Flash, Pulse, Ping Pong, either horizontal direction, center out, edges to center or rainbow scroll. All animated effects have a 0.1–2.0 Hz slider in 0.1 Hz increments. **Ping Pong** moves a single light from one end to the other and back. The default **Supercruise active** rule uses red at **0.5 Hz**, one round trip every two seconds. The card controls timing, so frame rounding and LED brightness can differ slightly from the preview. Scroll directions follow increasing LED indices from left to right. Use the opposite option if the viewing angle reverses the strip.
6. Use the preset chips including orange, the wheel, or precise 0–255 red, green and blue controls. The readout shows the corresponding six-digit hex color. Off and rainbow ignore the individual color.

### Timing and expiry

Each rule has the same controls. Select the rule, make your changes, then click **Save**.

- **Persistent** has no duration field. The pattern remains eligible while its condition holds or until the result clears.
- **Timeout** shows **Duration**. Set 1–600 seconds. Returning to Persistent hides the field and remembers the number.
- **Expires on timeout** applies the shared **Expire after** limit to this rule. It starts checked on every rule except **Supercruise active**. An unchecked rule can still have a duration. If both timers apply, the shorter one wins.

**Expire after** starts at **1 hr**. Changing it in **SidePulse Lighting…** or **Job Activity…** immediately updates both windows and saves the choice, even if you click **Cancel** in the lighting editor. Timers continue while a higher-priority light covers a rule. Expiry never cancels a task, changes sleep settings or disables battery or thermal protection.

| Rule | Default timing | When the clock starts and what clears the light |
| --- | --- | --- |
| Task failed | Persistent | From each failure. New work does not dismiss or extend the alert. It clears on expiry, manual reset or session end. |
| Task completed or interrupted | Timeout, 10 seconds | From the result. A newer result replaces it. |
| Job working, Multiple jobs working, Job awaiting input | Persistent | From the latest applicable activity. Each job has its own idle clock. The first matching working rule controls idle expiry for workers. The waiting rule controls it for blocked agents. A short duration hides only the pattern. |
| Custom event | Timeout, 10 seconds | From the latest custom signal. Another custom signal replaces it. |
| Supercruise active | Persistent, shared expiry off | From lighting startup. Normally available for the entire session. You can opt into expiry or set a duration. |
| Lid closed or warning | Persistent | Each new closure or warning starts a clock. The light ends when the condition clears. |
| Supercruise inactive | Persistent, Off | On shutdown. For a lit pattern with a time limit, the card counts whole cycles and then turns off. Animation speed and timing can vary slightly. |

**Example.** With the default rules, a task failure at 10:00 keeps flashing orange until 11:00 even if work starts at 10:05. A permission alert can temporarily cover the failure. Use **Clear Job Status** to dismiss it sooner. To hold a failure without a time limit, select **Persistent** and uncheck **Expires on timeout**.

**Frequency** sets animation speed. **Test on card** previews the effect for 10 seconds and **Test Job Events** runs for 3 seconds per stage. To check actual durations, trigger a task or send a manual signal.

### SidePulse in Finder

**Hide SidePulse drive from Finder** starts **on**. Open **SidePulse Lighting…** and uncheck it to show the drive again. This choice saves immediately, even if you click **Cancel**. It works independently of the lighting switch and keeps your existing rules. The status beside the checkbox reports the mount result.

Supercruise checks the drive when you start a session, open the lighting editor, wake the Mac during a session or reconnect the card while the app is active. It verifies a single SidePulse Pro and briefly remounts that volume with the macOS `nobrowse` option when needed. The lights still use the mounted drive. To open it directly, press **Command–Shift–G** in Finder and enter `/Volumes/SidePulse` (or the actual volume name). Your other drives and Finder settings stay unchanged.

If the drive is busy, close open files on the card and click **Retry**. Supercruise never forces an unmount. If macOS refuses the hidden mount, it tries a normal mount. If both fail, reconnect the card. The setting persists across restarts, but macOS can show the icon again after a reboot or a reconnect while Supercruise is closed. Start a session or open the lighting editor to reapply it.

### What triggers a light

The badge and shortcut remain responsible for power. Supercruise sends short [LED programs](https://github.com/inteliwear/sidepulse/blob/main/LEDS_FORMAT.md) directly to the existing card file and lets the controller animate them. When the light program stays the same, Supercruise reads a fresh status sector about every 55 seconds. It compares the card’s uptime and identity with the previous reading and resends the current rule after a detected reset or card replacement. A system wake also triggers a refresh. A healthy check leaves an animation running. These checks cannot measure actual LED output. It never writes `INIT.LED`, touches firmware or blocks ejection. The app expects one writable FAT volume named SidePulse or SidePulsePro containing valid Pro status and an existing LEDS.LED. If a write fails, check the badge menu. An active session retries after ten seconds, including after a failed request to switch the lights off. Normal shutdown allows two extra attempts after a failed final write. These retries require a responding card. After ten seconds a delayed operation is flagged in the badge menu and Job Activity. Writes wait for the current operation to finish so they cannot race a remount. A card error does not hold up the power watchdog.

The list below shows the default order, including where optional custom and lid rules fit. Use **↑** and **↓** in **SidePulse Lighting…** to change it. During a session, the app checks the list from the top and displays the first enabled rule whose event matches and whose timers have not expired. If no rule qualifies, the lights turn off.

**Stopping one task.** If your only job reports an interruption, the working rule stops matching. **Task interrupted** is above **Supercruise active**, so it flashes cyan for ten seconds. Red Ping Pong resumes when those ten seconds end. Moving **Supercruise active** higher can hide the interruption. If another job is working, its higher rule can also cover it. Force-quitting a client may leave no interruption record. Idle expiry alone does not trigger the flash.

| Default order | Event | Behavior |
| --- | --- | --- |
| 1 | Low battery or thermal warning | Starts at 20% on battery or fair thermal pressure. At 15% on battery or serious/critical heat automatic shutoff takes priority. The app attempts to send a final warning. Power restoration proceeds without waiting for the disk. |
| 2 | Custom event | A matching key such as `build` uses that rule’s timing. |
| 3 | Job awaiting input | An explicit permission request or waiting signal. An ordinary question may send neither. |
| 4 | Task failed | Orange flash. Triggered by a local failed turn, `error` or a sender reporting `StopFailure`. |
| 5 | Multiple jobs working | At least two distinct jobs working. An agent still awaiting input does not count as working when its light times out. Matching session and turn pairs count once. |
| 6 | Job working | A local turn in progress, a command launched with `sc-run`, a prompt, a tool event or an explicit working signal. |
| 7 | Task completed | Rainbow for a successful result. |
| 8 | Task interrupted | Cyan flash for a reported interruption. |
| 9 | Lid closed | Optional additional event while the session continues with the lid closed. |
| 10 | Supercruise active | Default while the red badge is on. |

**Supercruise inactive** is a final command on normal shutdown. By default it turns the lights off. If you choose an animation, the card may continue it while powered. Switching SidePulse off requests a blackout even when you have a different inactive pattern. No listener remains running when Supercruise quits. A disconnection, abrupt exit or disk failure can leave a previous pattern visible, so use the badge to check the real power state.

Firmware 1.1.17 has a [reported sleep/wake filesystem problem](https://github.com/inteliwear/sidepulse/issues/118) on another macOS version. Test with saved work and the lid open first. This app performs serial, in-place writes off the power-monitoring thread and avoids per-frame writes. It cannot guarantee that macOS or the card will never stall.

### Detect local activity without hooks

1. Start Supercruise. **Automatically detect local agent activity** is on by default. To change it, click the badge → **SidePulse Lighting…**, keep **SidePulse default** on, change the checkbox and click **Save**.
2. Open **Job Activity…**. Look for **Watching local turns**. Start a task in Codex that takes several seconds. Look for **Local detection** in the Source column. By default, **Job working** scrolls pure green (RGB 0, 255, 0) from the center outward at 0.5 Hz. A second overlapping task changes it to blue.
3. When a task ends, Supercruise can show completion, interruption or failure. Quick tasks can finish between checks, so you may see only the result. A disappearing record never counts as success.

Detection checks local Codex history about once a second while Supercruise and lighting are on. It looks for user tasks across projects in your Mac account. It reads identifiers, timing, status and client type. It does not query prompts, replies, tool output or chat titles. The app uses read-only connections and hashes the identifiers before matching events. Turning detection on installs nothing.

The check uses the newest 512 records in `thread_history_1.sqlite` and matches them against `state_5.sqlite` under `~/.codex`. Absolute `CODEX_SQLITE_HOME` or `CODEX_HOME` paths supplied to Supercruise take precedence, in that order. A local client update can change this internal format. If history is unavailable or unsupported, the app retries automatically. Try starting a local task and check the status again. The optional [diagnostic](Tools/Observation.md) can help compare two clients.

**Watching local turns** means the reader can access the database. Individual chats may still be absent. Permission waits look like ongoing work in local history. For those alerts, enable the receiver and set up hooks below.

### Track Terminal jobs

Use `sc-run` for a solver, build or script that you normally run in Terminal. It tracks just the command you launch. You don’t need a Custom event, Codex hooks or automatic agent detection.

1. Start Supercruise. In **SidePulse Lighting…**, make sure **SidePulse default** and **Receive local job and custom events** are on. Save any changes.
2. Click the badge → **Job Activity… → Install sc-run**. This copies the bundled executable to `~/.local/bin/sc-run` for your account. Installation requires no administrator password and leaves shell settings alone.
3. Run `sc-run sleep 20` in Terminal. Look for **sc-run** under **Source**. With the default rules and no higher priority alert, one working job is green. Start another in a second window to see blue. When one finishes the remaining job is green. When the last one succeeds the rainbow runs for ten seconds.

**If Terminal says “command not found”**, try `~/.local/bin/sc-run sleep 20`. Terminal searches the folders listed in `PATH`. For standard zsh, choose **Manage sc-run… → Add ~/.local/bin to zsh PATH** and open a new window. This separate step appends a marked block to `~/.zshrc`. It adds that folder at the end of the search path only if needed and the helper is present. Check with `command -v sc-run`. For another shell, a customized profile or a conflicting command, use the full path.

**OpenFOAM example.** Set up your solver environment and change to your case directory as usual. Pick the line that fits your case.

```sh
sc-run --name "CFD run" ./Allrun
sc-run --name "Parallel case" mpirun -np 16 simpleFoam -parallel
```

Wrap the launcher once so all MPI ranks count as one job. For a pipeline or several steps, wrap a script that waits for the work and returns its exit code. A submission command that exits immediately tracks only submission. For a cluster, wrap a local command that waits for the remote job’s final result. Avoid wrapping an automatically detected agent, which would count twice.

- **Job Activity** shows a separate ID for each invocation, even with identical names. The optional `--name` label is limited to 80 UTF-8 bytes. Only the random ID, status, source and optional label go to the local receiver. Choose a non-sensitive label. The wrapper sends no arguments, paths, environment variables or output.
- **Long jobs** report every five minutes, refreshing the idle clock. After **Clear Job Status** or a restart, a running job can reappear at its next update. Commands still run when Supercruise is off. The helper does not start Supercruise, change sleep settings or replay missed events.
- **Results** follow the command’s exit status. Zero means success. Control-C normally reports **Task interrupted**. The wrapper treats 129, 130, 131 and 143 as interruptions and other nonzero statuses as failures. A force-killed wrapper can leave a stale entry until idle expiry or **Clear Job Status**.
- **Optional colors.** In **SidePulse Lighting…**, duplicate **Job working**. Set the copy’s **Job source** to **Commands**, choose a color and move it above the **All jobs** rule. Keep **Multiple jobs working** above both for blue during overlap. **AI agents** is available too.
- **Maintenance.** In **Job Activity…** use **Update sc-run** when offered. **Manage sc-run…** lets you remove the optional zsh entry and the command. The app leaves unrelated files alone. If you edited the profile after adding the entry, you may need to remove the marked block manually.

### Optional hooks and custom events

**Receive local job and custom events** works independently of automatic detection. With the receiver off, **Job Activity…** still shows local detection and the current light. The receiver is needed for `sc-run`, hooks, manual events, Work signals and **Test Job Events**. If both sources are off the panel still shows the lighting state, with no incoming job events. You can enable both. Matching session and turn IDs count once. A duplicate result does not restart the timer, and an observed start leaves a pending permission alert in place. **Last hook** updates only for hooks.

1. Start Supercruise, turn on **SidePulse default**, select **Receive local job and custom events** and click **Save**. Reopen **SidePulse Lighting…** and look for **Listening**. Both the app and local senders use the same owner-only channel, including when you start Supercruise from Shortcuts.
2. Click **Test Job Events**. This tests the receiver and card writes. To test automatic detection, start a real local task. A separate local sender checks the connection. Once the app hears back, it previews the saved working and completion rules for three seconds each, then restores the current rule. The defaults scroll green from the center outward, then scroll a rainbow. Safety warnings take priority. The test does not need Codex and does not count as a hook. The test reports sender receipt and card writes separately. A confirmed write means the card accepted the program. It cannot verify physical light output.
3. Choose **Set Up Codex…** from the installed copy in Applications. Review the command and select **Create Hooks** to add six user-wide commands to the app’s Codex folder, normally `~/.codex/hooks.json`. Creating hooks is separate from saving or cancelling rule edits. When the hook file matches the template, the button changes to **Review Setup…**. If other hooks exist, follow the manual merge instructions below. Codex still needs your approval before it runs the commands.
4. Restart your local Codex sessions. Review the commands in **Settings → Hooks** in the desktop app or `/hooks` in the terminal. Trust only the commands you recognize. Ask the local client to work for several seconds. Look for **Last hook** with the current time, then **Task completed**. When work and completion arrive together, the working rule gets a brief display interval before completion. Warnings and higher-priority activity still take precedence.
5. Open **Job Activity…** to compare clients or troubleshoot missing events.

**Checking** and **Filtered** in Job Activity help explain a desktop quirk. A new session can send a prompt hook and then an interrupt just after your task finishes, with no corresponding user task in local history. While history is available, Supercruise checks new desktop or unidentified sessions that start within three seconds of success. A matching local turn, tool call or permission request confirms work immediately. Otherwise the prompt can wait up to six seconds. If only a matching interrupt arrives during that wait, **Filtered** means the lights keep their original completion timer. A real chat cancelled just as quickly without any other signal can look identical. A later local cancellation record still counts.

### When Terminal works but a ChatGPT desktop chat is silent

If the chat started **In the cloud**, open a new chat and choose **On your computer**. With Supercruise on, open **Job Activity…** and ask the new chat to wait 20 seconds and reply “done”. Look for a working event followed by completion. An empty panel alone cannot tell you where a chat runs.

If the choice is missing, check [OpenAI’s Work guidance](https://learn.chatgpt.com/docs/enterprise/cloud-local-access) for workspace settings. Reinstalling hooks cannot enable [local command hooks for cloud tasks](https://learn.chatgpt.com/docs/hooks#hooks-with-cloud-orchestration).

1. For a local chat, check **Watching local turns** and look for **Local detection** in the Source column. To test the optional receiver separately, check **Listening** and run **Test Job Events**. A successful test confirms the local sender and listener work.
2. For a chat that uses local tools but produces neither local turn records nor hooks, open **Job Activity… → Work Mode… → Copy Instructions**. Paste the text into that chat. The agent can then send explicit signals on this Mac. Explicit signals have separate IDs and can double-count an automatically detected task.
3. Look for **Work signal** in the Source column. These messages do not change **Last hook**. The sender hashes the local thread ID and skips the message if the ID is unavailable. Different thread IDs count separately. The app does not read conversations or watch other windows.

This option depends on the agent following the instructions. It cannot reliably report an unexpected stop, a permission prompt that blocks the agent or a task without local tools. **Clear Job Status** or idle expiry removes stale activity. Use local Codex for automatic hooks.

### Diagnose two windows

1. Open **Job Activity…** from the badge. Confirm **Watching local turns** or **Listening**, depending on your settings. Use **Clear History** for a fresh event list. It leaves current activity intact. **Clear Job Status** instead resets active and temporary light states without cancelling any actual work.
2. Start a longer task in window A. Look for **Local detection**, **UserPromptSubmit** or **PreToolUse**. Start another in B before A finishes. Compare **ID** (session) and **Turn**. Different complete pairs count separately, even with a shared session. With the defaults, two working agents scroll blue from the edges toward the center.
3. With hooks enabled, leave a permission prompt open. Look for **PermissionRequest**. The affected row should read **Awaiting input** and the selected rule should be amber. Another turn can keep working. For the waiting turn, PreToolUse alone keeps the wait active. PostToolUse, a new prompt or a terminal event can end it.
4. If only one window adds rows, check its counterpart’s hook configuration and execution mode. If a prompt adds no PermissionRequest row, Supercruise has no permission signal for that prompt. If both windows have the same pair, the app cannot distinguish them. Source labels are hints from the sender environment. **Local hook** means the client was not identified.
5. **Missing** means no session ID arrived. A turn alone can still distinguish work. A dash in **Turn** means no turn ID was supplied. When both are missing, otherwise unidentified events share a fallback. **Ambiguous ID** means an incomplete event matched several active turns and was ignored.

**Expire after** saves immediately in both windows. Choose **15 min**, **30 min**, **1 hr** (default), **2 hr**, **4 hr**, **8 hr** or **24 hr**. Each job’s timer restarts when Supercruise receives fresh activity for it. Repeated checks of an unchanged running record do not reset the timer. Choose a longer interval for long tasks that use no hooks. When the applicable rule has **Expires on timeout** checked and the timer runs out, Supercruise removes that job from the active list and updates the lights. If you opt out, use **Clear Job Status** to remove a stale entry. Expiry does not cancel the task.

The top section shows the selected rule and why it won, with hardware confirmation separate from the selection. The active table counts up to 128 concurrent identities. The newest 100 events appear in memory, including self-test results and expiry. Clear History removes the recent list. Active rows keep their latest event until cleared or expired. Turning off both event sources, disabling lighting or ending Supercruise clears both lists.

**Existing configuration and removal.** The installers leave custom definitions intact. If you use inline commands or other definitions, merge the entries from `Codex-hooks.example.json` into the matching arrays without duplicating commands. If a client uses a custom `CODEX_HOME`, check its path against the one shown by setup. To remove the unchanged default file, run **Codex Events.command** from this folder and type `REMOVE`. If you merged hooks, remove only the Supercruise entries. Restart local sessions after changes. Turning the receiver off alone leaves the commands installed. See the [Codex hooks guide](https://developers.openai.com/codex/hooks/).

**Manual signals.** For a quick test with the session active, run one of the following lines at a time in Terminal.

```sh
sc="/Applications/Supercruise.app/Contents/MacOS/Supercruise"
"$sc" --event working one
"$sc" --event working two
"$sc" --event waiting one
"$sc" --event done one
"$sc" --event done two
"$sc" --event interrupted one
"$sc" --event error one
"$sc" --event custom build
```

Once configured, Codex invokes the short-lived sender for each selected event, including when lighting is off. Hook JSON can contain sensitive data. The command reads the event name, session and turn IDs in memory and drops payloads over 4 MiB. The owner-only local pipe carries the event, a source hint and hashed IDs. Only eight characters of each hash are displayed. Manual custom keys are sent as entered. Prompts and tool results are discarded. Event history is never written to disk. Settings are saved locally in the app’s user defaults. No network access is required. Events sent before the listener starts are missed. Use **Clear Job Status** in the badge menu to reset them.

## Sleep commands

The following commands are listed for reference. The app runs them as needed. You do not need to run them for setup.

| When | Command | Effect |
| --- | --- | --- |
| Before enabling | `/usr/bin/pmset -g` | Read the current settings and check whether system sleep is already disabled. |
| Start | `/usr/bin/sudo -n -k /usr/bin/pmset -a disablesleep 1` | Disable system sleep on battery and external power. |
| Lid closes without an external display | `/usr/bin/pmset displaysleepnow` | Ask macOS to put the display to sleep. |
| Stop or recovery | `/usr/bin/sudo -n -k /usr/bin/pmset -a disablesleep 0` | Restore normal system sleep. |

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

For manual setup, create a shortcut named **Supercruise**. Add a **Run Shell Script** action, paste this line, and assign the keyboard shortcut as above.

```sh
/usr/bin/open -g -a "/Applications/Supercruise.app" 'supercruise-mode://toggle'
```

If Shortcuts blocks shell scripts, enable **Allow Running Scripts** in **Shortcuts → Settings → Advanced**. Keep **Run as Administrator** off.

## Everyday use

- **Start** by pressing your hotkey. Wait for the red **SUPERCRUISE MODE** badge before closing the lid.
- **Close the lid** to request display sleep. Supercruise skips the request while an external display is online because it could blank that screen too. Opening the lid keeps your session active.
- **Check the display** by clicking the badge after reopening. “Display sleep observed” means macOS reported sleep during the closure. “Unconfirmed” means the command ran but the app could not verify that the panel slept. The app makes up to three attempts per closure and can reissue the request after a screen wake.
- **Stop** by pressing the same hotkey or clicking the badge and choosing **Turn Off Supercruise**. Click outside the menu to keep working. The app verifies that normal sleep is allowed, removes the badge and exits.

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

Run `./build.sh` from the repository to compile and verify the app and run all nine suites. Tests use simulated power commands, simulated remounts, temporary Codex databases and isolated event pipes. They do not change live power settings or write to a real SidePulse.

Run `./build.sh release` to also package the signed app, source, tests, setup commands and documentation in `Build/Supercruise-0.6.0.zip`. The script extracts and checks the archive before publishing it locally. It leaves the installed app and the repository app alone. Check the untracked-file warning before committing.

The watchdog arms its exit handler before changing power settings and only restores sleep after a successful change. A separate short-lived copy of the executable handles Finder visibility. It waits for macOS to complete the unmount and remount, even if the main app exits. If macOS stalls, LED writes wait behind the pending operation. Power monitoring and restoration remain independent.

## Build locally

With the Xcode command-line tools installed, open Terminal in this folder and run `./build.sh release`. Double-click **Build/Supercruise-0.6.0.zip** in Finder. Use **Supercruise.app** inside the expanded folder for the installation steps above. The build includes the icon, hook template and standalone `sc-run` command and verifies the ad hoc signature.
