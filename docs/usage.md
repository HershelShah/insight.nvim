# Usage

This document describes a review from start to hand-back.

## Targets, units and steps

A **target** is what you review. A target has one or more **units**. A unit is
one commit, the working tree, or a squashed range. Each unit has a
**walkthrough**: an Overview step, the steps of the agent, and "Other changes".
A step holds hunks.

| Command | Target | Units |
|---|---|---|
| `:Insight` | Working tree changes | One unit: HEAD to the working tree, plus untracked files |
| `:Insight` (clean tree) | merge-base(origin/HEAD, HEAD)..HEAD | One unit for each commit |
| `:Insight <rev>` | One commit | One unit. The base is the parent. |
| `:Insight A..B` | A range | One unit for each non-merge commit, oldest first |
| `:Insight pr <N>` | A pull request | One unit for each commit between the merge-base and the PR head |

Notes:

- A clean tree needs `origin/HEAD`. If it is missing, run `git remote set-head origin -a`.
- `:Insight pr <N>` runs `gh pr view` and `git fetch origin pull/<N>/head`. It never checks out the PR.
  The PR body shows in the Overview.
- The working tree check ignores submodules. Binary untracked files are skipped.
- `:Insight` outside a git repository shows an error.

## The review tab

```
+- outline (34 cols) --+- code window -----------------------------------+
|                      |                                                 |
|                      +- context pane (12 lines) -----------------------+
+----------------------+-------------------------------------------------+
```

### Outline

The outline shows the target title, the progress (`reviewed 3/11`), a `STALE:`
line when the walkthrough is stale, and the units. With one unit, the unit level
is hidden. Only the current unit is open. Only the current step lists its hunks.

| Mark | Meaning |
|---|---|
| `▸` | Current step or hunk. Also an unopened unit. |
| `▾` | Current unit |
| `✓` | Reviewed hunk, or a step with all hunks reviewed |
| `r/n` | Reviewed hunks / hunks of the step |

Steps are numbered. The Overview and "Other changes" have no number.

### Code window

The winbar shows the file, the unit (`c2/3`), the step and the hunk position,
for example `src/cache.lua · c2/3 · step 2/3 · hunk 4/11  [real]`.

| Buffer | When | Properties |
|---|---|---|
| Real buffer | The new side of the unit equals the file in the working tree | Normal file. LSP, gitsigns and treesitter work. |
| Read-only buffer `insight://<sha7>/<path>` | The file differs from the working tree (for example an old commit) | No LSP. Treesitter highlights it. The winbar shows `[<sha7>, read-only]`. |

A deleted file opens as a read-only buffer with the old content. All its lines
show as removed. A binary file has an outline row and no code view.

The plugin draws the diff on the new side with marks:

| Mark | Meaning |
|---|---|
| Line highlight and `▎` sign | Added line (`InsightAdd`) |
| `- text` lines above the position | Removed line (`InsightDelete`) |
| Highlighted line number | Current hunk (`InsightCurrent`) |
| `✓` at the end of the hunk | Reviewed hunk |
| Note text at the first line | The note of the agent for this hunk |
| `C1`, `Q1` | Comments and questions on this hunk |

You can edit a real buffer. LSP `gd` and `gr` work in it.

### Context pane

The context pane shows, for the current position:

1. The step title and its explanation. For a commit unit it shows the commit.
2. The hunk note, as `**Hunk:** ...`.
3. Related links, as `→ path:line  note`. Press `<CR>` on one to open it in the code window.
   The plugin sets a jump mark first, so `<C-o>` returns.
4. The sections of `review.md` for this hunk.
5. On the Overview: the sections of hunks that are no longer in the review, under `### Outdated`.

It follows the cursor. When you move the cursor in the code window into another
hunk of the same file, the pane shows that hunk.

## Navigation

| Key | Action |
|---|---|
| `]h` / `[h` | Next / previous hunk in reading order. It crosses files, steps and units. |
| `]]` / `[[` | Next / previous step. It crosses units. Each unit starts at its Overview. |
| `<CR>` in the outline | Go to the row. |

The keys are buffer-local on the code buffer. The plugin saves an earlier map
(for example the gitsigns `]h`) and restores it when the buffer leaves the
review or the tab closes. The plugin takes the map again if another plugin
sets it later.

Closing the outline, the code window or the context pane closes the review.
`q` in a pane closes it too. A running agent stops.

## Reviewed marks

Press `<leader>ir` on the code buffer. The plugin toggles the hunk and goes to
the next unreviewed hunk. Press `x` in a pane to toggle without moving.
The plugin never marks a hunk by itself.

State lives in `state.json` (see [architecture](architecture.md#storage)). A
mark belongs to the hunk content, so it survives line shifts. A hunk with
changed content is unreviewed again.

## Comments and questions

All comments and questions live in `review.md`. You edit it as a normal file.
The plugin finds the sections of a hunk by the key in the header (`h:<key>`),
so line shifts do not lose them.

### Format

````markdown
# Review: origin/HEAD..HEAD (3 commits)
Types: issue = must fix. suggestion = proposed change. note = FYI. question = answered below, no action unless stated.

### [issue] src/cache.lua:41-41 h:3fa9c1e2a0b4 @a1b2c3d
```lua
local store = setmetatable({}, {__mode = "k"})
```
String keys are never collected.

### [question] src/cache.lua:41-41 h:3fa9c1e2a0b4 @a1b2c3d
**Q:** Why not an LRU?
**A:** A weak table frees entries with the buffers.
````

| Part | Meaning |
|---|---|
| `# Review: ...` | Title. `(N commits)` shows for more than one unit. |
| `### [type] file:l1-l2` | Section header. Lines are new-side lines. |
| `h:<key>` | Hunk key. It must be hex. The plugin matches sections by it. |
| `@<rev>` | Short commit of the unit, or `worktree`. |
| Fenced block | The quoted lines. The fence is one backtick longer than the longest run in the quote. |

Types: `issue` (must fix), `suggestion` (proposed change), `note` (for your
information), `question` (answered in the section, no action unless stated).

### Comment

1. Put the cursor in a hunk. In visual mode, select lines.
2. Press `<leader>ic`. The plugin opens `review.md` in a split above the context pane and appends a section of type `note`.
3. The cursor is on the empty line in insert mode. Change the type if you want, write the text.
4. Run `:w`. The plugin redraws the `C` counts. Run `:q` to close the split.

On the Overview, `<leader>ic` shows "no hunk here".

### Question

1. Press `<leader>ia` on a hunk. In visual mode, select lines. Type one line.
2. The plugin appends `**Q:** ...` to the question section of the hunk. It creates the section if needed.
3. The plugin asks the agent. The context pane shows `**A:** (waiting...)`.
4. The answer arrives in one piece. The plugin appends `**A:** ...` to the section.

For a long question, write `**Q:** ...` in the section yourself. Put the cursor
in the section and press `<leader>ia` in the `review.md` buffer. The plugin
sends the unanswered question.

Each question is stateless. The prompt holds the summary, the step, the hunk,
20 lines of context on each side, the selected lines, the earlier Q/A pairs of
that section, and the question. A hunk takes one open question at a time.

## Hand back

Press `<leader>id`. The plugin copies this line to the `+` register (and the
unnamed register) and shows the count:

```
Address the review in /path/to/repo/.git/insight/<slug>/review.md
insight: 2 comments, 7/11 hunks reviewed
```

Paste the first line to your agent. The count is the number of sections that
are not questions. In `review.md`, `<leader>id` works too.

## Squash and regenerate

| Key | Action |
|---|---|
| `s` | Switch between one unit for each commit and one squashed unit for base..head. Only for more than one unit. The plugin keeps the choice in `state.json`. |
| `R` | Generate the walkthrough of the current unit again with the agent command. |

A squashed unit ignores git notes, because the note of the last commit does not
describe the squash. It uses the cache or the generator.

`R` writes the result to the cache and uses it in this session. A git note
whose base matches the unit wins again when you reopen the review (see
[agents.md](agents.md#walkthrough-sources)).

## What STALE means

`STALE: <reason>` in the outline says that the walkthrough may not fit the
code. The plugin still shows it. It never regenerates by itself.

| Reason | Cause |
|---|---|
| `base mismatch`, `head mismatch` | The note was written for other commits. |
| `N anchors unmatched` | `N` anchors of the walkthrough match no hunk (nearest hunk within 3 lines counts as a match). |
| `edited during review` | A file changed while you reviewed. See below. |

Press `R` to regenerate.

## Files that change during a review

For a working tree review, the plugin diffs again when Neovim writes a file or
reloads it after a change on disk (`BufWritePost`, `FileChangedShellPost`). Use
`:checktime` to force the reload check.

- A hunk with the same content keeps its reviewed mark and its comments, at its new line.
- A hunk that is gone leaves its step.
- A new or changed hunk goes to "Other changes", and the outline shows `STALE: edited during review`.
- If the cursor hunk changed, the cursor goes to the start of its step.

Commit units do not change, so the plugin does not diff them again.
