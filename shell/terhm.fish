# terhm - plugin fish. Default hotkeys: Ctrl+G (request -> command),
# Alt+G (explain the command on the line; Alt+E already opens the editor in fish),
# Ctrl+Alt+G (multi-step plan).
status is-interactive; or return 0
set -q TERHM_KEY; or set -g TERHM_KEY \cg
set -q TERHM_EXPLAIN_KEY; or set -g TERHM_EXPLAIN_KEY \eg
set -q TERHM_PLAN_KEY; or set -g TERHM_PLAN_KEY \e\cg
set -q TERHM_AUTOFIX; or set -g TERHM_AUTOFIX 1          # if the proposed command fails, propose a fix
set -q TERHM_AUTOFIX_MAX; or set -g TERHM_AUTOFIX_MAX 3  # max automatic fixes in a row
set -g _terhm_last_status 0
set -g _terhm_orig ""
set -g _terhm_out ""
set -g _terhm_fix ""
set -g _terhm_tries 0
set -g _terhm_plan
set -g _terhm_plan_i 1
set -g _terhm_plan_req ""
set -g _terhm_plan_paused 0

function _terhm_known
    string join ' ' -- (builtin -n) (functions -a -n | string split ,) (abbr --list)
end

# After a command: if it was the one proposed by terhm and it failed, ask the model
# for a fix right away; _terhm_prefill puts it on the command line (it is not executed).
function _terhm_postexec --on-event fish_postexec
    set -l st $status
    set -g _terhm_last_status $st
    test -n "$_terhm_out"; or return
    set -l last (string trim -- "$argv[1]")
    if test "$last" != "$_terhm_out"
        # a plan step edited before Enter (same program) still counts as that step
        if test (count $_terhm_plan) -gt 0; and test $_terhm_plan_paused = 0
            and test (string split -m1 ' ' -- $last)[1] = (string split -m1 ' ' -- $_terhm_out)[1]
            set -g _terhm_out "$last"
        else
            set -g _terhm_tries 0
            _terhm_plan_pause
            return
        end
    end
    if test $st -eq 0                                     # success: next step of the plan, if any
        set -g _terhm_tries 0
        _terhm_plan_next; and set -g _terhm_fix "$_terhm_out"
        return
    end
    if test $st -ge 128
        set -g _terhm_tries 0
        _terhm_plan_pause
        return
    end
    test "$TERHM_AUTOFIX" = 1; and test $_terhm_tries -lt $TERHM_AUTOFIX_MAX; or return
    set -g _terhm_tries (math $_terhm_tries + 1)
    printf '\e[2mterhm: command failed (exit %s), looking for a fix…\e[0m' $st >&2
    set -l fix (env TERHM_SHELL=fish TERHM_KNOWN=(_terhm_known) TERHM_PROGRESS=1 \
        TERHM_PROGRESS_MSG="command failed (exit $st), looking for a fix…" \
        TERHM_HISTORY=(string join '; ' (history --max=5)) \
        terhm fix --status $st --request "$_terhm_orig" -- "$last" 2>/dev/null)
    printf '\r\e[K' >&2
    set fix (string join ' ' -- $fix)
    test -n "$fix"; or return
    set -g _terhm_out "$fix"
    set -g _terhm_fix "$fix"
end

# Setting the command line from the prompt event does not stick (fish resets it when it
# starts reading), so ask the terminal for its status (DSR, \e[5n): its \e[0n reply
# arrives as input once fish reads keys, and is bound to _terhm_inject.
function _terhm_prefill --on-event fish_prompt
    test -n "$_terhm_fix"; or return
    printf '\e[5n' >/dev/tty 2>/dev/null
end

function _terhm_inject
    test -n "$_terhm_fix"; or return
    test -z (commandline); or return
    commandline -r -- "$_terhm_fix"
    commandline -f end-of-line
    if terhm danger -- "$_terhm_fix"
        echo "⚠ terhm: potentially dangerous command, check it before pressing Enter" >&2
    end
    set -g _terhm_fix ""
end

function terhm_suggest
    set -l req (commandline)
    # "plan: ..." + Ctrl+G = multi-step plan, like Ctrl+Alt+G
    if string match -qr '^\s*plan:' -- "$req"
        commandline -r -- (string replace -r '^\s*plan:\s*' '' -- "$req")
        terhm_plan; return
    end
    set -l alt 0
    set -l fix 0
    set -l last ""
    set -l hist ""
    set -l st 0
    if test -n "$_terhm_out"; and test "$req" = "$_terhm_out"
        set req $_terhm_orig                           # second Ctrl+G: alternative
        set alt 1
    else if test -z (string trim -- "$req")
        if test $_terhm_last_status -ne 0
            # history and exit code only when fixing a failed command: otherwise the small
            # model tends to copy recent commands instead of reading the request
            set fix 1
            set last $history[1]
            set hist (string join '; ' (history --max=5))
            set st $_terhm_last_status
        else
            echo; echo "terhm: type what you want to do, then press Ctrl+G" >&2
            commandline -f repaint; return
        end
    end
    set -l errf (mktemp)
    set -l out
    printf '\r\e[K\e[2mterhm: thinking…\e[0m' >&2
    if test $fix -eq 1
        set -l orig ""
        test "$last" = "$_terhm_out"; and set orig $_terhm_orig
        set out (env TERHM_SHELL=fish TERHM_KNOWN=(_terhm_known) TERHM_HISTORY="$hist" TERHM_PROGRESS=1 \
            terhm fix --status $st --request "$orig" -- "$last" 2>$errf)
    else
        set out (env TERHM_SHELL=fish TERHM_KNOWN=(_terhm_known) TERHM_ALT=$alt TERHM_PROGRESS=1 \
            TERHM_PREV="$_terhm_out" terhm ask "$req" 2>$errf)
    end
    set -l rc $status
    printf '\r\e[K' >&2
    set out (string join ' ' -- $out)
    if test $rc -ne 0; or test -z "$out"
        cat $errf >&2; rm -f $errf
        commandline -f repaint; return
    end
    # e.g. Gemini not reachable, offline model used
    test -s $errf; and printf '\e[2m%s\e[0m\n' (cat $errf) >&2
    rm -f $errf
    test $alt -eq 0; and test $fix -eq 0; and set -g _terhm_orig "$req"
    set -g _terhm_out "$out"
    set -g _terhm_tries 0
    commandline -r -- "$out"
    commandline -f end-of-line
    if terhm danger -- "$out"
        echo; echo "⚠ terhm: potentially dangerous command, check it before pressing Enter" >&2
    end
    commandline -f repaint
end

bind $TERHM_KEY terhm_suggest
bind -M insert $TERHM_KEY terhm_suggest 2>/dev/null
bind \e\[0n _terhm_inject
bind -M insert \e\[0n _terhm_inject 2>/dev/null

# Alt+G: explains the command on the line (what it does, risks); the line stays as it is.
function terhm_explain
    set -l cmd (commandline)
    echo >&2
    if test -z (string trim -- "$cmd")
        echo "terhm: put a command on the line and press Alt+G to explain it. For errors and logs: COMMAND 2>&1 | terhm explain" >&2
        commandline -f repaint; return
    end
    printf '\e[2mterhm: explaining…\e[0m' >&2
    set -l out (env TERHM_SHELL=fish TERHM_PROGRESS=1 TERHM_PROGRESS_MSG="explaining…" terhm explain "$cmd" 2>&1)
    printf '\r\e[K' >&2
    if test (count $out) -eq 0
        echo "terhm: no response" >&2
    else
        printf '%s\n' $out >&2
    end
    commandline -f repaint
end

bind $TERHM_EXPLAIN_KEY terhm_explain
bind -M insert $TERHM_EXPLAIN_KEY terhm_explain 2>/dev/null

# --- multi-step plans (Ctrl+Alt+G) -------------------------------------------
# Ctrl+Alt+G on a request: the model writes a plan, its steps are shown and the first
# one is put on the line. Each step runs only when you press Enter; when it succeeds
# the next one appears on the line, when it fails a fix appears (as for Ctrl+G).
# Ctrl+Alt+G on the step = skip it; on an empty line = show the plan and continue it.
# _terhm_plan holds "command<TAB>description" per step; _terhm_plan_i is 1-based.

function _terhm_plan_show
    printf '\e[1mterhm plan:\e[0m %s\n' "$_terhm_plan_req" >&2
    set -l i 1
    for st in $_terhm_plan
        set -l parts (string split -m1 \t -- $st)
        set -l mark ' '
        test $i -lt $_terhm_plan_i; and set mark '✓'
        test $i -eq $_terhm_plan_i; and set mark '›'
        printf ' %s %d. %s\n      \e[2m$ %s\e[0m\n' $mark $i "$parts[2]" "$parts[1]" >&2
        set i (math $i + 1)
    end
end

function _terhm_plan_load  # current step -> _terhm_out (the line) and _terhm_orig (its request)
    set -l parts (string split -m1 \t -- $_terhm_plan[$_terhm_plan_i])
    set -g _terhm_out "$parts[1]"
    set -g _terhm_orig "$parts[2] (step $_terhm_plan_i of the plan for: $_terhm_plan_req)"
    set -g _terhm_plan_paused 0
    set -g _terhm_tries 0
end

# Moves to the next step: status 0 = it is in $_terhm_out, 1 = no plan or plan finished.
function _terhm_plan_next
    set -l n (count $_terhm_plan)
    test $n -gt 0; or return 1
    set -g _terhm_plan_i (math $_terhm_plan_i + 1)
    if test $_terhm_plan_i -gt $n
        printf '\e[2mterhm: plan done (%d steps) ✓\e[0m\n' $n >&2
        set -g _terhm_plan
        set -g _terhm_out ""
        return 1
    end
    _terhm_plan_load
    set -l parts (string split -m1 \t -- $_terhm_plan[$_terhm_plan_i])
    printf '\e[2mterhm plan [%d/%d]: %s\e[0m\n' $_terhm_plan_i $n "$parts[2]" >&2
    return 0
end

function _terhm_plan_pause
    test (count $_terhm_plan) -gt 0; and test $_terhm_plan_paused = 0; or return 0
    set -g _terhm_plan_paused 1
    printf '\e[2mterhm: plan paused at step %d/%d (Ctrl+Alt+G on an empty line continues it)\e[0m\n' \
        $_terhm_plan_i (count $_terhm_plan) >&2
end

function _terhm_plan_put
    commandline -r -- "$_terhm_out"
    commandline -f end-of-line
    if terhm danger -- "$_terhm_out"
        echo "⚠ terhm: potentially dangerous command, check it before pressing Enter" >&2
    end
end

function terhm_plan
    set -l req (commandline)
    echo >&2
    if test -z (string trim -- "$req")
        if test (count $_terhm_plan) -gt 0                 # show the plan and continue it
            _terhm_plan_show
            _terhm_plan_load
            _terhm_plan_put
        else
            echo 'terhm: type a task (e.g. "set up nginx with a firewall rule"), then Ctrl+Alt+G for a step-by-step plan' >&2
        end
        commandline -f repaint; return
    end
    if test (count $_terhm_plan) -gt 0; and test "$req" = "$_terhm_out"   # skip this step
        printf '\e[2mterhm: step %d skipped\e[0m\n' $_terhm_plan_i >&2
        if _terhm_plan_next
            _terhm_plan_put
        else
            commandline -r ""
        end
        commandline -f repaint; return
    end
    set -l errf (mktemp)
    printf '\e[2mterhm: planning…\e[0m' >&2
    set -l out (env TERHM_SHELL=fish TERHM_KNOWN=(_terhm_known) TERHM_PROGRESS=1 TERHM_PROGRESS_MSG="planning…" \
        terhm plan --steps "$req" 2>$errf)
    set -l rc $status
    printf '\r\e[K' >&2
    if test $rc -ne 0; or test (count $out) -eq 0
        cat $errf >&2; rm -f $errf
        commandline -f repaint; return
    end
    test -s $errf; and printf '\e[2m%s\e[0m\n' (cat $errf) >&2
    rm -f $errf
    set -g _terhm_plan $out
    set -g _terhm_plan_req "$req"
    set -g _terhm_plan_i 1
    _terhm_plan_show
    _terhm_plan_load
    _terhm_plan_put
    commandline -f repaint
end

bind $TERHM_PLAN_KEY terhm_plan
bind -M insert $TERHM_PLAN_KEY terhm_plan 2>/dev/null
