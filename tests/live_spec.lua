local H = require("tests.helpers")
local insight = require("insight")
local render = require("insight.render")

local press = H.press
local context_text = H.context_text
local outline = H.outline_text
local key_of = H.key_of
local mark_texts = H.mark_texts
local cache_files = H.cache_files

local function mark_row(buf, text)
	for _, extmark in ipairs(vim.api.nvim_buf_get_extmarks(buf, render.ns, 0, -1, { details = true })) do
		for _, chunk in ipairs(extmark[4].virt_text or {}) do
			if chunk[1]:find(text, 1, true) then
				return extmark[2]
			end
		end
	end
end

local function step_files(session)
	local out = {}
	for _, step in ipairs(session.walks[1].steps) do
		out[#out + 1] = step.title
			.. ":"
			.. table.concat(
				vim.tbl_map(function(entry)
					return entry.hunk.file .. entry.hunk.new_start
				end, step.hunks),
				","
			)
	end
	return out
end

local function edit_a_lua_at_lines_2_and_7(repo)
	repo:write("a.lua", "l1\nL2\nNEW\nl3\nl4\nl5\nL7\nL8\n")
end

local function write_file_and_run_checktime(repo, text)
	repo:write("a.lua", text)
	vim.cmd.checktime()
end

local function review_first_uncommitted_hunk(body)
	H.review(function(session, repo)
		vim.api.nvim_set_current_win(session.code_win)
		press("]h")
		body(session, repo)
	end, edit_a_lua_at_lines_2_and_7)
end

H.test("an edit on disk with :checktime keeps an unchanged hunk reviewed and shifts its lines", function()
	review_first_uncommitted_hunk(function(session, repo)
		local key = key_of(session)
		local first = session.walks[1].steps[2].hunks[1].hunk
		press(",ir")
		H.eq(true, session.reviewed[key])
		write_file_and_run_checktime(repo, "top\nl1\nL2\nNEW\nl3\nl4\nl5\nL7\nL8\n")
		H.eq(true, session.reviewed[key])
		H.eq(true, outline(session):find("reviewed 1/", 1, true) ~= nil, outline(session))
		H.eq(true, outline(session):find("STALE", 1, true) ~= nil, "the new top line is a new hunk")
		H.eq(true, session.walks[1].steps[2].hunks[1].hunk == first)
		H.eq(true, first.new_start > 2)
		H.eq(true, mark_texts(session.code_buf):find("✓", 1, true) ~= nil, mark_texts(session.code_buf))
	end)
end)

H.test("a changed hunk goes to Other changes and the outline shows STALE", function()
	review_first_uncommitted_hunk(function(session, repo)
		write_file_and_run_checktime(repo, "l1\nL2\nNEW\nl3\nl4\nl5\nL7\nLAST\n")
		local steps = step_files(session)
		H.eq(true, steps[#steps]:find("^Other changes:") ~= nil, vim.inspect(steps))
		H.eq(true, steps[#steps]:find("a.lua7", 1, true) ~= nil, vim.inspect(steps))
		H.eq(true, outline(session):find("STALE: edited during review", 1, true) ~= nil, outline(session))
	end)
end)

H.test("a write inside the review re-diffs the file", function()
	review_first_uncommitted_hunk(function(session)
		vim.api.nvim_set_current_win(session.code_win)
		vim.api.nvim_buf_set_lines(session.code_buf, 0, 0, false, { "top" })
		vim.cmd.write()
		local steps = step_files(session)
		H.eq(true, steps[#steps]:find("^Other changes:a.lua1") ~= nil, vim.inspect(steps))
	end)
end)

H.test("a comment stays attached by key after the lines shift", function()
	review_first_uncommitted_hunk(function(session, repo)
		local key = key_of(session)
		local hunk = session.walks[1].steps[2].hunks[1].hunk
		local before = hunk.new_start
		press(",ic")
		vim.cmd.stopinsert()
		local buf = vim.api.nvim_get_current_buf()
		vim.api.nvim_buf_set_lines(buf, -1, -1, false, { "Shifted comment." })
		vim.cmd.write()
		vim.api.nvim_set_current_win(session.code_win)
		write_file_and_run_checktime(repo, "top1\ntop2\nl1\nL2\nNEW\nl3\nl4\nl5\nL7\nL8\n")
		H.eq(key, key_of(session))
		H.eq(true, context_text(session):find("Shifted comment.", 1, true) ~= nil, context_text(session))
		H.eq(before + 2, hunk.new_start)
		H.eq(hunk.new_start - 1, mark_row(session.code_buf, " C1"), mark_texts(session.code_buf))
	end)
end)

H.test("a comment on a hunk that changed is listed under Outdated", function()
	review_first_uncommitted_hunk(function(session, repo)
		press(",ic")
		vim.cmd.stopinsert()
		vim.cmd.write()
		vim.api.nvim_set_current_win(session.code_win)
		write_file_and_run_checktime(repo, "l1\nL2 changed\nNEW\nl3\nl4\nl5\nL7\nL8\n")
		vim.api.nvim_set_current_win(session.outline_win)
		vim.api.nvim_win_set_cursor(session.outline_win, { 4, 0 })
		press("<CR>")
		H.eq(true, context_text(session):find("### Outdated", 1, true) ~= nil, context_text(session))
	end)
end)

local function count_marks(buf)
	return #vim.api.nvim_buf_get_extmarks(buf, render.ns, 0, -1, {})
end

H.test("a re-diff while the cursor is on the Overview clears the old marks", function()
	review_first_uncommitted_hunk(function(session, repo)
		press("[[")
		H.eq(0, session.entries[session.entry_index].hunk_index)
		H.eq(true, count_marks(session.code_buf) > 0)
		write_file_and_run_checktime(repo, "l1\nl2\nNEW\nl3\nl4\nl5\nl7\nL8\n")
		H.eq(0, #session.units[1].hunks)
		H.eq(0, count_marks(session.code_buf))
	end)
end)

H.test("a re-diff that removes the cursor hunk clears its marks", function()
	review_first_uncommitted_hunk(function(session, repo)
		press("]h")
		H.eq(true, count_marks(session.code_buf) > 0)
		write_file_and_run_checktime(repo, "l1\nl2\nNEW\nl3\nl4\nl5\nl7\nL8\n")
		H.eq(0, #session.units[1].hunks)
		H.eq(0, session.entries[session.entry_index].hunk_index)
		H.eq(0, count_marks(session.code_buf))
	end)
end)

H.test("after a step is dropped the cursor goes to the step that still holds hunks", function()
	local function setup(repo)
		edit_a_lua_at_lines_2_and_7(repo)
		repo:write("b.lua", "b1\n")
		repo:git(
			"notes",
			"--ref",
			"insight-worktree",
			"add",
			"-f",
			"-m",
			vim.json.encode({
				insight = 1,
				base = repo:git("rev-parse", "HEAD"),
				head = require("insight.git").WORKTREE,
				summary = "sum",
				steps = {
					{ title = "S1", why = "w", hunks = { { at = "a.lua:2" } } },
					{ title = "S2", why = "w", hunks = { { at = "a.lua:7" }, { at = "b.lua:1" } } },
				},
			}),
			"HEAD"
		)
	end
	H.review(function(session, repo)
		vim.api.nvim_set_current_win(session.code_win)
		press("]h")
		press("]h")
		H.eq("S2", session.walks[1].steps[session.entries[session.entry_index].step_index].title)
		write_file_and_run_checktime(repo, "l1\nX2\nNEW\nl3\nl4\nl5\nX7\nL8\n")
		local position = session.entries[session.entry_index]
		H.eq("S2", session.walks[1].steps[position.step_index].title)
		H.eq(2, position.step_index)
		H.eq("b.lua", session.walks[1].steps[position.step_index].hunks[1].hunk.file)
	end, setup)
end)

H.test("a write in a commit review leaves its units and hunks alone", function()
	H.review(function(session, repo)
		local hunks, hash = session.units[1].hunks, session.units[1].diff_hash
		local first = hunks[1]
		write_file_and_run_checktime(repo, "top\nl1\nl2\n")
		H.eq(true, session.units[1].hunks == hunks and hunks[1] == first)
		H.eq(hash, session.units[1].diff_hash)
	end, nil, "HEAD")
end)

H.test("a walkthrough generated for the old diff is cached under the old diff hash", function()
	review_first_uncommitted_hunk(function(session, repo)
		local old = session.units[1].diff_hash
		local out = H.tmpfile("```json\n" .. vim.json.encode({ insight = 1, summary = "s", steps = {} }) .. "\n```")
		H.with_agent({ FAKE_AGENT_OUT = out, FAKE_AGENT_SLEEP = "1" }, nil, function()
			vim.api.nvim_set_current_win(session.outline_win)
			press("R")
			write_file_and_run_checktime(repo, "top\nl1\nL2\nNEW\nl3\nl4\nl5\nL7\nL8\n")
			H.eq(true, session.units[1].diff_hash ~= old)
			H.eq(
				true,
				vim.wait(5000, function()
					return #cache_files(repo) > 0
				end, 20)
			)
			H.eq(1, #cache_files(repo))
			H.eq(true, cache_files(repo)[1]:find(old, 1, true) ~= nil, cache_files(repo)[1])
		end)
	end)
end)

insight.close()
