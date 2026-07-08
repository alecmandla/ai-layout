# ai-layout

One command that turns the current terminal tab into an AI coding workspace:
your AI agent on the left where it gets the room, project status and a file
manager stacked on the right, and an on-demand test/deploy pane when you need
one. Works inside [tmux](https://github.com/tmux/tmux) and inside
[Supacode](https://supacode.dev). Configured per repo by a committed
`.ai-layout` file, so every clone and git worktree gets the same workspace.

```
┌─────────────────────────────┬──────────────────────┐
│                             │  projstatus --watch  │
│                             │  (project status)    │
│   claude                    ├──────────────────────┤
│   (AI coding agent)         │  yazi                │
│                             │  (file manager)      │
│                             │                      │
└─────────────────────────────┴──────────────────────┘
        ai-layout

┌─────────────────────────────┬──────────────────────┐
│                             │  projstatus --watch  │
│   claude                    ├──────────────────────┤
│                             │  yazi                │
│                             ├──────────────────────┤
│                             │  npm test -- --watch │
└─────────────────────────────┴──────────────────────┘
        … then: ai-layout test
```

Companion project: [projstatus](https://github.com/alecmandla/projstatus),
a live task-hierarchy dashboard built to sit in that top-right pane —
`ai-layout` auto-detects it and wires it in.

<!-- demo gif: brew install vhs && vhs docs/demo.tape, then uncomment -->
<!-- ![ai-layout demo](docs/demo.gif) -->

## Verbs

Verbs act, flags modify, config declares commands.

| command | what it does |
|---|---|
| `ai-layout` | build the 3-pane layout, then launch the AI tool in the current pane |
| `ai-layout --ai <cmd>` | build with a different AI tool (`ai-layout --ai aider`) |
| `ai-layout test [<cmd>]` | create-or-focus the test pane; run `<cmd>` (default: `TEST_CMD`, else a shell) |
| `ai-layout deploy [<cmd>]` | same pane; run `<cmd>` (default: `DEPLOY_CMD`) |
| `ai-layout help` | usage |

`test` and `deploy` share one pane on purpose — you run one at a time, and
reusing the pane keeps the layout stable. Pane IDs are remembered per
tab/window (in `$TMPDIR`), so `ai-layout test` works mid-session, long after
layout time.

## Install

Requires zsh (the script is zsh; your interactive shell can be anything) and
either tmux or Supacode. [yazi](https://github.com/sxyazi/yazi) and
[projstatus](https://github.com/alecmandla/projstatus) are optional — panes
fall back to a plain shell without them.

```sh
git clone https://github.com/alecmandla/ai-layout
ln -sf "$PWD/ai-layout/ai-layout" /usr/local/bin/ai-layout   # any dir on your PATH
```

Or, instead of the symlink, source the wrapper from `~/.zshrc` (adds the
checkout to your PATH):

```sh
source ~/path/to/ai-layout/ai-layout.zsh
```

Then, inside a tmux session or a Supacode terminal, `cd` into a repo and run
`ai-layout`.

### Backends

The backend is auto-detected: a Supacode terminal (via
`$SUPACODE_WORKTREE_ID`) wins over tmux (via `$TMUX`), and outside both the
command refuses to run. Everything above the multiplexer is shared — each
backend only implements split, focus, run-in-pane, and list-panes.

- **tmux** — splits are synchronous (`split-window -P`), commands enter panes
  via `send-keys` so a finished command drops you into a shell instead of
  closing the pane. Pane memory is keyed by session + window.
- **Supacode** — the CLI sometimes performs a mutation but answers too late
  ("Timed out waiting for response"), so splits are verified by polling the
  surface list, and focus retries until it sticks. Pane memory is keyed by
  tab.

## Per-repo config: `.ai-layout`

A committed `.ai-layout` file at the repo root (sourced as zsh) declares the
commands. Worktrees inherit it because it's tracked. Every key is optional —
see [.ai-layout.example](.ai-layout.example).

| key | meaning | default |
|---|---|---|
| `AI_CMD` | left pane: the AI coding tool | `claude` |
| `STATUS_CMD` | top-right at layout time; `""` = plain shell | auto: `projstatus --watch` if the repo has the hierarchy |
| `TEST_CMD` | default command for `ai-layout test` | none (plain shell) |
| `DEPLOY_CMD` | default command for `ai-layout deploy` | none |
| `TEST_AUTOSTART` | `1` = create the test pane at layout time too | `0` |
| `TEST_PLACEMENT` | `right` (under status pane) or `below` (under AI pane, full width) | `right` |

Example, for a Flutter app:

```sh
AI_CMD="claude"
TEST_CMD="flutter run"
TEST_PLACEMENT="below"
```

## Tests

Stub-based: `tests/stubs/` contains fake `supacode`, `tmux`, and `yazi`
binaries that log every call, and `tests/smoke.sh` runs the real script
against them and asserts on the call log. The supacode split stub always
"times out" like the real CLI sometimes does, so the resilience path is what
gets tested.

```sh
tests/smoke.sh            # everything
tests/smoke.sh tmux       # one group: syntax | tmux | supacode | nobackend
```

## Notes

- The script is zsh (it leans on `${(f)…}`, `${(z)…}`, `${(q)…}`). That's a
  deliberate v1 choice — zsh is the macOS default and a tmux prerequisite is
  already a bigger ask. A POSIX port would be welcome.
- The AI tool runs as a child of the script, not `exec`'d — quitting it
  returns you to your prompt instead of closing the pane.

## License

[MIT](LICENSE)
