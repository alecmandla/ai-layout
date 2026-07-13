#!/bin/bash
#
# smoke.sh — stub-based checks for ai-layout.
#
# tests/stubs/ holds fake `supacode`, `tmux`, and `yazi` binaries that log
# every call to $AIL_TEST_LOG and answer the queries ai-layout makes. Each
# case runs the real script against a fresh git repo fixture with a scoped
# PATH, then asserts on the call log, the script's stdout, and the pane-memory
# state file. The supacode split stub deliberately "times out" (like the real
# CLI sometimes does) so the poll-the-surface-list resilience path is what's
# actually under test.
#
#   tests/smoke.sh            run everything
#   tests/smoke.sh tmux       run one group (syntax|tmux|supacode|nobackend)

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../ai-layout"
STUBS="$HERE/stubs"
ONLY="${1:-}"

PASS=0; FAIL=0
WORK="$(mktemp -d "${TMPDIR:-/tmp}/ai-layout-smoke.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

make_repo() {  # make_repo <name> <.ai-layout content> — prints the repo path
  local d="$WORK/$1"
  mkdir -p "$d"
  (cd "$d" && git init -q)
  printf '%s\n' "$2" > "$d/.ai-layout"
  printf '%s' "$d"
}

run_tmux() {  # run_tmux <repo> <casedir> [args…]
  local d="$1" t="$2"; shift 2
  mkdir -p "$t"
  (cd "$d" && env PATH="$STUBS:/usr/bin:/bin" \
      TMUX="/private/fake,1,1" TMUX_PANE='%0' \
      SUPACODE_WORKTREE_ID= AI_LAYOUT_BACKEND= \
      TMPDIR="$t" AIL_TEST_LOG="$t/log" AIL_TEST_COUNTER="$t/counter" \
      "$SCRIPT" "$@" 2>&1)
}

run_supacode() {  # run_supacode <repo> <casedir> [args…]
  local d="$1" t="$2"; shift 2
  mkdir -p "$t"
  (cd "$d" && env PATH="$STUBS:/usr/bin:/bin" \
      TMUX= SUPACODE_WORKTREE_ID=wt1 SUPACODE_TAB_ID=tab1 \
      SUPACODE_SURFACE_ID=surf-0 AI_LAYOUT_BACKEND= \
      TMPDIR="$t" AIL_TEST_LOG="$t/log" AIL_TEST_COUNTER="$t/counter" \
      AIL_TEST_FOCUS="$t/focus" \
      "$SCRIPT" "$@" 2>&1)
}

assert_contains() {  # assert_contains <desc> <haystack> <needle>
  if printf '%s' "$2" | grep -qF -- "$3"; then
    PASS=$((PASS+1))
  else
    FAIL=$((FAIL+1))
    printf 'FAIL: %s\n  wanted: %s\n  got:\n%s\n' "$1" "$3" "$(printf '%s' "$2" | sed 's/^/    /')" >&2
  fi
}

assert_not_contains() {
  if printf '%s' "$2" | grep -qF -- "$3"; then
    FAIL=$((FAIL+1))
    printf 'FAIL: %s\n  did not want: %s\n' "$1" "$3" >&2
  else
    PASS=$((PASS+1))
  fi
}

want() { [ -z "$ONLY" ] || [ "$ONLY" = "$1" ]; }

CFG='AI_CMD="echo AI-LAUNCHED"
STATUS_CMD="echo STATUS-UP"
TEST_CMD="echo TESTING"'

# --- syntax ------------------------------------------------------------------
if want syntax; then
  if zsh -n "$SCRIPT"; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL: zsh -n" >&2; fi
  if zsh -n "$HERE/../ai-layout.zsh"; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL: zsh -n wrapper" >&2; fi
fi

# --- no backend: refuses cleanly ----------------------------------------------
if want nobackend; then
  d="$(make_repo plain "$CFG")"
  out="$( (cd "$d" && env PATH="$STUBS:/usr/bin:/bin" TMUX= SUPACODE_WORKTREE_ID= AI_LAYOUT_BACKEND= "$SCRIPT" 2>&1) )"
  assert_contains "no backend: error message" "$out" "no supported multiplexer"
  assert_not_contains "no backend: AI not launched" "$out" "AI-LAUNCHED"

  # help works anywhere — no multiplexer required
  out="$( (cd "$d" && env PATH="$STUBS:/usr/bin:/bin" TMUX= SUPACODE_WORKTREE_ID= AI_LAYOUT_BACKEND= "$SCRIPT" help 2>&1) )"
  assert_contains "no backend: help still answers" "$out" "build the layout"
fi

# --- tmux backend --------------------------------------------------------------
if want tmux; then
  d="$(make_repo tmux-build "$CFG")"
  t="$WORK/case-tmux"

  out="$(run_tmux "$d" "$t")"
  log="$(cat "$t/log")"
  assert_contains "tmux build: AI launched in this pane"  "$out" "AI-LAUNCHED"
  assert_contains "tmux build: side-by-side split of %0"  "$log" "split-window -h -d -t %0"
  assert_contains "tmux build: stacked split under right" "$log" "split-window -v -d -t %1"
  assert_contains "tmux build: yazi at the repo root"     "$log" "yazi"
  assert_contains "tmux build: status cmd into top-right" "$log" "send-keys -t %1 -l -- echo STATUS-UP"
  assert_contains "tmux build: focus returns left"        "$log" "select-pane -t %0"
  state="$(cat "$t/ai-layout-tmux-1-1")"
  assert_contains "tmux build: state left"  "$state" "left=%0"
  assert_contains "tmux build: state right" "$state" "right=%1"

  # test verb: creates the pane off the right column, runs TEST_CMD by default
  run_tmux "$d" "$t" test >/dev/null
  log="$(cat "$t/log")"
  assert_contains "tmux test: split anchored on right col" "$log" "split-window -v -d -t %1 -P"
  assert_contains "tmux test: default TEST_CMD runs"       "$log" "send-keys -t %3 -l -- echo TESTING"
  state="$(cat "$t/ai-layout-tmux-1-1")"
  assert_contains "tmux test: pane remembered" "$state" "testpane=%3"

  # deploy verb reuses the same pane — no new split
  splits_before="$(grep -c split-window "$t/log")"
  run_tmux "$d" "$t" deploy 'echo SHIPPING' >/dev/null
  log="$(cat "$t/log")"
  splits_after="$(grep -c split-window "$t/log")"
  assert_contains "tmux deploy: runs in the shared pane" "$log" "send-keys -t %3 -l -- echo SHIPPING"
  if [ "$splits_before" = "$splits_after" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL: tmux deploy: expected no new split ($splits_before -> $splits_after)" >&2
  fi

  # TEST_PLACEMENT=below + TEST_AUTOSTART: pane goes under the AI pane at build
  d2="$(make_repo tmux-below "$CFG
TEST_PLACEMENT=\"below\"
TEST_AUTOSTART=1")"
  t2="$WORK/case-tmux-below"
  run_tmux "$d2" "$t2" >/dev/null
  log="$(cat "$t2/log")"
  assert_contains "tmux below: autostart pane under left pane" "$log" "split-window -v -d -t %0"
  assert_contains "tmux below: autostart runs TEST_CMD"        "$log" "send-keys -t %3 -l -- echo TESTING"

  # --ai flag overrides AI_CMD
  out="$(run_tmux "$d" "$WORK/case-tmux-ai" --ai 'echo OTHER-AI')"
  assert_contains "tmux --ai: override wins" "$out" "OTHER-AI"
  assert_not_contains "tmux --ai: config AI not used" "$out" "AI-LAUNCHED"

  # help prints usage and builds nothing
  t3="$WORK/case-tmux-help"
  out="$(run_tmux "$d" "$t3" help)"
  assert_contains "tmux help: usage" "$out" "build the layout"
  assert_not_contains "tmux help: no split" "$(cat "$t3/log" 2>/dev/null)" "split-window"
fi

# --- supacode backend (split stub always times out → resilience path) ---------
if want supacode; then
  d="$(make_repo supa-build "$CFG")"
  t="$WORK/case-supa"

  out="$(run_supacode "$d" "$t")"
  log="$(cat "$t/log")"
  assert_contains "supacode build: AI launched"           "$out" "AI-LAUNCHED"
  assert_contains "supacode build: side-by-side split"    "$log" "surface split -t tab1 -s surf-0 -d h"
  assert_contains "supacode build: stacked split + yazi"  "$log" "surface split -t tab1 -s surf-1 -d v -i yazi"
  # status rides the right split as its INITIAL command (run-command semantics),
  # not typed in via focus -i afterward — so it starts on its own, no Enter.
  assert_contains     "supacode build: status is the top-right split's command" "$log" "surface split -t tab1 -s surf-0 -d h -i echo STATUS-UP"
  # and the build never hands focus to the status pane, so nothing to bounce back.
  assert_not_contains "supacode build: focus never leaves the AI pane"          "$log" "surface focus -t tab1 -s surf-1"
  state="$(cat "$t/ai-layout-tab1")"
  assert_contains "supacode build: state left"  "$state" "left=surf-0"
  assert_contains "supacode build: state right" "$state" "right=surf-1"

  # test verb: new surface via polling, focus-with-command runs TEST_CMD
  run_supacode "$d" "$t" test >/dev/null
  log="$(cat "$t/log")"
  assert_contains "supacode test: split anchored on right" "$log" "surface split -t tab1 -s surf-1 -d v"
  assert_contains "supacode test: default TEST_CMD runs"   "$log" "surface focus -t tab1 -s surf-3 -i echo TESTING"
  state="$(cat "$t/ai-layout-tab1")"
  assert_contains "supacode test: pane remembered" "$state" "testpane=surf-3"

  # deploy reuses the pane
  splits_before="$(grep -c 'surface split' "$t/log")"
  run_supacode "$d" "$t" deploy 'echo SHIPPING' >/dev/null
  log="$(cat "$t/log")"
  splits_after="$(grep -c 'surface split' "$t/log")"
  assert_contains "supacode deploy: shared pane" "$log" "surface focus -t tab1 -s surf-3 -i echo SHIPPING"
  if [ "$splits_before" = "$splits_after" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL: supacode deploy: expected no new split" >&2
  fi
fi

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
