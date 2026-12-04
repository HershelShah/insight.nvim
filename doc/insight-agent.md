# insight: walkthrough convention for agents

A reviewer uses the plugin insight.nvim to read your change hunk by hunk.
Write a walkthrough so that the reviewer reads the change in a good order.

## Where this file goes

- Claude Code: add the line `@/path/to/insight/doc/insight-agent.md` to the
  project `CLAUDE.md`.
- Kiro CLI: copy this file to `AGENTS.md` or `.kiro/steering/insight.md`.
  Unconfirmed: whether a headless `kiro-cli chat --no-interactive` run loads them.
- Setup of the `agent` command for the plugin: see `docs/agents.md` in the plugin or `:help insight-setup`.

## What to do

The walkthrough is JSON in a git note. Do not write it to a file in the
repository. Git notes stay local: do not push them.

1. After you change files (no commit yet), attach the walkthrough to `HEAD` in
   the ref `insight-worktree`. Set `head` to `"WORKTREE"` and `base` to the
   output of `git rev-parse HEAD`. Run one plain command, with no pipe, no
   heredoc and no temporary file, so that permission rules for `git notes` match:
   `git notes --ref insight-worktree add -f -m '<json>' HEAD`
   Write the JSON on one line inside single quotes. Inside the JSON, write an
   apostrophe as `\u0027` and a line break as `\n`.
2. After `git commit`, attach the walkthrough to the new commit in the ref
   `insight`. Set `head` to the new commit sha and `base` to its parent sha:
   `git notes --ref insight add -f -m '<json>' HEAD`
   For the first commit of a repository there is no parent: set `base` to
   `4b825dc642cb6eb9a060e54bf8d69288fbee4904` (the empty tree).
   Then remove the note of step 1 from the parent:
   `git notes --ref insight-worktree remove --ignore-missing HEAD~1`
3. If you change files again, write the note again. Write it last, after the
   final edit, so that the line numbers are correct.
4. Group hunks by intent. Put foundations first. Keep each step under about 8 hunks.

## Format

```json
{ "insight": 1, "base": "<sha>", "head": "<sha>|WORKTREE",
  "summary": "markdown",
  "steps": [ { "title": "Cache layer", "why": "markdown",
               "hunks":   [ { "at": "src/cache.lua:41", "note": "optional" } ],
               "related": [ { "at": "lua/loader.lua:31", "note": "caller" } ] } ] }
```

- `at` is `path:line`. The line is any new-side line of the hunk.
  For a pure deletion, use the new-side position from the `@@` header.
  If no hunk has the line, the nearest hunk of that file within 3 lines matches.
- A hunk that you list twice belongs to its first step.
  A hunk that you list nowhere goes to "Other changes".
- A step that matches no hunk is dropped.
- `related` anchors can point to lines outside the diff.
- Do not list a hunk that you did not change. Do not invent line numbers.

## Review feedback

The reviewer writes comments in `review.md`. The reviewer gives you the line
`Address the review in <path>/review.md`. Each section header has a type:

- `issue`: you must fix it.
- `suggestion`: a proposed change.
- `note`: for your information.
- `question`: already answered in the section. No action unless the text says so.
