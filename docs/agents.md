# Agents

The plugin uses two kinds of agents. Do not confuse them.

| Agent | Job | Setup |
|---|---|---|
| The **agent command** | Runs headless. It writes a walkthrough when none exists, and it answers your questions. | `agent` in `setup()` |
| The **coding agent** | Changes your code. It can write the walkthrough into a git note. | A convention file, see [below](#make-your-coding-agent-write-walkthroughs) |

## The agent command

```lua
require("insight").setup({
  agent = { "claude", "-p" },
  max_prompt_lines = 1500,
})
```

| Option | Default | Meaning |
|---|---|---|
| `agent` | `{ "claude", "-p" }` | The argv of the agent command. The plugin writes the prompt to stdin and reads stdout. |
| `max_prompt_lines` | `1500` | A unit with more changed lines (added plus removed) gets a prompt with the hunk index and no patch. |

`setup()` is optional. It merges the table into the defaults.

### Claude Code

```lua
agent = { "claude", "-p", "--allowedTools", "Bash(git diff *),Bash(git show *),Bash(git status *),Read,Grep" }
```

The `--allowedTools` list matters for a unit above `max_prompt_lines`. Its
prompt has no patch, so the agent runs `git diff` itself. `claude -p` denies a
tool that needs approval. For small units, `{ "claude", "-p" }` is enough.

### Kiro CLI

```lua
agent = { "kiro-cli", "chat", "--no-interactive" }
```

Unconfirmed: the id of the Kiro shell tool for `--trust-tools=<ids>`. Without
it, Kiro cannot read a unit above `max_prompt_lines`. With Kiro, raise
`max_prompt_lines`.

### How the plugin runs the command

1. The plugin builds a prompt (see below) and starts the command with `vim.system`, asynchronously.
2. The working directory is the repository root. The prompt goes to stdin.
3. The plugin strips ANSI codes from stdout and stderr.
4. A non-zero exit code shows a warning with the first line of stderr.
5. Closing the review kills a running agent.

If the command is not executable, the review opens in file order and generates
nothing. `:checkhealth insight` shows this.

**Walkthrough prompt.** It holds the JSON schema and the rules, the base and
head, the commit message and the PR body, a hunk index (one line for each hunk:
`path:new_start -removed/+added first-changed-line`) and the patch with 3 lines
of context. Above `max_prompt_lines`, the prompt holds the index and says how to
read the diff.

**Walkthrough output.** The plugin takes the body of a ` ```json ` fence if
there is one. Otherwise it searches the text for a span that starts on a line
with `{` and ends on a line with `}`. The first span that decodes to an object
with `steps` wins. Text before and after the JSON is ignored. On success, the
plugin saves the JSON in the cache. Otherwise it shows a warning and the review
stays in file order.

**Question prompt.** See [usage](usage.md#question). The plugin uses no session
flags, so any command that reads a prompt works. The whole stdout, trimmed, is
the answer. A `> ` prefix stays in it.

Unconfirmed for Kiro: whether it prints a banner, a `> ` prefix or ANSI codes on
stdout in headless mode. The plugin removes ANSI codes and finds the JSON among
other text. It keeps other text in a question answer.

## Walkthrough sources

The plugin loads the walkthrough of a unit, in this order:

| # | Source | Used when |
|---|---|---|
| 1 | Git note | The note exists and its `base` equals the unit base |
| 2 | Cache | `<git-common-dir>/insight/cache/<diff_hash>.json` exists |
| 3 | Git note (stale) | A note exists but its `base` differs, and no cache entry exists |
| 4 | Generator | None of the above. The plugin runs the agent command when you enter the unit. |
| 5 | File order | No agent command, or the generator failed. One step for each file. |

- The note of a commit unit is on that commit, in `refs/notes/insight`.
- The note of a working tree unit is on `HEAD`, in `refs/notes/insight-worktree`. Its `head` is `WORKTREE`.
- A squashed unit has no note. It uses the cache or the generator.
- The cache key is the hash of the diff, so a cache entry never goes stale.
- A generated walkthrough goes to the cache. The plugin writes nothing else into your repository.
- The plugin generates once for each unit and session. Press `R` to generate again.

The plugin adds the Overview first. It adds "Other changes" last, for hunks that
no step lists. Every hunk is in a step.

### Walkthrough format

```json
{ "insight": 1, "base": "<sha>", "head": "<sha>|WORKTREE",
  "summary": "markdown",
  "steps": [ { "title": "Cache layer", "why": "markdown",
               "hunks":   [ { "at": "src/cache.lua:41", "note": "optional" } ],
               "related": [ { "at": "lua/loader.lua:31", "note": "caller" } ] } ] }
```

| Field | Meaning |
|---|---|
| `base`, `head` | The commits of the unit. For a commit, `base` is the parent (or the empty tree `4b825dc642cb6eb9a060e54bf8d69288fbee4904` for the first commit). For working tree changes, `base` is `HEAD` and `head` is `WORKTREE`. |
| `summary` | Shows in the Overview. |
| `steps[].title`, `why` | The step title and its explanation (markdown). |
| `steps[].hunks[].at` | `path:line`. The line is any new-side line of the hunk. For a pure deletion, use the new-side position of the `@@` header. The nearest hunk of the file within 3 lines matches. |
| `steps[].hunks[].note` | Optional. Shows at the end of the first line of the hunk. |
| `steps[].related[].at` | `path:line`. Can point outside the diff. |

Rules: a hunk listed twice belongs to its first step. A step with no matching
hunk is dropped. An anchor that matches no hunk counts as unmatched and makes the
walkthrough stale.

## Make your coding agent write walkthroughs

[doc/insight-agent.md](../doc/insight-agent.md) is the standing instruction for
the coding agent. `:Insight agent-doc` opens it in a buffer.

| Agent | Where it goes |
|---|---|
| Claude Code | Add the line `@/path/to/insight.nvim/doc/insight-agent.md` to the `CLAUDE.md` of your project. |
| Kiro CLI | Copy the file to `AGENTS.md` or to `.kiro/steering/insight.md` in your project. |

Unconfirmed: whether a headless `kiro-cli chat --no-interactive` run loads
`AGENTS.md` and `.kiro/steering/`.

The convention tells the agent to write the walkthrough with `git notes`. It
does not write a file in the working tree.

## Git notes

| Ref | Holds |
|---|---|
| `refs/notes/insight` | The walkthrough of a commit, on that commit |
| `refs/notes/insight-worktree` | The walkthrough of uncommitted work, on `HEAD` |

Notes stay in your clone. `git push`, `git push --all` and a pull request send
only branches, never `refs/notes/*`. Check the remote:

```sh
git ls-remote origin 'refs/notes/*'
```

Only these commands send notes:

- an explicit `git push origin refs/notes/insight`
- `git push --mirror`
- a push rule in your git config that matches the ref

The plugin never changes your git config and never runs `git push`.

A rebase or an amend makes new commits. Their notes are lost unless you set
`notes.rewriteRef` once. This setting is local and shares nothing:

```sh
git config notes.rewriteRef refs/notes/insight
```

A squash merge on a server also loses the notes. The cache and the generator
cover this case.
