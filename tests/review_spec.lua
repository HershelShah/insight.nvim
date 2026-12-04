local H = require("tests.helpers")
local insight = require("insight")
local view = require("insight.view")
local render = require("insight.render")

local press = H.press
local wait = H.wait
local context_text = H.context_text
local key_of = H.key_of
local mark_texts = H.mark_texts

local function on_hunk(session)
	vim.api.nvim_set_current_win(session.code_win)
	press("]h")
end

local function lines_of(path)
	return vim.fn.readfile(path)
end

local function text_of(path)
	return table.concat(lines_of(path), "\n")
end

H.test("<leader>ic appends a section with the quoted lines and the count shows after :w", function()
	H.review(function(session)
		on_hunk(session)
		local key = key_of(session)
		press(",ic")
		vim.cmd.stopinsert()
		local buf = vim.api.nvim_get_current_buf()
		H.eq(session.path, vim.api.nvim_buf_get_name(buf))
		local want = {
			"# Review: origin/HEAD..HEAD (2 commits)",
			"Types: issue = must fix. suggestion = proposed change. note = FYI. question = answered below, no action unless stated.",
			"",
			("### [note] a.lua:3-3 h:%s @%s"):format(key, session.units[1].head:sub(1, 7)),
			"```lua",
			"NEW",
			"```",
			"",
		}
		H.eq(want, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
		H.eq(#want, vim.api.nvim_win_get_cursor(0)[1])
		vim.api.nvim_buf_set_lines(buf, #want - 1, -1, false, { "Needs a comment." })
		vim.cmd.write()
		H.eq(true, mark_texts(session.code_buf):find(" C1", 1, true) ~= nil, mark_texts(session.code_buf))
		H.eq(true, context_text(session):find("Needs a comment.", 1, true) ~= nil, context_text(session))
		H.eq("Needs a comment.", lines_of(session.path)[#want])
	end)
end)

H.test("a visual <leader>ic quotes the selected lines with a longer fence", function()
	H.review(function(session)
		on_hunk(session)
		vim.cmd("normal! Vjj")
		press(",ic")
		vim.cmd.stopinsert()
		local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
		H.eq(true, vim.startswith(lines[4], "### [note] b.md:1-3 h:"), lines[4])
		H.eq({ "````", "keep", "```", "code", "````", "" }, vim.list_slice(lines, 5, #lines))
	end, function(repo)
		repo:write("b.md", "keep\n```\ncode\n```\n")
		repo:commit("fence")
	end, "HEAD")
end)

H.test("<leader>ir persists across close and reopen", function()
	H.review(function(session, repo)
		on_hunk(session)
		local key = key_of(session)
		press(",ir")
		H.eq(true, session.reviewed[key])
		insight.close()
		insight.open("")
		session = view.session
		H.eq(true, session.reviewed[key])
		H.eq(
			true,
			table
				.concat(vim.api.nvim_buf_get_lines(session.outline_buf, 0, -1, false), "\n")
				:find("reviewed 1/6", 1, true) ~= nil
		)
		vim.api.nvim_set_current_win(session.outline_win)
		press("s")
		insight.close()
		insight.open("")
		H.eq(1, #view.session.units, "the squash flag persists")
	end)
end)

H.test("sections of a hunk that no longer exists are listed as outdated in the Overview", function()
	H.review(function(session)
		vim.fn.mkdir(vim.fs.dirname(session.path), "p")
		vim.fn.writefile(
			{ "# Review", "", "### [issue] gone.lua:1-1 h:0123456789ab @abc1234", "```", "x", "```", "Stale." },
			session.path
		)
		insight.close()
		insight.open("")
		H.eq(
			true,
			context_text(view.session):find("### Outdated\n### [issue] gone.lua:1-1", 1, true) ~= nil,
			context_text(view.session)
		)
	end)
end)
