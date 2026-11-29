# terhm - plugin zsh. Default hotkeys: Ctrl+G (request -> command),
# Alt+E (explain the command on the line). A bigger task gets a step-by-step plan.
[[ -o interactive ]] || return 0
: "${TERHM_KEY:=^G}"
: "${TERHM_EXPLAIN_KEY:=^[e}"  # Alt+E
: "${TERHM_AUTOFIX:=1}"        # if the proposed command fails, propose a fix right away
: "${TERHM_AUTOFIX_MAX:=3}"    # max automatic fixes in a row
typeset -g _terhm_orig="" _terhm_out="" _terhm_hn=""
typeset -gi TERHM_LAST_STATUS=0 _terhm_tries=0
typeset -ga _terhm_plan=()
typeset -gi _terhm_plan_i=0 _terhm_plan_paused=0
typeset -g _terhm_plan_req=""

_terhm_known() { print -r -- ${(k)aliases} ${(k)functions} ${(k)builtins} ${(k)reswords}; }
_terhm_hist() { fc -ln -5 2>/dev/null | sed 's/^[[:space:]]*//' | paste -sd';' -; }

# After a command: if it was the one proposed by terhm and it failed, ask the model
# for a fix right away and put it on the next command line (it is not executed).
_terhm_precmd() {
  TERHM_LAST_STATUS=$?
  local hn last fix
  hn=${${=$(fc -l -1 2>/dev/null)}[1]}
  [[ $hn == "$_terhm_hn" ]] && return 0            # empty Enter: no new command
  _terhm_hn=$hn
  [[ -n $_terhm_out ]] || return 0
  last=$(fc -ln -1 2>/dev/null)
  if [[ $last != "$_terhm_out" ]]; then
    # a plan step edited before Enter (same program) still counts as that step
    if (( ${#_terhm_plan} && ! _terhm_plan_paused )) && [[ ${last%% *} == "${_terhm_out%% *}" ]]; then
      _terhm_out="$last"
    else
      _terhm_tries=0; _terhm_plan_pause; return 0
    fi
  fi
  if (( TERHM_LAST_STATUS == 0 )); then          # success: next step of the plan, if any
    _terhm_tries=0
    if _terhm_plan_next; then _terhm_put_next "$_terhm_out"; fi
    return 0
  fi
  if (( TERHM_LAST_STATUS >= 128 )); then _terhm_tries=0; _terhm_plan_pause; return 0; fi
  [[ $TERHM_AUTOFIX == 1 ]] && (( _terhm_tries < TERHM_AUTOFIX_MAX )) || return 0
  (( _terhm_tries++ ))
  print -nu2 "\e[2mterhm: command failed (exit $TERHM_LAST_STATUS), looking for a fix… [$(command terhm mode 2>/dev/null)]\e[0m"
  fix=$(TERHM_SHELL=zsh TERHM_KNOWN="$(_terhm_known)" TERHM_HISTORY="$(_terhm_hist)" \
        command terhm fix --status "$TERHM_LAST_STATUS" --request "$_terhm_orig" -- "$last" 2>/dev/null)
  print -nu2 "\r\e[K"
  [[ -n $fix ]] || return 0
  _terhm_out="$fix"
  _terhm_put_next "$fix"
}

_terhm_put_next() { # $1 becomes the next prompt's command line (it is not executed)
  if command terhm danger -- "$1"; then
    print -u2 "⚠ terhm: potentially dangerous command, check it before pressing Enter"
  fi
  print -z -- "$1"
}
if (( ! ${precmd_functions[(Ie)_terhm_precmd]:-0} )); then
  precmd_functions=(_terhm_precmd $precmd_functions)
fi

terhm-suggest() {
  local req="$BUFFER" alt=0 out rc msg hist="" st=0 errf last="" fix=0
  if [[ -n $_terhm_out && $BUFFER == "$_terhm_out" ]]; then
    req="$_terhm_orig"; alt=1                         # second Ctrl+G: alternative
  elif [[ -z ${BUFFER//[[:space:]]/} ]]; then
    if (( ${#_terhm_plan} )); then                    # a plan is going: show it, continue it
      zle -I; _terhm_plan_show; _terhm_plan_load
      BUFFER="$_terhm_out"; CURSOR=${#BUFFER}; return 0
    elif (( TERHM_LAST_STATUS != 0 )); then
      # history and exit code only when fixing a failed command: otherwise the small
      # model tends to copy recent commands instead of reading the request
      fix=1; last=$(fc -ln -1 2>/dev/null); hist=$(_terhm_hist); st=$TERHM_LAST_STATUS
    else
      zle -M "terhm: type what you want to do, then press Ctrl+G"; return 0
    fi
  fi
  errf=$(mktemp "${TMPDIR:-/tmp}/terhm.XXXXXX")
  zle -R "terhm: thinking… [$(command terhm mode 2>/dev/null)]"
  if (( fix )); then
    [[ $last == "$_terhm_out" ]] && req="$_terhm_orig" || req=""
    out=$(TERHM_SHELL=zsh TERHM_KNOWN="$(_terhm_known)" TERHM_HISTORY="$hist" \
          command terhm fix --status "$st" --request "$req" -- "$last" 2>"$errf")
  else
    out=$(TERHM_SHELL=zsh TERHM_KNOWN="$(_terhm_known)" TERHM_ALT=$alt TERHM_PREV="$_terhm_out" \
          TERHM_ALLOW_PLAN=1 command terhm ask "$req" 2>"$errf")
  fi
  rc=$?
  msg=$(<"$errf"); rm -f "$errf"
  if (( rc != 0 )) || [[ -z $out ]]; then
    zle -M "${msg:-terhm: no response}"; return 0
  fi
  if [[ $out == "#terhm-plan"$'\n'* ]]; then              # the task needs several steps
    _terhm_plan_start "$req" "${out#*$'\n'}" "$msg"; return 0
  fi
  (( alt || fix )) || { _terhm_orig="$req"; _terhm_plan=(); }  # a new request ends a plan
  _terhm_out="$out"; _terhm_tries=0
  BUFFER="$out"; CURSOR=${#BUFFER}
  if command terhm danger -- "$out"; then
    zle -M "⚠ terhm: potentially dangerous command, check it before pressing Enter${msg:+
$msg}"
  elif [[ -n $msg ]]; then
    zle -M "$msg"                                  # e.g. Gemini not reachable, offline model used
  fi
}
zle -N terhm-suggest
bindkey -M emacs "$TERHM_KEY" terhm-suggest
bindkey -M viins "$TERHM_KEY" terhm-suggest

# Alt+E: explains the command on the line (what it does, risks); the line stays as it is.
terhm-explain() {
  local out
  if [[ -z ${BUFFER//[[:space:]]/} ]]; then
    zle -M "terhm: put a command on the line and press Alt+E to explain it. For errors and logs: COMMAND 2>&1 | terhm explain"
    return 0
  fi
  zle -R "terhm: explaining… [$(command terhm mode 2>/dev/null)]"
  out=$(TERHM_SHELL=zsh command terhm explain "$BUFFER" 2>&1)
  zle -M "${out:-terhm: no response}"
}
zle -N terhm-explain
bindkey -M emacs "$TERHM_EXPLAIN_KEY" terhm-explain
bindkey -M viins "$TERHM_EXPLAIN_KEY" terhm-explain

# --- multi-step plans -------------------------------------------------------
# When Ctrl+G gets a plan (the model decided the task needs several commands), its
# steps are shown and the first one is put on the line. Each step runs only when you
# press Enter; when it succeeds the next one appears on the line, when it fails a fix
# appears. Running something else pauses the plan: Ctrl+G on an empty line continues
# it; a new request ends it.

_terhm_plan_show() {
  local i n=${#_terhm_plan} st mark
  print -u2 -- "\e[1mterhm plan:\e[0m $_terhm_plan_req"
  for (( i = 0; i < n; i++ )); do
    st=${_terhm_plan[i+1]}
    if (( i < _terhm_plan_i )); then mark='✓'; elif (( i == _terhm_plan_i )); then mark='›'; else mark=' '; fi
    print -u2 -r -- " $mark $((i + 1)). ${st#*$'\t'}"
    print -u2 -- "      \e[2m\$ ${st%%$'\t'*}\e[0m"
  done
}

_terhm_plan_load() { # current step -> _terhm_out (the line) and _terhm_orig (its request)
  local st=${_terhm_plan[_terhm_plan_i+1]}
  _terhm_out=${st%%$'\t'*}
  _terhm_orig="${st#*$'\t'} (step $((_terhm_plan_i + 1)) of the plan for: $_terhm_plan_req)"
  _terhm_plan_paused=0; _terhm_tries=0
}

# Moves to the next step: 0 = it is in $_terhm_out, 1 = no plan or plan finished.
_terhm_plan_next() {
  local n=${#_terhm_plan} st
  (( n )) || return 1
  (( _terhm_plan_i++ ))
  if (( _terhm_plan_i >= n )); then
    print -u2 -- "\e[2mterhm: plan done ($n steps) ✓\e[0m"
    _terhm_plan=(); _terhm_out=""; return 1
  fi
  _terhm_plan_load
  st=${_terhm_plan[_terhm_plan_i+1]}
  print -u2 -r -- $'\e[2m'"terhm plan [$((_terhm_plan_i + 1))/$n]: ${st#*$'\t'}"$'\e[0m'
}

_terhm_plan_pause() {
  (( ${#_terhm_plan} && ! _terhm_plan_paused )) || return 0
  _terhm_plan_paused=1
  print -u2 -- "\e[2mterhm: plan paused at step $((_terhm_plan_i + 1))/${#_terhm_plan} (Ctrl+G on an empty line continues it)\e[0m"
}

_terhm_plan_start() { # widget helper: $1 = request, $2 = steps, $3 = note to show
  _terhm_plan=("${(@f)2}")
  _terhm_plan_req="$1"; _terhm_plan_i=0
  zle -I
  [[ -n $3 ]] && print -u2 -- "\e[2m$3\e[0m"
  _terhm_plan_show
  _terhm_plan_load
  BUFFER="$_terhm_out"; CURSOR=${#BUFFER}
  if command terhm danger -- "$_terhm_out"; then
    zle -M "⚠ terhm: potentially dangerous command, check it before pressing Enter"
  fi
}
