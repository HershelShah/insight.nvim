local git = require("insight.git")
local render = require("insight.render")
local review = require("insight.review")
local agent = require("insight.agent")
local panes = require("insight.panes")

local M = {}

function M.redraw(session)
	panes.context(session)
	if session.entries[session.entry_index].hunk then
		panes.marks(session)
	end
end

local function review_title(session)
	local unit_count = #session.target.units
	return ("# Review: %s%s"):format(
		session.target.title,
		unit_count > 1 and (" (%d commits)"):format(unit_count) or ""
	)
end

local function revision_label(unit)
	return unit.head == git.WORKTREE and "worktree" or unit.head:sub(1, 7)
end

local function section_position(hunk, range)
	return {
		file = hunk.file,
		l1 = range and range[1] or render.line_of(hunk),
		l2 = range and range[2] or render.last_of(hunk),
		key = hunk.key,
	}
end

local function current_hunk(session)
	local entry = session.entries[session.entry_index]
	if not entry.hunk then
		vim.notify("insight: no hunk here")
	end
	return entry.hunk, entry
end

local function question_waiting(session, key)
	if session.open_questions[key] then
		vim.notify("insight: a question on this hunk is still waiting")
	end
	return session.open_questions[key]
end

local function send_question(session, key, range)
	local thread, question = review.pending(session.path, key)
	local entry = session.entries[session.index[key]]
	if question_waiting(session, key) then
		return
	end
	if not (question and entry) then
		return vim.notify("insight: no unanswered question for a hunk of this review")
	end
	local hunk = entry.hunk
	local context, selection = {}, nil
	if not hunk.binary then
		local buf = render.buffer(session.units[entry.unit_index], hunk.file, session.root)
		local last = vim.api.nvim_buf_line_count(buf)
		context = vim.api.nvim_buf_get_lines(
			buf,
			math.max(render.line_of(hunk) - 21, 0),
			math.min(render.last_of(hunk) + 20, last),
			false
		)
		selection = range and vim.api.nvim_buf_get_lines(buf, range[1] - 1, range[2], false)
	end
	session.open_questions[key] = true
	M.redraw(session)
	agent.ask({
		root = session.root,
		summary = session.walks[entry.unit_index].summary,
		step = entry.step,
		hunk = hunk,
		context = context,
		selection = selection,
		thread = thread,
		question = question,
	}, function(answer)
		session.open_questions[key] = nil
		if answer and not review.add_answer(session.path, key, answer) then
			vim.notify("insight: the question section is gone, the answer is dropped", vim.log.levels.WARN)
		end
		if require("insight.view").session == session then
			M.redraw(session)
		end
	end)
end

local function ask_in_review(session)
	local row = vim.api.nvim_win_get_cursor(0)[1]
	local at
	for _, section in ipairs((review.read(session.path))) do
		at = section.first <= row and section or at
	end
	if at and at.kind == "question" then
		send_question(session, at.key)
	else
		vim.notify("insight: put the cursor in a question section")
	end
end

function M.hand_back(session)
	local line, comments = review.handback(session.path)
	pcall(vim.fn.setreg, "+", line)
	vim.fn.setreg('"', line)
	vim.notify(
		("insight: %d comments, %d/%d hunks reviewed"):format(comments, panes.reviewed_total(session), session.total)
	)
end

local REVIEW_KEYS = { ["<leader>ia"] = ask_in_review, ["<leader>id"] = M.hand_back }

local function open_review(session)
	vim.fn.mkdir(vim.fs.dirname(session.path), "p")
	local win
	for _, tab_win in ipairs(vim.api.nvim_tabpage_list_wins(session.tab)) do
		if vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(tab_win)) == session.path then
			win = tab_win
		end
	end
	if not win then
		vim.api.nvim_set_current_win(session.context_win)
		vim.cmd("aboveleft split " .. vim.fn.fnameescape(session.path))
		win = vim.api.nvim_get_current_win()
	end
	vim.api.nvim_set_current_win(win)
	session.review_buf = vim.api.nvim_win_get_buf(win)
	for lhs, action in pairs(REVIEW_KEYS) do
		vim.keymap.set("n", lhs, function()
			action(session)
		end, { buffer = session.review_buf, desc = "insight" })
	end
	return win
end

function M.close(session)
	local review_buf_keeps_its_maps = session.review_buf and vim.api.nvim_buf_is_loaded(session.review_buf)
	if review_buf_keeps_its_maps then
		for lhs in pairs(REVIEW_KEYS) do
			pcall(vim.keymap.del, "n", lhs, { buffer = session.review_buf })
		end
	end
end

function M.comment(session, range)
	local hunk, entry = current_hunk(session)
	if not hunk then
		return
	end
	local at = section_position(hunk, range)
	local quote = hunk.binary and {} or vim.api.nvim_buf_get_lines(session.code_buf, at.l1 - 1, at.l2, false)
	local win = open_review(session)
	local filetype = hunk.binary and "" or vim.bo[session.code_buf].filetype
	local row = review.add_comment(
		session.path,
		review_title(session),
		at,
		revision_label(session.units[entry.unit_index]),
		quote,
		filetype
	)
	vim.api.nvim_win_set_cursor(win, { row, 0 })
	M.redraw(session)
	vim.cmd.startinsert()
end

function M.ask(session, range)
	local hunk, entry = current_hunk(session)
	if not hunk or question_waiting(session, hunk.key) then
		return
	end
	vim.ui.input({ prompt = "Ask the agent: " }, function(text)
		if text and text ~= "" then
			review.add_question(
				session.path,
				review_title(session),
				section_position(hunk, range),
				revision_label(session.units[entry.unit_index]),
				text
			)
			send_question(session, hunk.key, range)
		end
	end)
end

return M
