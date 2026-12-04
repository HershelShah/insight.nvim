local H = require("tests.helpers")
local git = require("insight.git")

local press = H.press
local wait = H.wait
local outline_text = H.outline_text
local hunk_key = H.key_of
local cache_files = H.cache_files

local function has(seen, text)
	for _, message in ipairs(seen) do
		if message:find(text, 1, true) then
			return true
		end
	end
	return false
end

local function fenced()
	local json = vim.json.encode({
		insight = 1,
		summary = "generated summary",
		steps = {
			{ title = "Text files", why = "why text", hunks = { { at = "nonl.txt:2" }, { at = "new.txt:2" } } },
			{ title = "Lua", why = "why lua", hunks = { { at = "a.lua:3" } } },
		},
	})
	return H.tmpfile("Here is the walkthrough:\n```json\n" .. json .. "\n```\n")
end

local function regenerate(session)
	vim.api.nvim_set_current_win(session.outline_win)
	press("R")
end

H.test("generated JSON regroups the outline, keeps the cursor hunk and writes the cache", function()
	local stdin = vim.fn.tempname()
	H.review(function(session, repo)
		H.with_agent({ FAKE_AGENT_OUT = fenced(), FAKE_AGENT_STDIN = stdin }, nil, function()
			vim.api.nvim_set_current_win(session.code_win)
			press("]h")
			press("]h")
			local key = hunk_key(session)
			regenerate(session)
			wait(function()
				return session.walks[1].source == "generated"
			end)
			H.eq(key, hunk_key(session))
			H.eq(true, outline_text(session):find("1 Text files", 1, true) ~= nil, outline_text(session))
			H.eq(2, #session.walks[1].steps[2].hunks)
			H.eq("other", session.walks[1].steps[4].kind)
			H.eq(1, #cache_files(repo))
			H.eq(true, vim.fn.readfile(stdin)[1]:find("code-review walkthrough", 1, true) ~= nil)
		end)
	end)
end)

H.test("a unit with no walkthrough is generated when the user enters it, once", function()
	local count = vim.fn.tempname()
	H.with_agent({ FAKE_AGENT_OUT = fenced(), FAKE_AGENT_COUNT = count }, nil, function()
		H.review(function(session, repo)
			wait(function()
				return session.walks[1].source == "generated"
			end)
			H.eq("files", session.walks[2].source)
			vim.api.nvim_set_current_win(session.code_win)
			for _ = 1, 10 do
				if session.entries[session.entry_index].unit_index == 1 then
					press("]]")
				end
			end
			wait(function()
				return session.walks[2].source == "generated"
			end)
			H.eq(2, #cache_files(repo))
			press("[[")
			press("]]")
			vim.wait(300)
			H.eq(2, #vim.fn.readfile(count), "each unit ran once")
		end)
	end)
end)

H.test("garbage output keeps file order and notifies", function()
	H.review(function(session, repo)
		H.with_agent({ FAKE_AGENT_OUT = H.tmpfile("not json at all") }, nil, function()
			local seen = H.notices(function(seen)
				regenerate(session)
				wait(function()
					return has(seen, "no walkthrough JSON")
				end)
			end)
			H.eq("files", session.walks[1].source)
			H.eq(0, #cache_files(repo))
		end)
	end)
end)

H.test("a failing agent shows its exit code and keeps file order", function()
	H.review(function(session)
		H.with_agent({ FAKE_AGENT_OUT = H.tmpfile("x"), FAKE_AGENT_EXIT = "3" }, nil, function()
			H.notices(function(seen)
				regenerate(session)
				wait(function()
					return has(seen, "agent exited with code 3")
				end)
			end)
			H.eq("files", session.walks[1].source)
		end)
	end)
end)

H.test("above max_prompt_lines the prompt holds the index and no patch text", function()
	local small, big = vim.fn.tempname(), vim.fn.tempname()
	local function run_with(session, stdin, opts)
		H.with_agent({ FAKE_AGENT_OUT = fenced(), FAKE_AGENT_STDIN = stdin }, opts, function()
			local before = session.generated_walkthroughs[session.units[1]]
			regenerate(session)
			wait(function()
				return session.generated_walkthroughs[session.units[1]] ~= before
			end)
		end)
		return table.concat(vim.fn.readfile(stdin), "\n")
	end
	H.review(function(session)
		local with_patch = run_with(session, small)
		local index_only = run_with(session, big, { max_prompt_lines = 2 })
		H.eq(true, with_patch:find("## Patch", 1, true) ~= nil)
		H.eq(true, with_patch:find("+NEW", 1, true) ~= nil)
		H.eq(true, index_only:find("a.lua:3 -0/+1 NEW", 1, true) ~= nil, index_only)
		H.eq(nil, index_only:find("## Patch", 1, true))
		H.eq(nil, index_only:find("@@ -", 1, true))
		H.eq(true, index_only:find("git show", 1, true) ~= nil)
	end)
end)

H.test("a worktree unit puts untracked files in the prompt", function()
	local stdin = vim.fn.tempname()
	H.review(function(session)
		H.with_agent({ FAKE_AGENT_OUT = H.tmpfile("{}"), FAKE_AGENT_STDIN = stdin }, nil, function()
			H.notices(function(seen)
				regenerate(session)
				wait(function()
					return has(seen, "no walkthrough JSON")
				end)
			end)
			local text = table.concat(vim.fn.readfile(stdin), "\n")
			H.eq(true, text:find("+++ b/fresh.txt", 1, true) ~= nil)
			H.eq(true, text:find("+brand new", 1, true) ~= nil)
			H.eq(true, text:find("+++ b/a.lua", 1, true) ~= nil)
		end)
	end, function(repo)
		repo:write("a.lua", "changed\n")
		repo:write("fresh.txt", "brand new\n")
	end)
end)

H.test("a worktree unit with a deleted tracked file gives a deletion in the prompt, not a new file", function()
	local stdin = vim.fn.tempname()
	H.review(function(session)
		H.with_agent({ FAKE_AGENT_OUT = H.tmpfile("{}"), FAKE_AGENT_STDIN = stdin }, nil, function()
			H.notices(function(seen)
				regenerate(session)
				wait(function()
					return has(seen, "no walkthrough JSON")
				end)
			end)
			local text = table.concat(vim.fn.readfile(stdin), "\n")
			H.eq(true, text:find("+++ /dev/null", 1, true) ~= nil, text)
			H.eq(nil, text:find("+++ b/new.txt", 1, true))
		end)
	end, function(repo)
		vim.fn.delete(repo.dir .. "/new.txt")
	end)
end)

H.test("a worktree unit above max_prompt_lines tells the agent a valid diff command", function()
	local stdin = vim.fn.tempname()
	H.review(function(session)
		H.with_agent(
			{ FAKE_AGENT_OUT = H.tmpfile("{}"), FAKE_AGENT_STDIN = stdin },
			{ max_prompt_lines = 0 },
			function()
				H.notices(function(seen)
					regenerate(session)
					wait(function()
						return has(seen, "no walkthrough JSON")
					end)
				end)
				local text = table.concat(vim.fn.readfile(stdin), "\n")
				H.eq(true, text:find("`git diff " .. session.units[1].base .. "`", 1, true) ~= nil, text)
				H.eq(true, text:find("git status", 1, true) ~= nil, text)
				H.eq(nil, text:find(" WORKTREE`", 1, true))
			end
		)
	end, function(repo)
		repo:write("a.lua", "changed\n")
	end)
end)

H.test("a generate run that is open at close is killed and raises no error", function()
	local repo
	H.review(function(session, repo)
		repo = repo
		H.with_agent({ FAKE_AGENT_OUT = fenced(), FAKE_AGENT_SLEEP = "0.3" }, nil, function()
			regenerate(session)
			require("insight").close()
			vim.v.errmsg = ""
			vim.wait(500)
			H.eq("", vim.v.errmsg)
			H.eq(0, #cache_files(repo))
		end)
	end)
end)

H.test("a generate run that ends after s squashed the review does not change the view", function()
	H.review(function(session, repo)
		H.with_agent({ FAKE_AGENT_OUT = fenced(), FAKE_AGENT_SLEEP = "0.3" }, nil, function()
			local unit = session.units[1]
			regenerate(session)
			press("s")
			H.eq(1, #session.units)
			wait(function()
				return #cache_files(repo) >= 1
			end)
			vim.wait(100)
			H.eq(nil, session.generated_walkthroughs[unit])
		end)
	end)
end)

H.test("without an agent the review opens in file order and does not generate", function()
	H.review(function(session)
		H.eq("files", session.walks[1].source)
		H.eq(nil, next(session.generation_requested))
	end)
end)

local function ask_with(session, question)
	local real = vim.ui.input
	vim.ui.input = function(_, callback)
		callback(question)
	end
	press(",ia")
	vim.ui.input = real
end

H.test("the ask prompt holds the summary, the step title and why, and the hunk", function()
	local stdin = vim.fn.tempname()
	H.review(function(session)
		H.with_agent({ FAKE_AGENT_OUT = fenced() }, nil, function()
			regenerate(session)
			wait(function()
				return session.walks[1].source == "generated"
			end)
			vim.api.nvim_set_current_win(session.code_win)
			for _ = 1, 6 do
				local position = session.entries[session.entry_index]
				if
					session.walks[position.unit_index].steps[position.step_index].title ~= "Lua"
					or position.hunk_index == 0
				then
					press("]h")
				end
			end
			vim.env.FAKE_AGENT_OUT = H.tmpfile("an answer")
			vim.env.FAKE_AGENT_STDIN = stdin
			ask_with(session, "Why?")
			wait(function()
				return vim.fn.filereadable(session.path) == 1
					and table.concat(vim.fn.readfile(session.path), "\n"):find("an answer", 1, true) ~= nil
			end)
		end)
		local sent = table.concat(vim.fn.readfile(stdin), "\n")
		H.eq(true, sent:find("## Summary\ngenerated summary", 1, true) ~= nil, sent)
		H.eq(true, sent:find("## Step: Lua\nwhy lua", 1, true) ~= nil, sent)
		H.eq(true, sent:find("+NEW", 1, true) ~= nil, sent)
	end)
end)

H.test("the ask context holds 20 new-side lines on each side of the hunk", function()
	local stdin = vim.fn.tempname()
	H.review(function(session)
		H.with_agent({ FAKE_AGENT_OUT = H.tmpfile("an answer"), FAKE_AGENT_STDIN = stdin }, nil, function()
			vim.api.nvim_set_current_win(session.code_win)
			press("]h")
			ask_with(session, "Why?")
			wait(function()
				return vim.fn.filereadable(session.path) == 1
					and table.concat(vim.fn.readfile(session.path), "\n"):find("an answer", 1, true) ~= nil
			end)
		end)
		local sent = table.concat(vim.fn.readfile(stdin), "\n")
		local context = sent:match("## Context %(new side%)\n(.-)\n\n## ")
		local lines = vim.split(context, "\n", { plain = true })
		H.eq({ "row10", "row50" }, { lines[1], lines[#lines] }, context)
		H.eq(41, #lines)
	end, function(repo)
		local rows = {}
		for i = 1, 60 do
			rows[i] = ("row%02d"):format(i)
		end
		repo:write("long.txt", table.concat(rows, "\n") .. "\n")
		repo:commit("long")
		rows[30] = "EDITED"
		repo:write("long.txt", table.concat(rows, "\n") .. "\n")
		repo:commit("edit")
	end, "HEAD")
end)

H.test("R while a run of the same unit is in progress starts no second run", function()
	local count = vim.fn.tempname()
	H.review(function(session)
		H.with_agent({ FAKE_AGENT_OUT = fenced(), FAKE_AGENT_COUNT = count, FAKE_AGENT_SLEEP = "0.3" }, nil, function()
			regenerate(session)
			regenerate(session)
			wait(function()
				return session.walks[1].source == "generated"
			end)
			vim.wait(500)
			H.eq(1, #vim.fn.readfile(count))
			regenerate(session)
			wait(function()
				return #vim.fn.readfile(count) == 2
			end)
		end)
	end)
end)

H.test("a unit that has a cache entry starts no run when entered", function()
	local count = vim.fn.tempname()
	H.with_agent({ FAKE_AGENT_OUT = fenced(), FAKE_AGENT_COUNT = count }, nil, function()
		H.review(function(session)
			wait(function()
				return session.walks[1].source == "generated"
			end)
			require("insight").close()
			require("insight").open("HEAD")
			session = require("insight.view").session
			H.eq("cache", session.walks[1].source)
			vim.wait(300)
			H.eq(1, #vim.fn.readfile(count))
		end, nil, "HEAD")
	end)
end)
