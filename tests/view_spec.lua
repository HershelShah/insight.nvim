local H = require("tests.helpers")
local insight = require("insight")
local view = require("insight.view")
local render = require("insight.render")

local press = H.press
local context_text = H.context_text
local outline_text = H.outline_text

local review = H.review

local function code(session)
	local buf = vim.api.nvim_win_get_buf(session.code_win)
	return vim.fs.basename(vim.api.nvim_buf_get_name(buf)), vim.api.nvim_win_get_cursor(session.code_win)[1]
end

local function in_code(session)
	vim.api.nvim_set_current_win(session.code_win)
end

H.test("opens a tab with the outline, code window and context pane on the Overview", function()
	review(function(session)
		H.eq(2, #vim.api.nvim_list_tabpages())
		H.eq(session.tab, vim.api.nvim_get_current_tabpage())
		H.eq(3, #vim.api.nvim_tabpage_list_wins(session.tab))
		H.eq(34, vim.api.nvim_win_get_width(session.outline_win))
		H.eq("markdown", vim.bo[session.context_buf].filetype)
		H.eq(true, vim.startswith(context_text(session), "## Overview"))
		H.eq(true, context_text(session):find("c2 main change", 1, true) ~= nil)
		H.eq(true, outline_text(session):find("reviewed 0/6", 1, true) ~= nil)
	end)
end)

H.test("]h and [h move through hunks across files and units", function()
	review(function(session)
		in_code(session)
		local seen = {}
		for _ = 1, 6 do
			press("]h")
			seen[#seen + 1] = { code(session) }
		end
		H.eq({ "a.lua", 3 }, seen[1])
		H.eq({ "a.lua", 7 }, seen[2])
		H.eq({ "new.txt", 2 }, seen[3])
		H.eq({ "nonl.txt", 2 }, seen[4])
		H.eq({ "a.lua", 8 }, seen[5])
		H.eq({ "gone.txt", 1 }, seen[6])
		press("]h")
		H.eq({ "gone.txt", 1 }, { code(session) }, "stays on the last hunk")
		press("[h")
		H.eq({ "a.lua", 8 }, { code(session) })
		H.eq(true, context_text(session):find("(commit " .. session.units[2].head:sub(1, 7), 1, true) ~= nil)
	end)
end)

H.test("]] and [[ move through steps, Overviews included", function()
	review(function(session)
		in_code(session)
		press("]]")
		H.eq({ "a.lua", 3 }, { code(session) })
		H.eq(true, vim.startswith(context_text(session), "## Step 1/3 a.lua"))
		press("]]")
		H.eq({ "new.txt", 2 }, { code(session) })
		press("]]")
		press("]]")
		H.eq(true, vim.startswith(context_text(session), "## Overview"))
		H.eq(2, session.entries[session.entry_index].unit_index)
		press("[[")
		H.eq({ "nonl.txt", 2 }, { code(session) })
		press("[[")
		press("[[")
		press("[[")
		H.eq({ "a.lua", 3 }, { code(session) })
		press("[[")
		H.eq(true, vim.startswith(context_text(session), "## Overview"))
	end)
end)

H.test("the code window shows the file at the hunk and the winbar names the position", function()
	review(function(session)
		in_code(session)
		press("]h")
		local bar = vim.wo[session.code_win].winbar
		H.eq(true, bar:find("a.lua · c1/2 · step 1/3 · hunk 1/6", 1, true) ~= nil, bar)
		H.eq(true, bar:find(session.units[1].head:sub(1, 7) .. ", read-only", 1, true) ~= nil, bar)
		H.eq(true, #vim.api.nvim_buf_get_extmarks(session.code_buf, render.ns, 0, -1, {}) > 0)
	end)
end)

H.test("outline <CR> jumps to a step row", function()
	review(function(session)
		vim.api.nvim_set_current_win(session.outline_win)
		for row, text in ipairs(vim.api.nvim_buf_get_lines(session.outline_buf, 0, -1, false)) do
			if text:find("new.txt", 1, true) and session.rows[row] then
				vim.api.nvim_win_set_cursor(session.outline_win, { row, 0 })
			end
		end
		press("<CR>")
		H.eq({ "new.txt", 2 }, { code(session) })
		H.eq(true, vim.startswith(context_text(session), "## Step 2/3 new.txt"))
	end)
end)

H.test("x and <leader>ir mark hunks reviewed", function()
	review(function(session)
		in_code(session)
		press("]h")
		vim.api.nvim_set_current_win(session.outline_win)
		press("x")
		H.eq(true, outline_text(session):find("reviewed 1/6", 1, true) ~= nil)
		H.eq(true, outline_text(session):find("✓", 1, true) ~= nil)
		in_code(session)
		press(",ir")
		H.eq({ "a.lua", 7 }, { code(session) })
		H.eq(true, outline_text(session):find("reviewed 0/6", 1, true) ~= nil)
	end)
end)

H.test("the context pane follows the cursor hunk", function()
	review(function(session)
		in_code(session)
		press("]h")
		H.eq(1, session.entries[session.entry_index].hunk_index)
		vim.api.nvim_win_set_cursor(session.code_win, { 7, 0 })
		vim.api.nvim_exec_autocmds("CursorMoved", {})
		H.eq(2, session.entries[session.entry_index].hunk_index)
		H.eq({ "a.lua", 7 }, { code(session) })
	end)
end)

H.test("s squashes the review into one unit and back, keeping the hunk", function()
	review(function(session)
		in_code(session)
		press("]h")
		press("]h")
		local key = session.walks[1].steps[2].hunks[2].hunk.key
		vim.api.nvim_set_current_win(session.outline_win)
		press("s")
		H.eq(1, #session.units)
		H.eq(
			key,
			session.walks[1].steps[session.entries[session.entry_index].step_index].hunks[session.entries[session.entry_index].hunk_index].hunk.key
		)
		H.eq(false, outline_text(session):find("▾", 1, true) ~= nil, "the unit level is hidden")
		local why = session.walks[1].steps[1].why
		H.eq(true, why:find("c2 main change", 1, true) and why:find("c3 small edit", 1, true) ~= nil, why)
		press("s")
		H.eq(2, #session.units)
		H.eq(
			key,
			session.walks[1].steps[session.entries[session.entry_index].step_index].hunks[session.entries[session.entry_index].hunk_index].hunk.key
		)
	end)
end)

H.test("a note gives related links, <CR> opens one and <C-o> returns; unmatched anchors show STALE", function()
	review(function(session)
		in_code(session)
		for _ = 1, 5 do
			press("]h")
		end
		H.eq(true, context_text(session):find("→ a.lua:3  caller", 1, true) ~= nil, context_text(session))
		H.eq(true, outline_text(session):find("STALE: 1 anchor unmatched", 1, true) ~= nil)
		H.eq(true, context_text(session):find("**Hunk:** edited", 1, true) ~= nil)
		vim.api.nvim_set_current_win(session.context_win)
		for row, text in ipairs(vim.api.nvim_buf_get_lines(session.context_buf, 0, -1, false)) do
			if vim.startswith(text, "→ ") then
				vim.api.nvim_win_set_cursor(session.context_win, { row, 0 })
			end
		end
		press("<CR>")
		H.eq(session.code_win, vim.api.nvim_get_current_win())
		H.eq({ "a.lua", 3 }, { code(session) })
		press("<C-o>")
		H.eq({ "a.lua", 8 }, { code(session) })
	end, function(repo)
		local raw = {
			insight = 1,
			base = repo.c2,
			head = repo.c3,
			summary = "sum",
			steps = {
				{
					title = "Edit",
					why = "why edit",
					hunks = { { at = "a.lua:8", note = "edited" }, { at = "zzz.lua:1" } },
					related = { { at = "a.lua:3", note = "caller" } },
				},
			},
		}
		local file = vim.fn.tempname()
		vim.fn.writefile({ vim.json.encode(raw) }, file)
		repo:git("notes", "--ref", "insight", "add", "-f", "-F", file, repo.c3)
	end)
end)

H.test("buffer-local maps are replaced in the review and restored after leaving and after close", function()
	local called = {}
	local before, global
	local buf
	review(function(session, repo)
		in_code(session)
		for _ = 1, 5 do
			press("]h")
		end
		H.eq("a.lua", (code(session)))
		H.eq(
			"insight",
			vim.api.nvim_buf_call(buf, function()
				return vim.fn.maparg("]h", "n", false, true).desc
			end)
		)
		press("]h")
		H.eq(
			before,
			vim.api.nvim_buf_call(buf, function()
				return vim.fn.maparg("]h", "n", false, true)
			end)
		)
		press("[h")
		H.eq(
			"insight",
			vim.api.nvim_buf_call(buf, function()
				return vim.fn.maparg("]h", "n", false, true).desc
			end)
		)
	end, function(repo)
		vim.fn.chdir(repo.dir)
		vim.cmd.edit(repo.dir .. "/a.lua")
		buf = vim.api.nvim_get_current_buf()
		vim.keymap.set("n", "]h", ":echo 'orig'<CR>", { buffer = buf })
		vim.keymap.set("n", "[h", function()
			called[#called + 1] = "[h"
		end, { buffer = buf })
		before = vim.api.nvim_buf_call(buf, function()
			return vim.fn.maparg("]h", "n", false, true)
		end)
		vim.keymap.set("n", "]]", ":echo 'global'<CR>")
		global = vim.fn.maparg("]]", "n", false, true)
		vim.cmd.enew()
	end)
	H.eq(
		before,
		vim.api.nvim_buf_call(buf, function()
			return vim.fn.maparg("]h", "n", false, true)
		end)
	)
	vim.api.nvim_set_current_buf(buf)
	press("[h")
	H.eq({ "[h" }, called, "the Lua callback map works again")
	H.eq(global, vim.fn.maparg("]]", "n", false, true))
	vim.api.nvim_buf_call(buf, function()
		H.eq(global, vim.fn.maparg("]]", "n", false, true))
	end)
	vim.keymap.del("n", "]]")
end)

H.test("q closes the tab, clears the marks and removes the maps", function()
	local buf
	review(function(session)
		in_code(session)
		for _ = 1, 5 do
			press("]h")
		end
		buf = session.code_buf
		H.eq(true, #vim.api.nvim_buf_get_extmarks(buf, render.ns, 0, -1, {}) > 0)
		vim.api.nvim_set_current_win(session.outline_win)
		press("q")
		H.eq(1, #vim.api.nvim_list_tabpages())
		H.eq(nil, view.session)
		H.eq(0, #vim.api.nvim_buf_get_extmarks(buf, render.ns, 0, -1, {}))
		vim.api.nvim_buf_call(buf, function()
			H.eq("", vim.fn.maparg("]h", "n"))
		end)
	end)
end)

H.test("a second :Insight replaces the first review", function()
	review(function(session)
		insight.open("")
		H.eq(2, #vim.api.nvim_list_tabpages())
		H.eq(true, view.session ~= session)
	end)
end)

H.test(":Insight with a revision opens one unit and hides the unit level", function()
	local repo = H.fixture()
	vim.fn.chdir(repo.dir)
	vim.cmd("runtime plugin/insight.lua")
	vim.cmd("Insight " .. repo.c3)
	local session = view.session
	H.eq(1, #session.units)
	H.eq(false, outline_text(session):find("▾", 1, true) ~= nil)
	H.eq(true, outline_text(session):find("2 a.lua", 1, true) == nil)
	insight.close()
end)

local function map_desc(buf)
	return vim.api.nvim_buf_call(buf, function()
		return vim.fn.maparg("]h", "n", false, true).desc
	end)
end

H.test("maps are restored when the real buffer stays visible in another tab", function()
	local buf
	review(function(session)
		in_code(session)
		for _ = 1, 5 do
			press("]h")
		end
		H.eq("insight", map_desc(buf))
		press("]h")
		H.eq(nil, map_desc(buf))
	end, function(repo)
		vim.fn.chdir(repo.dir)
		vim.cmd.edit(repo.dir .. "/a.lua")
		buf = vim.api.nvim_get_current_buf()
	end)
end)

H.test("open and close leave no extra listed buffers", function()
	local function listed()
		return #vim.tbl_filter(function(buf)
			return vim.bo[buf].buflisted
		end, vim.api.nvim_list_bufs())
	end
	local before = listed()
	review(function() end)
	H.eq(before, listed())
end)

H.test("closing the code, outline or context window ends the session", function()
	for _, which in ipairs({ "code_win", "outline_win", "context_win" }) do
		review(function(session)
			in_code(session)
			press("]h")
			vim.api.nvim_win_close(session[which], true)
			vim.wait(100, function()
				return view.session == nil
			end)
			H.eq(nil, view.session, which)
			H.eq(1, #vim.api.nvim_list_tabpages(), which)
		end)
	end
end)

H.test("a tabclose followed by :Insight in the same tick keeps the new review", function()
	review(function(session)
		vim.cmd.tabclose()
		insight.open("")
		local new = view.session
		vim.wait(100, function()
			return view.session ~= new
		end)
		H.eq(new, view.session)
		H.eq(2, #vim.api.nvim_list_tabpages())
	end)
end)

H.test("a scratch buffer unloaded by :bdelete is rebuilt with its lines", function()
	review(function(session)
		in_code(session)
		press("]h")
		local old = session.code_buf
		H.eq(true, vim.startswith(vim.api.nvim_buf_get_name(old), "insight://"))
		press("]h")
		press("]h")
		vim.cmd.bdelete({ args = { tostring(old) }, bang = true })
		press("[h")
		press("[h")
		H.eq(8, vim.api.nvim_buf_line_count(session.code_buf))
	end)
end)

H.test("after close no buffer visited by the review keeps marks or maps", function()
	local bufs = {}
	review(function(session)
		in_code(session)
		for _ = 1, 6 do
			press("]h")
			bufs[session.code_buf] = true
		end
	end)
	H.eq(true, next(bufs) ~= nil)
	for buf in pairs(bufs) do
		if vim.api.nvim_buf_is_valid(buf) then
			H.eq(0, #vim.api.nvim_buf_get_extmarks(buf, render.ns, 0, -1, {}))
			H.eq(nil, map_desc(buf))
		end
	end
end)

H.test("close when the review tab is the only tab leaves no review window", function()
	local repo = H.fixture()
	vim.fn.chdir(repo.dir)
	insight.open("")
	local session = view.session
	vim.cmd.tabonly()
	insight.close()
	H.eq(1, #vim.api.nvim_list_tabpages())
	H.eq(1, #vim.api.nvim_tabpage_list_wins(0))
	for _, win in ipairs({ session.outline_win, session.context_win }) do
		H.eq(false, vim.api.nvim_win_is_valid(win))
	end
	H.eq("", vim.wo[0].winbar)
end)

H.test("a submodule bump gives no hunk and ]h does not raise", function()
	local repo = H.repo()
	repo:write("a.txt", "one\n")
	repo:git("add", "-A")
	repo:git("update-index", "--add", "--cacheinfo", "160000," .. ("1"):rep(40) .. ",sm")
	repo:git("commit", "-q", "-m", "c1")
	repo:write("a.txt", "one\ntwo\n")
	repo:git("add", "-A")
	repo:git("update-index", "--add", "--cacheinfo", "160000," .. ("2"):rep(40) .. ",sm")
	local sha = repo:git("commit", "-q", "-m", "c2 bump") and repo:git("rev-parse", "HEAD")
	vim.fn.chdir(repo.dir)
	vim.v.errmsg = ""
	insight.open(sha)
	local session = view.session
	in_code(session)
	for _ = 1, 3 do
		press("]h")
	end
	H.eq("a.txt", (code(session)))
	H.eq("", vim.v.errmsg)
	for _, hunk in ipairs(session.units[1].hunks) do
		H.eq("a.txt", hunk.file)
	end
	insight.close()
end)

H.test("the winbar step number equals the context pane step number", function()
	review(function(session)
		in_code(session)
		press("]h")
		local bar = vim.wo[session.code_win].winbar
		local step_number, total = context_text(session):match("## Step (%d+)/(%d+)")
		H.eq(true, bar:find(("step %s/%s"):format(step_number, total), 1, true) ~= nil, bar)
	end)
end)

H.test("the context pane and the outline cursor follow the cursor hunk", function()
	review(function(session)
		in_code(session)
		press("]h")
		local row1 = vim.api.nvim_win_get_cursor(session.outline_win)[1]
		vim.api.nvim_win_set_cursor(session.code_win, { 7, 0 })
		vim.api.nvim_exec_autocmds("CursorMoved", {})
		local row2 = vim.api.nvim_win_get_cursor(session.outline_win)[1]
		H.eq(true, row2 > row1, "outline cursor moves to the second hunk row")
		local step_number, total = context_text(session):match("## Step (%d+)/(%d+)")
		local want = session.entries[session.entry_index].step_index - 1
		H.eq({ tostring(want), tostring(#session.walks[1].steps - 1) }, { step_number, total })
	end)
end)

H.test("the winbar of a deleted file shows the base sha of its scratch buffer", function()
	review(function(session)
		in_code(session)
		for _ = 1, 8 do
			press("]h")
			if session.deleted then
				break
			end
		end
		H.eq(true, session.deleted)
		local name = vim.api.nvim_buf_get_name(session.code_buf)
		local sha = name:match("insight://(%x+)/")
		H.eq(
			true,
			vim.wo[session.code_win].winbar:find(sha .. ", read-only", 1, true) ~= nil,
			vim.wo[session.code_win].winbar
		)
	end)
end)

H.test("after close no insight:// buffer remains", function()
	review(function(session)
		in_code(session)
		for _ = 1, 8 do
			press("]h")
		end
	end)
	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		H.eq(false, vim.startswith(vim.api.nvim_buf_get_name(buf), "insight://"), vim.api.nvim_buf_get_name(buf))
	end
end)

H.test("a binary file has an outline row and no render", function()
	review(function(session)
		in_code(session)
		for _ = 1, 20 do
			press("]h")
		end
		H.eq(true, outline_text(session):find("img.bin", 1, true) ~= nil, outline_text(session))
		local position = session.entries[session.entry_index]
		H.eq(true, session.walks[position.unit_index].steps[position.step_index].hunks[position.hunk_index].hunk.binary)
		H.eq(0, #vim.api.nvim_buf_get_extmarks(session.code_buf, render.ns, 0, -1, {}))
	end, function(repo)
		repo:write("img.bin", "a\0b")
		repo:commit("bin")
	end)
end)

H.test("on a binary hunk <leader>ic quotes nothing and the winbar has no kind", function()
	review(function(session)
		in_code(session)
		for _ = 1, 20 do
			press("]h")
		end
		local position = session.entries[session.entry_index]
		H.eq(true, session.walks[position.unit_index].steps[position.step_index].hunks[position.hunk_index].hunk.binary)
		H.eq(false, vim.wo[session.code_win].winbar:find("[", 1, true) ~= nil, vim.wo[session.code_win].winbar)
		press(",ic")
		vim.cmd.stopinsert()
		vim.cmd.write()
		local text = table.concat(vim.fn.readfile(session.path), "\n")
		H.eq(true, text:find("img.bin", 1, true) ~= nil, text)
		H.eq(nil, text:find("```lua", 1, true), text)
	end, function(repo)
		repo:write("img.bin", "a\0b")
		repo:commit("bin")
	end)
end)

H.test("an unmatched anchor of a cache entry shows in the outline", function()
	review(function(session)
		in_code(session)
		for _ = 1, 20 do
			press("]h")
		end
		H.eq(true, outline_text(session):find("1 anchor unmatched", 1, true) ~= nil, outline_text(session))
	end, function(repo)
		local git = require("insight.git")
		local unit = assert(git.resolve(repo.c3, repo.dir)).units[1]
		git.hunks(unit, repo.dir)
		local wt = require("insight.walkthrough")
		wt.save_cache(wt.cache_path(unit, repo.dir), {
			base = unit.base,
			head = unit.head,
			steps = { { title = "S", hunks = { { at = "nope.lua:5" } } } },
		})
	end)
end)
