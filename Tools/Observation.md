# Check for local agent activity

Double-click **Observe.command** on a Mac with Codex or ChatGPT installed. Leave the Terminal window open for three minutes. Press **Control–C** to finish early. The check uses the macOS copies of zsh and SQLite. It works without Supercruise, a SidePulse or installed hooks.

## Compare two clients

1. Start the check before sending a new prompt. In one client, ask for a 30-second wait followed by a short reply.
2. While it runs, repeat in another chat. Compare the times with the lines in Terminal. Try stopping one task while the other continues.
3. Look for two numbered chats, a peak of two simultaneous turns and a separate outcome for each. A result without a running state means the check missed the start. A quick turn can finish between samples.

For a longer test, run `./Tools/Observe.command 300` from the repository. The optional duration is 1–900 seconds. The check reads up to 256 new local turns per run.

## Interpreting results

- **Local turns** come from Codex’s local turn history. A desktop client can identify itself as `codex-tui`. A version match is a clue about the source, not a unique window identifier.
- **Desktop active-table count** can overlap local turns and omit real work. Never add the two counts together.
- **ChatGPT catalog** reports counts of cached numeric statuses. Their meaning and update delay are unverified. A cached code can persist through unrelated tasks.
- **Unavailable** means that database could not be read or its layout was unexpected. CLI-only installations can lack the desktop database. A missing observation does not mean work stopped.

## Limits and privacy

The script queries local SQLite metadata roughly once per second. It keeps temporary identifiers in memory, prints numbered chats, and does not query prompts, responses, titles or tool results. It makes no network requests, writes no activity log, sends no light events and changes no configuration. Existing hooks still run independently.

The test uses the current internal database layout under `~/.codex`, honoring `CODEX_HOME` and `CODEX_SQLITE_HOME` when set. App updates, disabled history, different accounts or custom database locations can change coverage. The script does not distinguish a permission wait from a running task. Cloud-coordinated work can be entirely absent.

## Findings from December 26, 2026

- A live desktop task and a Terminal task overlapped. Both had distinct local turn records. The desktop active table peaked at one. Replaying the records through the Supercruise rule selector reproduced working, multiple, working and completed in order.
- Two isolated Codex clients with hooks disabled and a simulated local response reported independent starts and finishes. A controlled failure and an interruption produced different terminal states.
- The cloud-coordinated conversation doing this investigation exposed no matching local turn. Local observation alone cannot cover all ChatGPT Work sessions.

Supercruise uses only the local turn history and its matching client metadata. Automatic detection starts on. You can change it in **SidePulse Lighting…**. The app matches hook events by session and turn, preserves permission alerts and requires an explicit result before showing completion. You can close the diagnostic script. The app runs its own check.
