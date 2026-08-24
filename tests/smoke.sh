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

# The npm-script half of --test detection asks a real JSON parser rather than
# string-matching package.json, so the assertions covering it need the real
# node. Append its directory LAST so the stubs still shadow everything they
# fake; skip (don't fail) those assertions on a machine without node.
NODE_DIR=""
if command -v node >/dev/null 2>&1; then NODE_DIR=":$(dirname "$(command -v node)")"; fi
have_node() { [ -n "$NODE_DIR" ]; }
skip() { printf 'SKIP: %s (no node on PATH)\n' "$1" >&2; }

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
  (cd "$d" && env PATH="$STUBS:/usr/bin:/bin$NODE_DIR" \
      TMUX="/private/fake,1,1" TMUX_PANE='%0' \
      SUPACODE_WORKTREE_ID= AI_LAYOUT_BACKEND= \
      TMPDIR="$t" AIL_TEST_LOG="$t/log" AIL_TEST_COUNTER="$t/counter" \
      "$SCRIPT" "$@" 2>&1)
}

run_supacode() {  # run_supacode <repo> <casedir> [args…]
  local d="$1" t="$2"; shift 2
  mkdir -p "$t"
  (cd "$d" && env PATH="$STUBS:/usr/bin:/bin$NODE_DIR" \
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

  # --test: the test suite takes the bottom-right pane instead of yazi, and
  # the pane is remembered so the test/deploy verbs keep targeting it.
  t4="$WORK/case-tmux-flag-test"
  run_tmux "$d" "$t4" --test >/dev/null
  log="$(cat "$t4/log")"
  assert_contains     "tmux --test: bottom-right split under right col" "$log" "split-window -v -d -t %1"
  assert_contains     "tmux --test: TEST_CMD runs there"                "$log" "send-keys -t %2 -l -- echo TESTING"
  assert_not_contains "tmux --test: yazi replaced, not stacked"         "$log" "yazi"
  state="$(cat "$t4/ai-layout-tmux-1-1")"
  assert_contains "tmux --test: pane remembered as testpane" "$state" "testpane=%2"

  # …so a later `ai-layout test` reuses it instead of splitting a 4th pane
  splits_before="$(grep -c split-window "$t4/log")"
  run_tmux "$d" "$t4" test >/dev/null
  splits_after="$(grep -c split-window "$t4/log")"
  assert_contains "tmux --test: test verb reuses the pane" "$(cat "$t4/log")" "send-keys -t %2 -l -- echo TESTING"
  if [ "$splits_before" = "$splits_after" ]; then PASS=$((PASS+1)); else
    FAIL=$((FAIL+1)); echo "FAIL: tmux --test: test verb should not split again ($splits_before -> $splits_after)" >&2
  fi

  # --test with no TEST_CMD falls back to auto-detection (npm test script)
  if have_node; then
    d3="$(make_repo tmux-autodetect 'AI_CMD="echo AI-LAUNCHED"
STATUS_CMD=""')"
    printf '%s\n' '{"name":"x","scripts":{"build":"tsc","test":"jest"}}' > "$d3/package.json"
    t5="$WORK/case-tmux-autodetect"
    run_tmux "$d3" "$t5" --test >/dev/null
    assert_contains "tmux --test: auto-detects npm test" "$(cat "$t5/log")" "send-keys -t %2 -l -- npm test"

    # …and package.json is JSON, not text: a brace inside an EARLIER script
    # value must not hide the test script. `eslint src/**/*.{js,ts}` and
    # `prettier --write "**/*.{ts,md}"` are everyday boilerplate, and a
    # scan that cuts the scripts object at its first `}` silently misses
    # the test script below them, dropping the pane to a bare shell.
    d5="$(make_repo tmux-braces 'AI_CMD="echo AI-LAUNCHED"
STATUS_CMD=""')"
    printf '%s\n' '{"name":"x","scripts":{"lint":"eslint src/**/*.{js,ts}","format":"prettier --write \"**/*.{ts,md}\"","test":"jest"}}' > "$d5/package.json"
    t8="$WORK/case-tmux-braces"
    run_tmux "$d5" "$t8" --test >/dev/null
    assert_contains "tmux --test: braces in an earlier script don't hide the test script" "$(cat "$t8/log")" "send-keys -t %2 -l -- npm test"

    # a package.json with no test script must NOT claim npm test — that is
    # what keeps the vitest/cargo/pytest detectors below reachable
    d6="$(make_repo tmux-notestscript 'AI_CMD="echo AI-LAUNCHED"
STATUS_CMD=""')"
    printf '%s\n' '{"name":"x","scripts":{"build":"tsc"}}' > "$d6/package.json"
    touch "$d6/vitest.config.ts"
    t9="$WORK/case-tmux-notestscript"
    run_tmux "$d6" "$t9" --test >/dev/null
    assert_contains "tmux --test: no test script falls through to vitest" "$(cat "$t9/log")" "send-keys -t %2 -l -- npx vitest"
  else
    skip "tmux --test: npm-script auto-detection"
  fi

  # nothing to detect → the pane falls back to a plain shell, like missing yazi
  d4="$(make_repo tmux-nodetect 'AI_CMD="echo AI-LAUNCHED"
STATUS_CMD=""')"
  t7="$WORK/case-tmux-nodetect"
  run_tmux "$d4" "$t7" --test >/dev/null
  log="$(cat "$t7/log")"
  assert_contains     "tmux --test: pane still created with nothing detected" "$log" "split-window -v -d -t %1"
  assert_not_contains "tmux --test: no command sent to a plain-shell pane"    "$log" "send-keys -t %2"

  # --test composes with --ai, and an unknown flag is refused
  out="$(run_tmux "$d" "$WORK/case-tmux-both" --test --ai 'echo OTHER-AI')"
  assert_contains "tmux --test: composes with --ai" "$out" "OTHER-AI"
  t6="$WORK/case-tmux-badflag"
  out="$(run_tmux "$d" "$t6" --nope)"
  assert_contains     "tmux: unknown flag refused"    "$out" "unknown flag"
  assert_not_contains "tmux: unknown flag builds nothing" "$(cat "$t6/log" 2>/dev/null)" "split-window"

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

  # --test: TEST_CMD rides the bottom-right split as its INITIAL command
  # (run-command semantics), so it starts on its own — no Enter needed.
  t2="$WORK/case-supa-flag-test"
  run_supacode "$d" "$t2" --test >/dev/null
  log="$(cat "$t2/log")"
  assert_contains     "supacode --test: test cmd is the bottom-right split's command" "$log" "surface split -t tab1 -s surf-1 -d v -i echo TESTING"
  assert_not_contains "supacode --test: yazi replaced, not stacked"                   "$log" "yazi"
  state="$(cat "$t2/ai-layout-tab1")"
  assert_contains "supacode --test: pane remembered as testpane" "$state" "testpane=surf-2"
fi

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
