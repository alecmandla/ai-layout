# demo.tape — VHS script for the README demo gif.
#
#   brew install vhs
#   vhs docs/demo.tape        # writes docs/demo.gif
#
# Records a plain tmux session: build the layout, then bring up the test
# pane. Run it from a repo with a .ai-layout (TEST_CMD set) for best effect;
# swap the `cd` below to point at one of yours.

Output docs/demo.gif
Set FontSize 15
Set Width 1400
Set Height 800
Set Theme "Catppuccin Mocha"

Type "tmux new-session -s demo"
Enter
Sleep 1s

Type "cd ~/your-project"    # ← a repo with a committed .ai-layout
Enter
Sleep 500ms

Type "ai-layout"
Enter
Sleep 6s                    # layout builds; AI tool starts in the left pane

Type "ai-layout test"       # type this in the AI pane's shell via a popup,
Enter                       #   or detach first — adapt to taste
Sleep 4s

Sleep 2s
