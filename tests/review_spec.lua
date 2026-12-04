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

local function with_input(text, body)
	local real = vim.ui.input
	vim.ui.input = function(_, callback)
		callback(text)
	end
	local ok, err = xpcall(body, debug.traceback)
	vim.ui.input = real
	if not ok then
		error(err, 0)
	end
end

local function ask(session, question)
	with_input(question, function()
		press(",ia")
	end)
end

local function answered(path, text)
	return function()
		return vim.uv.fs_stat(path) ~= nil and text_of(path):find(text, 1, true) ~= nil
	end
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

H.test("<leader>ia twice on one hunk replays the first Q/A pair and review.md holds both", function()
	local stdin1, stdin2 = vim.fn.tempname(), vim.fn.tempname()
	H.review(function(session)
		on_hunk(session)
		local key = key_of(session)
		H.with_agent({ FAKE_AGENT_OUT = H.tmpfile("answer one"), FAKE_AGENT_STDIN = stdin1 }, nil, function()
			ask(session, "Why is it here?")
			H.eq(true, context_text(session):find("(waiting...)", 1, true) ~= nil, context_text(session))
			wait(answered(session.path, "**A:** answer one"))
			H.eq(true, context_text(session):find("answer one", 1, true) ~= nil, context_text(session))
			H.eq(true, mark_texts(session.code_buf):find(" Q1", 1, true) ~= nil, mark_texts(session.code_buf))
			vim.env.FAKE_AGENT_OUT = H.tmpfile("answer two")
			vim.env.FAKE_AGENT_STDIN = stdin2
			ask(session, "And later?")
			wait(answered(session.path, "**A:** answer two"))
		end)
		local first = table.concat(vim.fn.readfile(stdin1), "\n")
		local second = table.concat(vim.fn.readfile(stdin2), "\n")
		H.eq(true, first:find("Why is it here?", 1, true) ~= nil)
		H.eq(nil, first:find("answer one", 1, true))
		H.eq(true, second:find("**Q:** Why is it here?\n**A:** answer one", 1, true) ~= nil, second)
		H.eq(true, second:find("## Question\nAnd later?", 1, true) ~= nil, second)
		H.eq(true, second:find("+NEW", 1, true) ~= nil, "the hunk patch")
		local header = ("### [question] a.lua:3-3 h:%s @%s"):format(key, session.units[1].head:sub(1, 7))
		H.eq({
			header,
			"**Q:** Why is it here?",
			"**A:** answer one",
			"**Q:** And later?",
			"**A:** answer two",
		}, vim.list_slice(lines_of(session.path), 4, 8))
	end)
end)

H.test("<leader>ia in a review.md question section asks the unanswered question, even unsaved", function()
	local stdin = vim.fn.tempname()
	H.review(function(session)
		on_hunk(session)
		H.with_agent({ FAKE_AGENT_OUT = H.tmpfile("answer one"), FAKE_AGENT_STDIN = vim.fn.tempname() }, nil, function()
			ask(session, "First?")
			wait(answered(session.path, "answer one"))
			vim.env.FAKE_AGENT_OUT = H.tmpfile("long answer\nsecond line")
			vim.env.FAKE_AGENT_STDIN = stdin
			vim.api.nvim_set_current_win(session.code_win)
			press(",ic")
			vim.cmd.stopinsert()
			local buf = vim.api.nvim_get_current_buf()
			vim.api.nvim_buf_set_lines(buf, 7, 7, false, { "**Q:** A long follow-up?" })
			vim.api.nvim_win_set_cursor(0, { 7, 0 })
			press(",ia")
			wait(function()
				return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"):find("second line", 1, true)
					~= nil
			end)
			local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
			H.eq(true, text:find("**Q:** A long follow-up?\n**A:** long answer\nsecond line\n", 1, true) ~= nil, text)
			H.eq(true, vim.bo[buf].modified, "the buffer stays unsaved")
		end)
		local sent = table.concat(vim.fn.readfile(stdin), "\n")
		H.eq(true, sent:find("**Q:** First?\n**A:** answer one", 1, true) ~= nil, sent)
		H.eq(true, sent:find("## Question\nA long follow-up?", 1, true) ~= nil, sent)
	end)
end)

H.test("a failed ask keeps the question in review.md and drops the waiting marker", function()
	H.review(function(session)
		on_hunk(session)
		H.with_agent({ FAKE_AGENT_OUT = H.tmpfile("x"), FAKE_AGENT_EXIT = "2" }, nil, function()
			H.notices(function(seen)
				ask(session, "Fails?")
				wait(function()
					return #seen > 0 and session.open_questions[key_of(session)] == nil
				end)
			end)
			H.eq(true, text_of(session.path):find("**Q:** Fails?", 1, true) ~= nil)
			H.eq(nil, text_of(session.path):find("**A:**", 1, true))
			H.eq(nil, context_text(session):find("(waiting...)", 1, true))
		end)
	end)
end)

H.test("<leader>id puts the hand-back line in a register and reports the counts", function()
	H.review(function(session)
		on_hunk(session)
		press(",ir")
		vim.fn.setreg('"', "")
		local seen = H.notices(function()
			press(",id")
		end)
		H.eq("Address the review in " .. session.path, vim.fn.getreg('"'))
		H.eq(true, vim.endswith(session.path, "/review.md") and vim.startswith(session.path, "/"))
		H.eq({ "insight: 0 comments, 1/6 hunks reviewed" }, seen)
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

local function review_buf(session)
	return vim.fn.bufnr(session.path)
end

local function insight_maps(buf)
	local found = {}
	for _, message in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
		found[#found + 1] = message.desc == "insight" and message.lhs or nil
	end
	return found
end

H.test("after close the review.md buffer keeps no insight maps", function()
	local buf
	H.review(function(session)
		on_hunk(session)
		press(",ic")
		vim.cmd.stopinsert()
		buf = review_buf(session)
		H.eq(2, #insight_maps(buf), "the maps are set while the review is open")
		insight.close()
		H.eq({}, insight_maps(buf))
	end)
end)

H.test("a second ask on a hunk with an open question is refused", function()
	H.review(function(session)
		on_hunk(session)
		H.with_agent({ FAKE_AGENT_OUT = H.tmpfile("answer one"), FAKE_AGENT_SLEEP = "0.5" }, nil, function()
			ask(session, "first?")
			local seen = H.notices(function()
				ask(session, "second?")
			end)
			H.eq(1, #seen)
			H.eq(true, seen[1]:find("still waiting", 1, true) ~= nil, seen[1])
			wait(answered(session.path, "**A:** answer one"))
			H.eq(nil, text_of(session.path):find("second?", 1, true))
			vim.env.FAKE_AGENT_SLEEP = nil
			ask(session, "third?")
			wait(function()
				return text_of(session.path):find("**Q:** third?\n**A:** answer one", 1, true) ~= nil
			end)
		end)
	end)
end)

H.test("an answer that arrives while review.md is open keeps the cursor on its line", function()
	H.review(function(session)
		on_hunk(session)
		H.with_agent({ FAKE_AGENT_OUT = H.tmpfile("a1\na2\na3"), FAKE_AGENT_SLEEP = "0.5" }, nil, function()
			ask(session, "first?")
			press(",ic")
			vim.cmd.stopinsert()
			local win = vim.api.nvim_get_current_win()
			local row = vim.api.nvim_win_get_cursor(win)[1]
			local buf = vim.api.nvim_get_current_buf()
			vim.api.nvim_buf_set_lines(buf, row - 1, row, false, { "my typing" })
			wait(function()
				return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"):find("a3", 1, true) ~= nil
			end)
			local now = vim.api.nvim_win_get_cursor(win)[1]
			H.eq(row + 3, now)
			H.eq("my typing", vim.api.nvim_buf_get_lines(buf, now - 1, now, false)[1])
		end)
	end)
end)

H.test("a question that is open at close is killed, so no answer lands and no error shows", function()
	H.review(function(session)
		on_hunk(session)
		H.with_agent({ FAKE_AGENT_OUT = H.tmpfile("late answer"), FAKE_AGENT_SLEEP = "0.3" }, nil, function()
			ask(session, "first?")
			insight.close()
			vim.v.errmsg = ""
			vim.wait(500)
			H.eq("", vim.v.errmsg)
			H.eq(false, answered(session.path, "**A:** late answer")())
		end)
	end)
end)

H.test("close succeeds after review.md is unloaded by :bdelete", function()
	H.review(function(session)
		on_hunk(session)
		press(",ic")
		vim.cmd.stopinsert()
		vim.cmd("silent write")
		local buf = review_buf(session)
		vim.cmd.bdelete({ args = { tostring(buf) } })
		local ok, err = pcall(insight.close)
		H.eq(true, ok, err)
		H.eq(nil, view.session)
		H.eq(1, #vim.api.nvim_list_tabpages())
		H.eq(false, vim.api.nvim_win_is_valid(session.code_win))
	end)
end)

H.test("a visual <leader>ia sends the selected lines and records the range", function()
	local stdin = vim.fn.tempname()
	H.review(function(session)
		on_hunk(session)
		H.with_agent({ FAKE_AGENT_OUT = H.tmpfile("answer"), FAKE_AGENT_STDIN = stdin }, nil, function()
			vim.cmd("normal! Vj")
			with_input("About these?", function()
				press(",ia")
			end)
			wait(answered(session.path, "**A:** answer"))
		end)
		local sent = table.concat(vim.fn.readfile(stdin), "\n")
		H.eq(true, sent:find("## Selected lines\nNEW\nl3\n", 1, true) ~= nil, sent)
		H.eq(true, text_of(session.path):find("### [question] a.lua:3-4 h:", 1, true) ~= nil, text_of(session.path))
	end)
end)
