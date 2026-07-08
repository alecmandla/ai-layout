# demo.tape — VHS script for the README demo gif.
#
#   brew install vhs
#   vhs docs/demo.tape        # run from the ai-layout repo root; writes docs/demo.gif
#
# Records a plain tmux session: build the layout, then bring up the test
# pane. Uses ~/Tools/sowtime (a small demo repo with a committed .ai-layout:
# TEST_CMD plus a projstatus hierarchy for the top-right pane).
#
# Before recording: run `claude` once inside the demo repo so the first-run
# trust prompt is out of the way.

Output docs/demo.gif
Set FontSize 15
Set Width 1400
Set Height 800
Set Theme "Catppuccin Mocha"

# Invisible setup: start from a clean slate even if a previous take left a
# `demo` session behind, and force the tmux backend. (A tmux server started
# from a Supacode terminal inherits SUPACODE_WORKTREE_ID, which wins backend
# detection — without this the splits land in your real Supacode tab.)
Hide
Type "export SUPACODE_WORKTREE_ID= AI_LAYOUT_BACKEND=tmux; tmux kill-session -t demo 2>/dev/null; tmux set-environment -g SUPACODE_WORKTREE_ID '' 2>/dev/null; tmux set-environment -g AI_LAYOUT_BACKEND tmux 2>/dev/null; clear"
Enter
Sleep 1s
Show

Type "tmux new-session -s demo"
Enter
Sleep 1s

# Invisible: without these, claude fills its status line with tmux setup
# hints ("focus-events off", "add 'set -g mouse on'") for the whole take.
Hide
Type "tmux set -g focus-events on; tmux set -g mouse on; clear"
Enter
Sleep 500ms
Show

Type "cd ~/Tools/sowtime"
Enter
Sleep 500ms

Type "ai-layout"
Enter
Sleep 1s                    # splits appear
Hide                        # jump-cut over the noisy seconds: yazi probes the
Sleep 20s                   #   terminal and can flash a "Terminal response
Show                        #   timeout" warning (slow under VHS) while claude
Sleep 4s                    #   starts up — then: the finished workspace

Ctrl+C                      # claude is a child, not exec'd — quitting it
Sleep 500ms                 #   (double ctrl-c) drops the pane into a shell
Ctrl+C
Sleep 2s                    # let claude tear down fully before typing

Type "ai-layout test"
Enter
Sleep 6s                    # smoke tests run in the new pane

Sleep 2s
