local H = require("tests.helpers")
local git = require("insight.git")

local press, wait = H.press, H.wait

local function has(seen, text)
	for _, message in ipairs(seen) do
		if message:find(text, 1, true) then
			return true
		end
	end
	return false
end

local function walk_json()
	return vim.json.encode({
		insight = 1,
		summary = "sum",
		steps = { { title = "Text", why = "why", hunks = { { at = "nonl.txt:2" } } } },
	})
end

local function regenerate(session)
	vim.api.nvim_set_current_win(session.outline_win)
	press("R")
end

local function desc(buf, lhs)
	return vim.api.nvim_buf_call(buf, function()
		return vim.fn.maparg(lhs, "n", false, true).desc
	end)
end

H.test("a ]h map that a plugin adds late is taken over, and restored on close", function()
	local group = vim.api.nvim_create_augroup("fake_gitsigns", { clear = true })
	vim.api.nvim_create_autocmd("BufReadPost", {
		group = group,
		callback = function(event)
			vim.schedule(function()
				if vim.api.nvim_buf_is_valid(event.buf) then
					vim.keymap.set("n", "]h", function() end, { buffer = event.buf, desc = "gitsigns" })
				end
			end)
		end,
	})
	local ok, err = pcall(H.review, function(session)
		vim.api.nvim_set_current_win(session.code_win)
		for _ = 1, 10 do
			if session.kind ~= "real" then
				press("]h")
			end
		end
		H.eq("real", session.kind)
		vim.wait(50)
		H.eq("gitsigns", desc(session.code_buf, "]h"))
		vim.api.nvim_set_current_win(session.code_win)
		vim.api.nvim_exec_autocmds("CursorMoved", {})
		H.eq("insight", desc(session.code_buf, "]h"))
		local buf = session.code_buf
		require("insight").close()
		H.eq("gitsigns", desc(buf, "]h"))
	end)
	vim.api.nvim_del_augroup_by_id(group)
	assert(ok, err)
end)

H.test("a pane buffer cannot be replaced by :edit, so the pane buffers survive", function()
	H.review(function(session)
		vim.api.nvim_set_current_win(session.context_win)
		pcall(vim.cmd, "edit a.lua")
		H.eq(true, vim.api.nvim_buf_is_valid(session.context_buf))
		vim.api.nvim_set_current_win(session.code_win)
		vim.v.errmsg = ""
		press("]h")
		H.eq("", vim.v.errmsg)
	end)
end)

H.test("<leader>ic on a binary hunk raises no error", function()
	H.review(function(session)
		vim.api.nvim_set_current_win(session.code_win)
		if not session.entries[session.entry_index] or session.entries[session.entry_index].hunk_index == 0 then
			press("]h")
		end
		H.eq(
			true,
			session.walks[1].steps[session.entries[session.entry_index].step_index].hunks[session.entries[session.entry_index].hunk_index].hunk.binary
		)
		vim.v.errmsg = ""
		press(",ic")
		vim.cmd.stopinsert()
		H.eq("", vim.v.errmsg)
		H.eq(true, table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find("aaa.bin", 1, true) ~= nil)
	end, function(repo)
		repo:write("aaa.bin", "a\0b")
		repo:commit("bin")
	end, "HEAD")
end)

H.test("close works when review.md was reloaded after :bdelete", function()
	H.review(function(session)
		vim.api.nvim_set_current_win(session.code_win)
		press("]h")
		press(",ic")
		vim.cmd.stopinsert()
		local buf = session.review_buf
		vim.api.nvim_buf_call(buf, function()
			vim.cmd("write")
		end)
		vim.cmd("bdelete " .. buf)
		vim.cmd("split " .. vim.fn.fnameescape(session.path))
		H.eq(buf, vim.api.nvim_get_current_buf())
		local tabs = #vim.api.nvim_list_tabpages()
		local ok, err = pcall(require("insight").close)
		H.eq(true, ok, tostring(err))
		H.eq(tabs - 1, #vim.api.nvim_list_tabpages())
	end)
end)

H.test("the cursor in the second of two hunks with the same key selects that hunk", function()
	local function dup(lines_at)
		local lines = {}
		for i = 1, 25 do
			lines[#lines + 1] = "x" .. i
		end
		for _, at in ipairs(lines_at) do
			table.insert(lines, at, "end")
		end
		return table.concat(lines, "\n") .. "\n"
	end
	H.review(function(session)
		vim.api.nvim_set_current_win(session.code_win)
		local function dup_hunk(position)
			local entry = session.walks[position.unit_index].steps[position.step_index].hunks[position.hunk_index]
			return entry and entry.hunk.file == "dup.lua"
		end
		for _ = 1, 20 do
			if not dup_hunk(session.entries[session.entry_index]) then
				press("]h")
			end
		end
		local first = session.entry_index
		local next_position = session.entries[first + 1]
		local next_hunk =
			session.walks[next_position.unit_index].steps[next_position.step_index].hunks[next_position.hunk_index].hunk
		H.eq(
			session.walks[1].steps[session.entries[first].step_index].hunks[session.entries[first].hunk_index].hunk.key,
			next_hunk.key
		)
		vim.api.nvim_win_set_cursor(session.code_win, { next_hunk.new_start, 0 })
		vim.api.nvim_exec_autocmds("CursorMoved", {})
		H.eq(first + 1, session.entry_index)
	end, function(repo)
		repo:write("dup.lua", dup({}))
		repo:commit("dup base")
		repo:write("dup.lua", dup({ 5, 22 }))
		repo:commit("dup")
	end, "HEAD")
end)

H.test("the squashed review diffs merge-base..head, not the main changes merged in", function()
	local repo = H.repo()
	repo:write("f.txt", "f0\n")
	repo:write("main.txt", "m1\n")
	repo:commit("A")
	repo:git("checkout", "-q", "-b", "feat")
	repo:write("f.txt", "f1\n")
	repo:commit("F1")
	repo:git("checkout", "-q", "main")
	repo:write("main.txt", "m2 FROM MAIN\n")
	repo:commit("B")
	repo:git("checkout", "-q", "feat")
	repo:git("merge", "-q", "--no-edit", "main")
	repo:write("f.txt", "f2\n")
	repo:commit("F2")
	vim.fn.chdir(repo.dir)
	require("insight").open("main..feat")
	local session = require("insight.view").session
	local ok, err = pcall(function()
		vim.api.nvim_set_current_win(session.outline_win)
		press("s")
		H.eq(true, session.squash)
		local files = {}
		for _, entry in ipairs(session.units[1].hunks) do
			files[#files + 1] = entry.file
		end
		H.eq({ "f.txt" }, files)
	end)
	require("insight").close()
	assert(ok, err)
end)

H.test("a change of review.md on disk is reloaded before a question is added", function()
	local review = require("insight.review")
	local path = vim.fn.tempname() .. "/review.md"
	vim.fn.mkdir(vim.fs.dirname(path), "p")
	vim.fn.writefile({ "# Review", "" }, path)
	vim.cmd("edit " .. vim.fn.fnameescape(path))
	vim.fn.writefile({ "# Review", "", "agent wrote this" }, path)
	local sec = { file = "a.lua", l1 = 1, l2 = 1, key = "abc123" }
	review.add_question(path, "# Review", sec, "abc1234", "why?")
	local text = table.concat(vim.fn.readfile(path), "\n")
	vim.cmd("bwipeout!")
	H.eq(true, text:find("agent wrote this", 1, true) ~= nil, text)
	H.eq(true, text:find("why?", 1, true) ~= nil, text)
end)

H.test("linked worktrees on a detached HEAD get different review dirs", function()
	local repo = H.fixture()
	local dirs = {}
	for i, rev in ipairs({ "main", "feat" }) do
		local wt = vim.fn.tempname()
		repo:git("worktree", "add", "-q", "--detach", wt, rev)
		vim.fn.writefile({ "x" }, wt .. "/untracked" .. i)
		local target = assert(git.resolve("", wt))
		dirs[i] = require("insight.review").dir(wt, target.slug)
	end
	H.eq(true, dirs[1] ~= dirs[2])
end)

H.test("a changed submodule does not make a Working tree review", function()
	local sub = H.repo()
	sub:write("s.txt", "s\n")
	sub:commit("sub")
	local repo = H.fixture()
	repo:git("checkout", "-q", "main")
	repo:git("-c", "protocol.file.allow=always", "submodule", "add", "-q", sub.dir, "subm")
	repo:commit("add submodule")
	repo:git("push", "-q", "origin", "main")
	repo:git("checkout", "-q", "-b", "work")
	repo:write("w.txt", "w\n")
	repo:commit("work")
	repo:write("subm/s.txt", "changed\n")
	local target = assert(git.resolve("", repo.dir))
	H.eq(false, target.title == "Working tree")
end)

H.test("a pure rename of a path that holds ' b/' keeps the new name", function()
	local repo = H.repo()
	repo:write("x b/y.txt", "one\ntwo\n")
	repo:commit("c1")
	repo:git("mv", "x b/y.txt", "z.txt")
	local sha = repo:commit("c2")
	local unit = assert(git.resolve(sha, repo.dir)).units[1]
	local files = vim.tbl_map(function(entry)
		return entry.file
	end, git.hunks(unit, repo.dir))
	H.eq({ "z.txt" }, files)
end)

H.test("a squashed unit ignores the note of its last commit and is generated", function()
	local repo = H.fixture()
	local note = vim.json.decode(walk_json())
	note.base, note.head = repo.c2, repo.c3
	repo:git("notes", "--ref=insight", "add", "-f", "-m", vim.json.encode(note), repo.c3)
	local walk = require("insight.walkthrough").load({ base = repo.c1, head = repo.c3, squashed = true }, repo.dir)
	H.eq("files", walk.source)
end)

local function generate_with(env)
	local source, seen
	H.review(function(session)
		H.with_agent(env, nil, function()
			seen = H.notices(function(notices_seen)
				regenerate(session)
				wait(function()
					return session.walks[1].source == "generated" or has(notices_seen, "no walkthrough JSON")
				end)
			end)
			source = session.walks[1].source
		end)
	end)
	return source, seen
end

H.test("kiro-shaped output (banner, chatter with braces, colour codes) gives a walkthrough", function()
	local source = generate_with({ FAKE_AGENT_STYLE = "kiro", FAKE_AGENT_OUT = H.tmpfile(walk_json()) })
	H.eq("generated", source)
end)

H.test("pretty JSON with a colour reset after every line gives a walkthrough", function()
	local lines =
		{ "{", '"insight": 1,', '"steps": [{ "title": "T", "why": "w", "hunks": [{ "at": "nonl.txt:2" }] }]', "}" }
	local path = H.tmpfile(table.concat(lines, "\27[0m\n") .. "\27[0m")
	H.eq("generated", (generate_with({ FAKE_AGENT_OUT = path })))
end)

H.test("prose with braces after the JSON does not hide the walkthrough", function()
	local source = generate_with({
		FAKE_AGENT_OUT = H.tmpfile(walk_json()),
		FAKE_AGENT_TAIL = "Note: `at` uses the {path}:{line} form.",
	})
	H.eq("generated", source)
end)

H.test("plain claude -p style output (JSON only) still works", function()
	H.eq("generated", (generate_with({ FAKE_AGENT_OUT = H.tmpfile(walk_json()) })))
end)

H.test("colour codes in an answer do not reach review.md", function()
	H.review(function(session)
		H.with_agent({ FAKE_AGENT_STYLE = "kiro", FAKE_AGENT_OUT = H.tmpfile("The line is new.") }, nil, function()
			vim.api.nvim_set_current_win(session.code_win)
			press("]h")
			local real = vim.ui.input
			vim.ui.input = function(_, callback)
				callback("Why?")
			end
			press(",ia")
			vim.ui.input = real
			wait(function()
				return vim.fn.filereadable(session.path) == 1
					and table.concat(vim.fn.readfile(session.path), "\n"):find("The line is new.", 1, true) ~= nil
			end)
			H.eq(nil, table.concat(vim.fn.readfile(session.path), "\n"):find("\27", 1, true))
		end)
	end)
end)

H.test("close stops a running agent", function()
	local pidfile = vim.fn.tempname()
	H.review(function(session)
		H.with_agent(
			{ FAKE_AGENT_OUT = H.tmpfile(walk_json()), FAKE_AGENT_SLEEP = "30", FAKE_AGENT_PID = pidfile },
			nil,
			function()
				regenerate(session)
				wait(function()
					return vim.fn.filereadable(pidfile) == 1 and #vim.fn.readfile(pidfile) > 0
				end)
				local pid = tonumber(vim.fn.readfile(pidfile)[1])
				require("insight").close()
				wait(function()
					return vim.uv.kill(pid, 0) ~= 0
				end, "agent still running after close")
			end
		)
	end)
end)

H.test("the agent runs in the review root, also after :cd", function()
	local pwdfile = vim.fn.tempname()
	H.review(function(session, repo)
		H.with_agent({ FAKE_AGENT_OUT = H.tmpfile(walk_json()), FAKE_AGENT_PWD = pwdfile }, nil, function()
			vim.fn.chdir(vim.fs.dirname(repo.dir))
			regenerate(session)
			wait(function()
				return session.walks[1].source == "generated"
			end)
			H.eq(vim.uv.fs_realpath(repo.dir), vim.uv.fs_realpath(vim.fn.readfile(pwdfile)[1]))
			vim.fn.chdir(repo.dir)
		end)
	end)
end)

H.test("rediff keeps the second of two same-key hunks", function()
	local function dup(ats)
		local lines = {}
		for i = 1, 25 do
			lines[#lines + 1] = "x" .. i
		end
		for _, at in ipairs(ats) do
			table.insert(lines, at, "end")
		end
		return table.concat(lines, "\n") .. "\n"
	end
	H.review(function(session)
		vim.api.nvim_set_current_win(session.code_win)
		local target_index
		for candidate_index, position in ipairs(session.entries) do
			if position.hunk and position.hunk.file == "dup.lua" then
				target_index = candidate_index
			end
		end

		for _ = 1, 30 do
			if session.entry_index ~= target_index then
				H.press("]h")
			end
		end
		H.eq(target_index, session.entry_index, "reached")
		local before = session.entries[session.entry_index].hunk
		vim.cmd("edit " .. session.root .. "/other.txt")
		vim.api.nvim_buf_set_lines(0, 0, -1, false, { "o2" })
		vim.cmd("silent write")
		H.eq(before.new_start, session.entries[session.entry_index].hunk.new_start, "cursor hunk after rediff")
	end, function(repo)
		repo:write("dup.lua", dup({}))
		repo:write("other.txt", "o\n")
		repo:commit("base")
		repo:write("dup.lua", dup({ 5, 22 }))
	end)
end)
