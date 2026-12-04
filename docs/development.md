# Development

## Requirements

- Neovim 0.10 or later
- git
- [stylua](https://github.com/JohnnyMorganz/StyLua) for formatting
- `lua-language-server` (optional): `.luarc.json` configures it for the Neovim runtime

## Run the tests

```sh
make test
make test SPEC=view
make test SPEC=tests/view_spec.lua
```

`make test` runs `nvim --headless -u NONE -l tests/run.lua`. The runner loads
every `tests/*_spec.lua` in name order, prints `ok` or `FAIL` for each test and a
count, and exits non-zero if a test failed. `SPEC` takes a name (`view` runs
`tests/view_spec.lua`) or a path.

The runner isolates the tests:

- It sets `GIT_CONFIG_GLOBAL=/dev/null` and `GIT_CONFIG_NOSYSTEM=1`. Your git config has no effect.
- It puts `tests/bin` first in `PATH`. That folder holds the fake `gh`.
- It sets the agent command to a name that does not exist. A test that needs an agent sets the fake agent.

No test calls a real agent or the network.

## The fake agent

`tests/fake_agent.sh` is a shell script that stands in for the agent command. It
saves stdin and prints a file. Environment variables control it:

| Variable | Effect |
|---|---|
| `FAKE_AGENT_OUT` | File that the agent prints to stdout |
| `FAKE_AGENT_STDIN` | File that receives the prompt |
| `FAKE_AGENT_EXIT` | Exit code (default 0) |
| `FAKE_AGENT_COUNT` | File that gets one line for each run |
| `FAKE_AGENT_SLEEP` | Seconds to wait before the answer |
| `FAKE_AGENT_PID`, `FAKE_AGENT_PWD` | Files that receive the process id and the working directory |
| `FAKE_AGENT_STYLE=kiro` | Prints like a chat CLI: a `> ` banner, tool lines and ANSI codes |
| `FAKE_AGENT_TAIL` | Text printed after the answer |

## The fake gh

`tests/bin/gh` answers `gh pr view ...` with the file `$GH_PR_JSON`. It saves its
arguments to `$GH_ARGV_FILE`. Every other call fails.

## Helpers

`tests/helpers.lua` provides:

| Helper | Use |
|---|---|
| `H.test(name, fn)` | Register a test |
| `H.eq(want, got, msg)` | Assert deep equality |
| `H.repo()` | A scratch git repo with `:write(path, text)`, `:commit(msg)`, `:git(...)` |
| `H.fixture(opts)` | A repo with branch `feat`, three commits and a bare `origin` |
| `H.with_agent(env, opts, fn)` | Run `fn` with the fake agent and `env` set |
| `H.review(fn, setup, arg)` | Open a review in a fixture, run `fn(session, repo)`, close it |
| `H.press(keys)` | Feed keys |
| `H.wait(cond)` | Wait up to 5 seconds for a condition |
| `H.notices(fn)` | Collect `vim.notify` messages |
| `H.outline_text(s)`, `H.context_text(s)` | Text of the outline and the context pane |

## Add a spec

1. Create `tests/<name>_spec.lua`. The runner finds it by the `_spec.lua` suffix.
2. Start with `local H = require("tests.helpers")`.
3. Register tests with `H.test("what happens", function() ... end)`. Use `H.eq` to assert.
4. Run `make test SPEC=<name>`, then `make test`.

Example:

```lua
local H = require("tests.helpers")

H.test("the review opens on the Overview", function()
	H.review(function(s)
		H.eq(true, H.outline_text(s):find("Overview", 1, true) ~= nil)
	end)
end)
```

## Format and static check

```sh
make lint
make format
```

`make lint` runs `stylua --check lua plugin tests`. `make format` applies it.
`stylua.toml` sets tabs and a column width of 120. Set another binary with
`make lint STYLUA=/path/to/stylua`.

For a static check, run `lua-language-server --check .` from the plugin root.
It reads `.luarc.json`.

## CI

`.github/workflows/test.yml` runs on every push and pull request:

| Job | Runs |
|---|---|
| `test` | `make test` on Neovim `stable` and `nightly` |
| `lint` | `stylua --check lua plugin tests` |

## Docs

| File | Role |
|---|---|
| `README.md`, `docs/` | Markdown documentation |
| `doc/insight.txt` | The Vim help. `tests/docs_spec.lua` runs `:helptags` on it. |
| `doc/insight-agent.md` | The convention that `:Insight agent-doc` opens |

`tests/docs_spec.lua` checks that the docs hold the agent setups and that every
relative link between the Markdown files resolves. Change the docs together with
the code.
