# insight.nvim

An agent changes many files in one go. A diff shows every change but gives no
order and no reasons. Reading it takes effort, and review notes get lost.

insight.nvim opens a review tab in Neovim. It walks you through a change set
hunk by hunk and commit by commit. Each step has an explanation, written by your
agent or by the plugin's agent command. You mark hunks as reviewed, comment on
them and ask questions. All comments and answers go to one file, `review.md`.
You hand that file back to the agent.

```
┌──────────────────────────────────┬────────────────────────────────────────────────────────┐
│ origin/HEAD..HEAD  3 commits     │ src/cache.lua · c1/3 · step 2/3 · hunk 4/11  [real]    │
│ reviewed 3/11                    │ 40  local M = {}                                       │
│ STALE: 1 anchor unmatched        │     - local store = {}                                 │
│ ▾ 1/3 a1b2c3d add cache          │ 41  local store = setmetatable({}, {__mode = "k"})  C1 │
│     Overview                     │ 42  function M.get(key)                                │
│   ✓ 1 Config schema  2/2         │ 43    return store[key]                                │
│   ▸ 2 Cache layer  1/3           ├────────────────────────────────────────────────────────┤
│       ✓ src/cache.lua:12         │ ## Step 2/3 Cache layer  (commit a1b2c3d)              │
│       ▸ src/cache.lua:41         │ Replaces the table with a weak table.                  │
│     Other changes  0/1           │ **Hunk:** `store` becomes weak-keyed.                  │
│ ▸ 2/3 d4e5f6a wire loader        │ → lua/loader.lua:31  caller of M.get                   │
│ ▸ 3/3 0718aab tests              │                                                        │
└──────────────────────────────────┴────────────────────────────────────────────────────────┘
```

The left pane is the outline. The top right is the code window. The bottom right
is the context pane. See [docs/usage.md](docs/usage.md).

## Requirements

- Neovim 0.10 or later
- git
- An agent command that reads a prompt on stdin. This is optional. Without it,
  a review opens in file order with no explanations.
- `gh`, only for `:Insight pr`

## Install

With [lazy.nvim](https://github.com/folke/lazy.nvim), from GitHub:

```lua
{
  "HershelShah/insight.nvim",
  cmd = "Insight",
  keys = { { "<leader>ii", "<cmd>Insight<cr>", desc = "insight" } },
  opts = {},
}
```

From a local directory:

```lua
{
  dir = "~/insight",
  cmd = "Insight",
  keys = { { "<leader>ii", "<cmd>Insight<cr>", desc = "insight" } },
  opts = {},
}
```

The plugin defines no global key. Define `<leader>ii` in your config, as above.

## Quick start

1. Install the plugin and set your agent command (see Agent setup).
2. Let your agent change some files in a git repository.
3. Run `:Insight`. The review tab opens on the Overview.
4. Press `]h` to read hunk by hunk. Press `<leader>ir` to mark a hunk reviewed.
5. Press `<leader>ic` to comment. Press `<leader>id` and paste the line to your agent.

## Commands

| Command | Reviews |
|---|---|
| `:Insight` | Working tree changes, else merge-base(origin/HEAD)..HEAD |
| `:Insight <rev>` | One commit |
| `:Insight A..B` | A range, one unit for each commit |
| `:Insight pr <N>` | A GitHub pull request. The plugin never checks it out. |
| `:Insight agent-doc` | Opens the convention for agents that write walkthroughs |

## Keys

The keys work only in the review tab.

| Key | Where | Action |
|---|---|---|
| `]h` / `[h` | code buffer | Next / previous hunk |
| `]]` / `[[` | code buffer | Next / previous step |
| `<leader>ir` | code buffer | Toggle reviewed, go to the next unreviewed hunk |
| `<leader>ic` | code buffer, panes | Comment on the hunk (visual mode: on the lines) |
| `<leader>ia` | code buffer, panes | Ask the agent about the hunk (visual mode: about the lines) |
| `<leader>id` | code buffer, panes | Copy the hand-back line, show the progress |
| `<CR>` | panes | Jump to the row, or open a `→ path:line` link |
| `x` | panes | Toggle reviewed |
| `s` | panes | Toggle squashed / by commit |
| `R` | panes | Regenerate the walkthrough of the current unit |
| `q` | panes | Close the review |

"Panes" means the outline and the context pane.

## Agent setup

The plugin sends prompts to the `agent` command. It uses them to write
walkthroughs and to answer questions. Claude Code:

```lua
opts = {
  agent = { "claude", "-p", "--allowedTools", "Bash(git diff *),Bash(git show *),Bash(git status *),Read,Grep" },
}
```

Kiro CLI uses `{ "kiro-cli", "chat", "--no-interactive" }`. See
[docs/agents.md](docs/agents.md) for the details, and for how to make your coding
agent write walkthroughs into git notes.

## Health check

```vim
:checkhealth insight
```

It checks Neovim, git, the agent command and `gh`.

## Documentation

| Document | Content |
|---|---|
| [docs/usage.md](docs/usage.md) | The review flow, `review.md`, STALE |
| [docs/agents.md](docs/agents.md) | Agent command, walkthrough sources, git notes |
| [docs/architecture.md](docs/architecture.md) | Modules, data model, design decisions |
| [docs/development.md](docs/development.md) | Tests, formatting, CI |
| [doc/insight.txt](doc/insight.txt) | The Vim help: `:help insight` |
| [doc/insight-agent.md](doc/insight-agent.md) | The convention you give to your coding agent |

## License

MIT. See [LICENSE](LICENSE).
