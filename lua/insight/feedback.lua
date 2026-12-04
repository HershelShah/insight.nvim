local git = require("insight.git")
local render = require("insight.render")
local review = require("insight.review")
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
	return win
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

return M
