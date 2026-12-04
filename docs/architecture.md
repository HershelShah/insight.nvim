# Architecture

This document is for contributors. It describes the modules, the data model, the
data flow and the reasons for the main decisions. Read [usage](usage.md) first.

## Modules

| Module | Job |
|---|---|
| `plugin/insight.lua` | Defines `:Insight` and its completion. Defines no key. |
| `lua/insight/init.lua` | `setup()`, the config, the `:Insight` dispatch (`open`, `close`, `complete`). |
| `lua/insight/git.lua` | Runs git. Resolves a target to units. Parses `-U0` diffs into hunks. Computes hunk keys and the diff hash. Reads notes. Decides real or read-only buffer (`blob_matches`). |
| `lua/insight/walkthrough.lua` | Loads a walkthrough from a note or the cache. Resolves anchors to hunks. Adds the Overview and "Other changes". Gives the stale reason. Fits a walkthrough to a new diff. |
| `lua/insight/agent.lua` | Builds the prompts. Runs the agent command. Cleans the output and extracts the JSON. |
| `lua/insight/review.lua` | Reads and writes `state.json` and `review.md`. Parses section headers. Counts comments. Builds the hand-back line. |
| `lua/insight/render.lua` | Chooses the buffer for a file of a unit. Draws the diff with extmarks. Defines the highlight groups. |
| `lua/insight/panes.lua` | Draws the outline, the context pane and the winbar. Draws the marks of the current file. |
| `lua/insight/feedback.lua` | Comment, ask and hand-back. Opens `review.md` in a split. |
| `lua/insight/view.lua` | Owns the session. Opens and closes the tab. Positions, navigation, key maps and autocmds. Starts the generator. Diffs again on file changes. |
| `lua/insight/health.lua` | `:checkhealth insight`. |

Dependencies point downward: `view` uses `feedback`, `panes`, `render`,
`walkthrough`, `agent`, `review` and `git`. `git` uses no other module.

## Data model

### Target

What you review: `{ title, slug, base?, head?, units }`. The slug names the
review directory: `wt-<branch>` (`wt-<sha7>` on a detached HEAD), `<sha7>`,
`<a7>..<b7>` or `pr-<N>`.

### Unit

One commit, the working tree, or a squashed range:

| Field | Meaning |
|---|---|
| `base`, `head` | Commit shas. For the working tree, `head` is `"WORKTREE"` and `base` is `HEAD`. For a root commit, `base` is the empty tree. |
| `title`, `message`, `pr_body` | Shown in the outline and the Overview. |
| `squashed` | True for the squashed unit. |
| `hunks` | Set by `git.hunks`. |
| `diff_hash` | `sha256` of the `-U0` patch. For the working tree, it also covers the untracked files. |

### Hunk

`{ file, old_start, old_count, new_start, new_count, removed[], added[], key }`.
Two flags exist: `binary` (a file with no text hunk, such as a binary file or a
pure rename) and `untracked` (a new file in the working tree, shown as all added).

The plugin reads the diff with `git diff --no-color --no-ext-diff -M -U0
--diff-algorithm=histogram`. For the working tree it diffs against `HEAD` and
adds the untracked files. It never touches the index.

### Hunk key

The first 12 hex characters of `sha256(file \0 removed \0 added)`. The key does
not hold line numbers. A line shift keeps the key. A content change gives a new
key, so a changed hunk is unreviewed. Two hunks with the same file and content
share a key. The plugin treats them as one for reviewed marks and comments.

### Walkthrough

`{ source, summary, stale, steps }`. `source` is `note`, `cache`, `generated` or
`files`. A step is `{ title, kind, why, hunks, related }`. `kind` is `overview`,
`other` or nil. Each entry of `hunks` is `{ hunk, note }`. Each entry of
`related` is `{ path, line, note }`.

### Session

`view.session` is the open review. It holds the root, the target, the units
(squashed or not), their walkthroughs, the reviewed marks, the window and buffer
ids, the saved key maps and the running generators. It also holds the **positions**:
a flat list `entries` in reading order, one for each hunk, and one for a step with
no hunks (the Overview). The review cursor is an index into this list. Navigation moves it.

## Data flow

1. `:Insight <arg>` calls `init.open`. It finds the repository root.
2. `git.resolve` turns the argument into a target with units.
3. `view.open` loads `state.json` (`review.load_state`) and builds the session.
4. `view.build` calls `walkthrough.load` for each unit. That calls `git.hunks`, reads the note, then the cache. With neither, it returns file order.
5. `list_positions` flattens the walkthroughs into positions.
6. `view.open` creates the tab, the outline, the context pane and the autocmds.
7. `refresh` draws the outline and the context pane (`panes`). `show_code` gets the buffer from `render.buffer`, puts the review keys on it, and draws the marks with `panes.marks` and `render.draw`.
8. If the walkthrough has source `files`, the unit has hunks, and the agent command exists, `refresh` starts `agent.generate`. The callback saves the cache, rebuilds the positions and keeps the cursor on the same hunk key.
9. Keys call `feedback` and `review`. They write `review.md` and `state.json`, then the panes redraw.

## Storage

Everything lives under `git rev-parse --git-common-dir`/insight, shared by all
worktrees of the repository:

```
insight/
  cache/<diff_hash>.json      generated walkthroughs
  <slug>/state.json           { "reviewed": { "<hunk key>": true }, "squash": false }
  <slug>/review.md            comments and Q&A, and the hand-back file
```

`review.save_state` writes a temporary file and renames it. Walkthroughs from
agents live in git notes, not here.

## Decisions

### Inline diff with extmarks

The plugin draws the diff on the new-side buffer. Added lines get a line
highlight and a sign. Removed lines are virtual lines above the position.

Reason: the review is hunk-first, with one code window. Diff mode needs two
windows and is file-first. The plugin avoids a native binary dependency and
avoids the global state that gitsigns `change_base` changes.

### Real buffers when the file matches

When the new side of a unit equals the working tree file, the code window shows
the real buffer. Otherwise it shows a read-only `insight://` buffer.

Reason: a real buffer gives LSP, gitsigns, treesitter and auto-reload with no
extra code. A read-only buffer is the only correct view of an old commit.
Treesitter still highlights it.

### review.md as the single store

Comments and Q&A live only in `review.md`. There is no JSON store of threads.

Reason: you edit plain text with multiple lines, and the agent reads the same
file. The hand-back needs no export step.

### Content-based hunk keys

Reviewed marks and `review.md` sections use the hunk key, not line numbers.

Reason: agents edit files during a review. A key survives line shifts, so marks
and comments stay on the right hunk. A real content change correctly resets the
hunk to unreviewed.

### Notes over a sidecar file

Agent-written walkthroughs live in git notes. The plugin has no sidecar file such
as `.insight/walkthrough.json`.

Reason: a note puts nothing in the working tree, and a pull request cannot carry
it. The cost: a rebase or an amend loses a note unless `notes.rewriteRef` is set,
and a squash merge loses it. The cache and the generator cover those cases.

### Stateless questions

Each question is one agent run with its own prompt. It carries the earlier Q/A
pairs of the hunk, read from `review.md`.

Reason: no session flags, so any command that reads stdin works. The state is in
`review.md`, where you can see and edit it.

### Other choices

| Choice | Reason |
|---|---|
| No global key | Your config owns the key space. The review keys exist only on review buffers. |
| `]h` and `[h` override earlier maps | Same keys as gitsigns, for muscle memory. The plugin restores the earlier maps. |
| Reviewed only by key press | A progress count means something only if you set it. |
| Generate lazily, once for each unit | No cost until you enter a unit. The plugin never regenerates by itself, because that reorders the outline under you. |
| By-commit units for ranges and PRs | It matches commit by commit review. `s` squashes. |
| File order as the fallback | A review works with no agent. |
| The answer arrives in one piece | A waiting marker shows until then. |
