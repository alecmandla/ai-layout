# ── Supacode "ai-layout" ─────────────────────────────────────────────
# Build an AI workspace in the current Supacode tab, and manage its panes.
#
#   ai-layout [--ai <cmd>]     build the 3-pane layout:
#                                • left         : AI coding tool   (default: claude)
#                                • top-right    : project status   (STATUS_CMD;
#                                                 auto: projstatus --watch)
#                                • bottom-right : yazi file manager
#   ai-layout test [<cmd>]     create-or-focus the TEST pane and run <cmd>
#                              (default: TEST_CMD from .ai-layout; else a shell)
#   ai-layout deploy [<cmd>]   same pane, run <cmd> (default: DEPLOY_CMD)
#   ai-layout help             usage
#
# Grammar: the first word is a verb (test|deploy|help) or the build invocation
# begins. Flags modify a verb; they never act on their own. The legacy
# positional AI override (`ai-layout aider`) still works.
#
# Supacode split axes (tmux-style): -d h = left/right, -d v = top/bottom.
#
# Per-project overrides: drop a COMMITTED `.ai-layout` file at the repo root
# (sourced as zsh) — git worktrees inherit it because it is tracked:
#   AI_CMD="claude"                  # left pane: the AI coding tool
#   STATUS_CMD="projstatus --watch"  # top-right at layout time; "" = plain
#                                    # shell; unset = auto-detect projstatus
#   TEST_CMD="flutter run"           # default command for `ai-layout test`
#   DEPLOY_CMD=""                    # default command for `ai-layout deploy`
#   TEST_AUTOSTART=1                 # also create the test pane at layout time
#   TEST_PLACEMENT="right"           # test pane position: "right" (stacked
#                                    # under the status pane) or "below" (under
#                                    # the AI pane, full width for log output)
#
# The test/deploy verbs share one pane on purpose — you run one at a time, and
# reusing the pane keeps the layout stable. Pane IDs are remembered per-tab in
# $TMPDIR so `ai-layout test` works mid-session, long after layout time.
#
# Resilience: Supacode sometimes performs a split but answers the CLI too
# late ("Timed out waiting for response from Supacode"). So we don't trust
# the split's stdout — we poll the surface list to find the new pane.
ai-layout() {
  emulate -L zsh

  if [[ -z "$SUPACODE_WORKTREE_ID" ]]; then
    print -u2 "ai-layout: not inside a Supacode terminal."
    return 1
  fi

  # Defaults — a .ai-layout file (if present) may override these.
  # STATUS_CMD sentinel "__auto__" = detect projstatus below.
  local AI_CMD="claude" STATUS_CMD="__auto__" TEST_CMD="" DEPLOY_CMD=""
  local TEST_AUTOSTART=0 TEST_PLACEMENT="right"
  local root
  root="$(git rev-parse --show-toplevel 2>/dev/null)" || root="$PWD"
  [[ -f "$root/.ai-layout" ]] && source "$root/.ai-layout"

  local tab="$SUPACODE_TAB_ID"
  local state="${TMPDIR:-/tmp}/ai-layout-${tab}"

  # ── helpers ─────────────────────────────────────────────────────────

  # Surface IDs in my tab (ANSI stripped, blank lines dropped).
  _ail_list() {
    supacode surface list -t "$tab" 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g' | grep .
  }

  # Print the first surface in the tab that is NOT in the passed "known" set.
  _ail_new() {
    local -a known=("$@")
    local s
    for s in ${(f)"$(_ail_list)"}; do
      (( ${known[(I)$s]} )) || { print -r -- "$s"; return 0; }
    done
    return 1
  }

  # Split $1 along $2 (h|v), optionally running $3. Tolerates the slow-but-
  # successful timeout by polling for the surface that appears. Echoes its ID.
  _ail_split() {
    local target="$1" dir="$2" cmd="$3"
    local -a before
    before=(${(f)"$(_ail_list)"})
    if [[ -n "$cmd" ]]; then
      supacode surface split -t "$tab" -s "$target" -d "$dir" -i "$cmd" >/dev/null 2>&1
    else
      supacode surface split -t "$tab" -s "$target" -d "$dir" >/dev/null 2>&1
    fi
    local i new
    for i in {1..20}; do
      new="$(_ail_new "${before[@]}")"
      [[ -n "$new" ]] && { print -r -- "$new"; return 0; }
      sleep 0.5
    done
    return 1
  }

  # Focus surface $1, retrying until the tab reports it focused. Focus is a
  # mutation too, so it can lose the slow-timeout race; poll until it sticks.
  _ail_focus() {
    local want="$1" i cur
    for i in {1..10}; do
      cur="$(supacode surface list -t "$tab" -f 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g' | grep .)"
      [[ "$cur" == "$want" ]] && return 0
      supacode surface focus -t "$tab" -s "$want" >/dev/null 2>&1
      sleep 0.4
    done
  }

  # Per-tab pane memory: KEY=value lines in $state.
  _ail_get() { grep -m1 "^$1=" "$state" 2>/dev/null | cut -d= -f2-; }
  _ail_set() {
    local rest
    rest="$(grep -v "^$1=" "$state" 2>/dev/null)"
    { [[ -n "$rest" ]] && print -r -- "$rest"; print -r -- "$1=$2"; } > "$state"
  }
  _ail_alive() { [[ -n "$1" ]] && _ail_list | grep -qxF "$1"; }

  # Create-or-focus the shared test/deploy pane, then run $2 in it (if any).
  _ail_run_pane() {
    local verb="$1" cmd="$2" pane anchor dir
    pane="$(_ail_get testpane)"
    if ! _ail_alive "$pane"; then
      if [[ "$TEST_PLACEMENT" == "below" ]]; then
        anchor="$(_ail_get left)"; dir=v
      else
        anchor="$(_ail_get right)"; dir=v
      fi
      _ail_alive "$anchor" || anchor="$SUPACODE_SURFACE_ID"
      pane="$(_ail_split "$anchor" "$dir")" || {
        print -u2 "ai-layout: couldn't create the $verb pane — Supacode may be slow. Try again."
        return 1
      }
      _ail_set testpane "$pane"
    fi
    if [[ -n "$cmd" ]]; then
      supacode surface focus -t "$tab" -s "$pane" -i "$cmd" >/dev/null 2>&1
    else
      supacode surface focus -t "$tab" -s "$pane" >/dev/null 2>&1
    fi
  }

  # ── verbs ───────────────────────────────────────────────────────────
  case "$1" in
    test|deploy)
      local verb="$1"; shift
      local cmd="$*"
      if [[ -z "$cmd" ]]; then
        [[ "$verb" == test ]] && cmd="$TEST_CMD" || cmd="$DEPLOY_CMD"
      fi
      _ail_run_pane "$verb" "$cmd"
      return
      ;;
    help|-h|--help)
      cat <<'EOF'
ai-layout — build an AI workspace in the current Supacode tab

  ai-layout [--ai <cmd>]     build the layout: AI tool (left) ·
                             project status (top-right) · yazi (bottom-right)
  ai-layout test [<cmd>]     create-or-focus the test pane; run <cmd>
                             (default: TEST_CMD from .ai-layout, else a shell)
  ai-layout deploy [<cmd>]   same pane; run <cmd> (default: DEPLOY_CMD)
  ai-layout help             this help

Per-repo config: committed .ai-layout at the repo root (sourced zsh):
  AI_CMD, STATUS_CMD (unset = auto projstatus --watch), TEST_CMD, DEPLOY_CMD,
  TEST_AUTOSTART=1, TEST_PLACEMENT=right|below
EOF
      return 0
      ;;
    --ai)
      [[ -n "$2" ]] || { print -u2 "ai-layout: --ai needs a command."; return 2; }
      AI_CMD="$2"
      ;;
    ?*)
      AI_CMD="$1"   # legacy positional override: ai-layout aider
      ;;
  esac

  # ── build the layout ────────────────────────────────────────────────

  # Auto STATUS_CMD: projstatus --watch when the repo looks like it has the
  # hierarchy (or opts in via .projstatus); else a plain shell.
  if [[ "$STATUS_CMD" == "__auto__" ]]; then
    STATUS_CMD=""
    if command -v projstatus >/dev/null 2>&1; then
      if [[ -f "$root/.projstatus" || -d "$root/docs/tasks" || -d "$root/tasks" || -d "$root/planning/tasks" ]]; then
        STATUS_CMD="projstatus --watch"
      fi
    fi
  fi

  # 1) Side-by-side split → RIGHT half (h = left/right).
  local right
  right="$(_ail_split "$SUPACODE_SURFACE_ID" h)" || {
    print -u2 "ai-layout: couldn't create the right pane — Supacode may be slow."
    print -u2 "          Run 'ai-layout' again, or restart Supacode if it persists."
    return 1
  }
  _ail_set left "$SUPACODE_SURFACE_ID"
  _ail_set right "$right"

  # 2) Stacked split under RIGHT → BOTTOM-RIGHT runs yazi at the repo root.
  #    Pass the path explicitly so it always opens in the repo, even if
  #    ai-layout was launched from a subdirectory.
  _ail_split "$right" v "yazi ${(q)root}" >/dev/null

  # 3) Top-right: the project-status pane.
  [[ -n "$STATUS_CMD" ]] && supacode surface focus -t "$tab" -s "$right" -i "$STATUS_CMD" >/dev/null 2>&1

  # 4) Optional 4th pane at layout time (same as running `ai-layout test`).
  (( TEST_AUTOSTART )) && _ail_run_pane test "$TEST_CMD"

  # 5) Return focus to the left pane (resiliently) and launch the AI tool there.
  _ail_focus "$SUPACODE_SURFACE_ID"
  "${(z)AI_CMD}"
}
