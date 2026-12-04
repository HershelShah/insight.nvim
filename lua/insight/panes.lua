local git = require("insight.git")
local render = require("insight.render")
local review = require("insight.review")

local M = {}

function M.current_position(session)
	return session.entries[session.entry_index]
end

local function set_lines(buf, lines)
	vim.bo[buf].modifiable = true
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	vim.bo[buf].modifiable = false
end

local function reviewed_count(session, step)
	local reviewed_hunks = 0
	for _, entry in ipairs(step.hunks) do
		reviewed_hunks = reviewed_hunks + (session.reviewed[entry.hunk.key] and 1 or 0)
	end
	return reviewed_hunks
end

function M.reviewed_total(session)
	local reviewed_hunks = 0
	for _, walk in ipairs(session.walks) do
		for _, step in ipairs(walk.steps) do
			reviewed_hunks = reviewed_hunks + reviewed_count(session, step)
		end
	end
	return reviewed_hunks
end

function M.file_hunks(unit, file)
	return vim.tbl_filter(function(hunk)
		return hunk.file == file
	end, unit.hunks)
end

function M.outline(session)
	local position = M.current_position(session)
	local lines, rows, cursor_row = {}, {}, 1
	local function add(text, entry_index)
		lines[#lines + 1] = text
		rows[#lines] = entry_index
		if entry_index == session.entry_index then
			cursor_row = #lines
		end
	end
	local multiple_units = #session.units > 1
	add(session.target.title .. (#session.target.units > 1 and ("  %d commits"):format(#session.target.units) or ""))
	add(("reviewed %d/%d"):format(M.reviewed_total(session), session.total))
	local stale = session.walks[position.unit_index].stale
	if stale then
		add("STALE: " .. stale)
	end
	local indent = multiple_units and "  " or ""
	for unit_index, unit in ipairs(session.units) do
		if multiple_units then
			add(
				("%s %d/%d %s"):format(
					unit_index == position.unit_index and "▾" or "▸",
					unit_index,
					#session.units,
					unit.title
				),
				session.starts[unit_index .. ":1"]
			)
		end
		for step_index, step in ipairs(unit_index == position.unit_index and session.walks[unit_index].steps or {}) do
			local first = session.starts[unit_index .. ":" .. step_index]
			local label = step.kind == "overview" and "Overview"
				or step.kind == "other" and "Other changes"
				or ("%d %s"):format(step_index - 1, step.title)
			local hunk_total = #step.hunks
			local reviewed_hunks = reviewed_count(session, step)
			local step_done = hunk_total > 0 and reviewed_hunks == hunk_total
			local mark = step_done and "✓" or (step_index == position.step_index and "▸" or " ")
			add(
				("%s%s %s%s"):format(
					indent,
					mark,
					label,
					hunk_total > 0 and ("  %d/%d"):format(reviewed_hunks, hunk_total) or ""
				),
				first
			)
			if step_index == position.step_index then
				for hunk_index, entry in ipairs(step.hunks) do
					local hunk_mark = session.reviewed[entry.hunk.key] and "✓"
						or (hunk_index == position.hunk_index and "▸" or " ")
					local text = ("%s    %s %s:%d"):format(
						indent,
						hunk_mark,
						entry.hunk.file,
						render.line_of(entry.hunk)
					)
					add(text, first + hunk_index - 1)
				end
			end
		end
	end
	session.rows = rows
	set_lines(session.outline_buf, lines)
	vim.api.nvim_win_set_cursor(session.outline_win, { cursor_row, 0 })
end

function M.context(session)
	local position = M.current_position(session)
	local step, hunk = position.step, position.hunk
	local unit = session.units[position.unit_index]
	local title = step.kind == "overview" and "Overview"
		or ("Step %d/%d %s"):format(position.step_index - 1, #session.walks[position.unit_index].steps - 1, step.title)
	local lines =
		{ "## " .. title .. (unit.head ~= git.WORKTREE and ("  (commit %s)"):format(unit.head:sub(1, 7)) or "") }
	if step.why ~= "" then
		vim.list_extend(lines, vim.split(step.why, "\n", { plain = true }))
	end
	if position.entry and position.entry.note then
		vim.list_extend(lines, { "", "**Hunk:** " .. position.entry.note })
	end
	for _, related in ipairs(step.related) do
		lines[#lines + 1] = ("→ %s:%d%s"):format(
			related.path,
			related.line or 1,
			related.note and ("  " .. related.note) or ""
		)
	end
	local sections, review_lines = review.read(session.path)
	local outdated = {}
	for _, section in ipairs(sections) do
		if hunk and section.key == hunk.key then
			lines[#lines + 1] = ""
			vim.list_extend(lines, vim.list_slice(review_lines, section.first, section.last))
		elseif step.kind == "overview" and not session.index[section.key] then
			outdated[#outdated + 1] = review_lines[section.first]
		end
	end
	if #outdated > 0 then
		vim.list_extend(lines, { "", "### Outdated" })
		vim.list_extend(lines, outdated)
	end
	if hunk and session.open_questions[hunk.key] then
		lines[#lines + 1] = "**A:** (waiting...)"
	end
	set_lines(session.context_buf, lines)
	vim.api.nvim_win_set_cursor(session.context_win, { 1, 0 })
end

function M.winbar(session)
	local position = M.current_position(session)
	local hunk = position.hunk
	local parts = { hunk and hunk.file or "Overview" }
	if #session.units > 1 then
		parts[#parts + 1] = ("c%d/%d"):format(position.unit_index, #session.units)
	end
	parts[#parts + 1] = ("step %d/%d"):format(position.step_index - 1, #session.walks[position.unit_index].steps - 1)
	if position.hunk_number then
		parts[#parts + 1] = ("hunk %d/%d"):format(position.hunk_number, session.total)
	end
	local text = table.concat(parts, " · ")
	if hunk and not hunk.binary then
		text = text
			.. "  ["
			.. (session.kind == "real" and "real" or (
				session.deleted and session.units[position.unit_index].base or session.units[position.unit_index].head
			):sub(1, 7) .. ", read-only")
			.. "]"
	end
	vim.wo[session.code_win].winbar = text:gsub("%%", "%%%%")
end

function M.marks(session)
	local position = M.current_position(session)
	local hunk = position.hunk
	if hunk.binary then
		return
	end
	local notes = {}
	for _, step in ipairs(session.walks[position.unit_index].steps) do
		for _, entry in ipairs(step.hunks) do
			notes[entry.hunk.key] = entry.note
		end
	end
	local opts = {
		current = hunk,
		reviewed = session.reviewed,
		notes = notes,
		counts = review.counts(session.path),
		deleted = session.deleted,
	}
	render.draw(session.code_buf, M.file_hunks(session.units[position.unit_index], hunk.file), opts)
end

return M
