#!/bin/zsh -f
# Read-only experiment. No agents are launched and no events are sent.
set -u
unsetopt BG_NICE
export LC_ALL=C
duration=${1:-180}
if [[ "$duration" != <1-900> || $# -gt 1 ]]; then
    print -u2 'Usage: Observe.command [seconds from 1 to 900]'
    exit 2
fi
home=${CODEX_HOME:-"$HOME/.codex"}
database=${CODEX_SQLITE_HOME:-"$home"}
desktop="$home/sqlite/codex.db"
# Some desktop turns also say codex-tui. Version matches are hints, never proof.
bundleVersion=$(/usr/bin/plutil -extract version raw -o - \
    /Applications/ChatGPT.app/Contents/Resources/codex-cli/codex-package.json 2>/dev/null) || bundleVersion=''
typeset -A labels states seen
integer started=0 ended=0 early=0 listed=0 samples=0 unavailable=0
integer lastCount=-1 nextLabel=0 peak=0
lastCatalog=''
zmodload zsh/datetime
integer since=$EPOCHSECONDS
integer deadline=$(( since + duration ))
stamp() { strftime '%H:%M:%S' $EPOCHSECONDS }
read_metadata() {
    /usr/bin/sqlite3 -batch -readonly -init /dev/null -cmd '.timeout 150' \
        -cmd 'PRAGMA query_only=ON; PRAGMA trusted_schema=OFF;' "$1" "$2" 2>/dev/null
}
# Only top-level user threads. Exclude internal reviews, subagents, and old turns.
# System-owned status values are allowlisted. IDs stay in memory as opaque keys.
# Keep the reader open so short-lived CLI processes can exit without the last
# writer removing WAL sidecars before we observe the outcome. Each query runs
# in its own read transaction, with no transaction held between samples.
integer reader=0
close_reader() {
    if (( reader )); then
        { print -rp -- '.quit' } 2>/dev/null || true
        wait "$reader" 2>/dev/null || true
        reader=0
    fi
}
trap close_reader EXIT
read_turns() {
    local row
    rows=''
    if (( !reader )); then
        [[ -f "$database/thread_history_1.sqlite" && -f "$database/state_5.sqlite" ]] || return 1
        coproc (
            cd -q -- "$database" || exit 1
            exec /usr/bin/sqlite3 -batch -readonly -init /dev/null thread_history_1.sqlite
        ) 2>/dev/null
        reader=$!
        print -rp -- ".bail on
.timeout 150
PRAGMA query_only=ON;
PRAGMA trusted_schema=OFF;
ATTACH DATABASE 'file:state_5.sqlite?mode=ro' AS catalog;" || return 1
    fi
    print -rp -- "
      SELECT hex(t.thread_id),hex(t.turn_id),
        CASE c.originator WHEN 'codex-tui' THEN 'Codex'
             WHEN 'codex_exec' THEN 'Codex Exec'
             WHEN 'Codex Desktop' THEN 'Codex Desktop'
             WHEN 'codex_work_desktop' THEN 'Local Work' END,
        CASE WHEN t.status IN ('completed','interrupted','failed') THEN t.status
             WHEN t.status IN ('in_progress','inProgress','running') AND t.completed_at IS NULL THEN 'running'
             ELSE 'unknown' END,
        CASE WHEN length(c.cli_version) BETWEEN 1 AND 40
             AND c.cli_version NOT GLOB '*[^A-Za-z0-9.+_-]*' THEN c.cli_version ELSE '' END
      FROM thread_turns t JOIN catalog.threads c ON c.id=t.thread_id
      WHERE t.started_at >= $since AND c.thread_source='user'
        AND c.originator IN ('codex-tui','codex_exec','Codex Desktop','codex_work_desktop')
        AND length(t.turn_id) BETWEEN 1 AND 128 AND length(t.thread_id) BETWEEN 1 AND 128
      ORDER BY t.started_at,t.rollout_ordinal LIMIT 256;
.print end" || return 1
    while IFS= read -rt 2 -p row; do
        [[ $row == end ]] && return 0
        rows+="$row"$'\n'
    done
    return 1
}
summary() {
    print
    print "Local turns observed running: $started   Peak simultaneous: $peak"
    print "Outcomes: $ended   Outcomes with no observed start: $early"
    print "Peak desktop active-table count: $listed   Samples: $samples   Incomplete samples: $unavailable"
    print 'A missing start or an empty table cannot establish that a chat is idle.'
}
trap 'summary; exit 0' INT TERM
print "Supercruise observation check · ${duration}s · Control-C to stop"
print 'Start a new task in each client you want to compare. Let the tasks overlap.'
print 'No chat text, hooks or light changes. Numbers identify chats only during this test.'
print 'Desktop counts can overlap local turns. Catalog codes are experimental and may be stale.'
lastLocal=unset
while (( EPOCHSECONDS < deadline )); do
    (( ++samples ))
    incomplete=0
    if read_turns; then
        if [[ $lastLocal != ok ]]; then print "$(stamp)  Local turn metadata available"; fi
        lastLocal=ok
        live=0
        while IFS='|' read -r thread turn client result version; do
            [[ -n $thread && -n $turn ]] || continue
            key="$thread-$turn"
            if [[ -z ${labels[$thread]-} ]]; then labels[$thread]=$(( ++nextLabel )); fi
            if [[ $result == running ]]; then (( ++live )); fi
            [[ ${states[$key]-} != "$result" ]] || continue
            states[$key]=$result
            note=''
            case $result in
                running) (( ++started )); seen[$key]=yes ;;
                completed|failed|interrupted)
                    (( ++ended ))
                    if [[ -z ${seen[$key]-} ]]; then (( ++early )); note=' (no running state observed)'; fi ;;
            esac
            if [[ $client == Codex && -n $version && $version == "$bundleVersion" ]]; then
                client='Codex (matches desktop build)'
            fi
            print -r -- "$(stamp)  $client  chat ${labels[$thread]}  $result$note"
        done <<< "$rows"
        if (( live > peak )); then peak=$live; fi
    else
        close_reader
        if [[ $lastLocal != missing ]]; then print "$(stamp)  Local turn metadata unavailable"; fi
        lastLocal=missing
        incomplete=1
    fi
    if [[ -f "$desktop" ]] && count=$(read_metadata "$desktop" 'SELECT count(*) FROM active_chat_turns;') && [[ $count == <-> ]]; then
        if (( count != lastCount )); then print "$(stamp)  Desktop active-table count: $count"; fi
        lastCount=$count
        if (( count > listed )); then listed=$count; fi
        # The catalog is a cache. Don't interpret its numeric codes as turn outcomes.
        catalog=$(read_metadata "$desktop" "
            SELECT coalesce(group_concat(label, ', '), 'none') FROM (
              SELECT printf('%d × code %d', count(*),chatgpt_async_status) AS label
              FROM local_thread_catalog WHERE source_kind='chatgpt' AND missing_candidate=0
                AND typeof(chatgpt_async_status)='integer'
              GROUP BY chatgpt_async_status ORDER BY chatgpt_async_status
            );") || catalog='unavailable'
        if [[ $catalog != "$lastCatalog" ]]; then
            print "$(stamp)  ChatGPT catalog: $catalog"
            lastCatalog=$catalog
        fi
    else
        if (( lastCount != -2 )); then print "$(stamp)  Desktop table unavailable"; fi
        lastCount=-2
        incomplete=1
    fi
    (( unavailable += incomplete ))
    if [[ $lastLocal == missing && $lastCount == -2 && $samples -eq 3 ]]; then print 'Waiting for a supported data source…'; fi
    /bin/sleep 1
done
summary
