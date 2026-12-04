local git = require("insight.git")

local M = {}

local HEADER = "^### %[(%a+)%] (.-):(%d+)%-(%d+) h:(%x+)"
local TYPES =
	"Types: issue = must fix. suggestion = proposed change. note = FYI. question = answered below, no action unless stated."

function M.dir(root, slug)
	return git.insight_dir(root) .. "/" .. slug
end

function M.load_state(dir)
	local ok, lines = pcall(vim.fn.readfile, dir .. "/state.json")
	local decoded, state = pcall(vim.json.decode, ok and table.concat(lines, "\n") or "")
	state = decoded and type(state) == "table" and state or {}
	return { reviewed = type(state.reviewed) == "table" and state.reviewed or {}, squash = state.squash == true }
end

function M.save_state(dir, reviewed, squash)
	vim.fn.mkdir(dir, "p")
	local path = dir .. "/state.json"
	vim.fn.writefile({ vim.json.encode({ reviewed = reviewed, squash = squash }) }, path .. ".tmp")
	vim.uv.fs_rename(path .. ".tmp", path)
end

local function loaded_buf(path)
	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		if vim.api.nvim_buf_is_loaded(buf) and vim.api.nvim_buf_get_name(buf) == path then
			return buf
		end
	end
end

local function read_lines(path, buf)
	if buf then
		return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
	end
	return vim.uv.fs_stat(path) and vim.fn.readfile(path) or {}
end

local function reload_unmodified_buffer_from_disk(buf)
	if buf and not vim.bo[buf].modified then
		vim.cmd.checktime(buf)
	end
end

local function edit_review_file(path, compute_insert, leave_buffer_unsaved)
	local buf = loaded_buf(path)
	reload_unmodified_buffer_from_disk(buf)
	local lines = read_lines(path, buf)
	local empty = #lines <= 1 and (lines[1] or "") == ""
	if empty then
		lines = {}
	end
	local row, new = compute_insert(lines)
	if not row then
		return
	end
	vim.fn.mkdir(vim.fs.dirname(path), "p")
	if not buf then
		local all = vim.list_slice(lines, 1, row)
		vim.list_extend(all, new)
		return vim.fn.writefile(vim.list_extend(all, lines, row + 1), path)
	end
	local was_unmodified = not vim.bo[buf].modified
	vim.api.nvim_buf_set_lines(buf, row, empty and -1 or row, false, new)
	if was_unmodified and not leave_buffer_unsaved then
		vim.api.nvim_buf_call(buf, function()
			vim.cmd("silent write")
		end)
	end
end

local function last_non_blank_row(lines, first, limit)
	local last = limit
	while last > first and lines[last] == "" do
		last = last - 1
	end
	return last
end

local function parse(lines)
	local sections = {}
	for row, text in ipairs(lines) do
		local kind, file, l1, l2, key = text:match(HEADER)
		if kind then
			sections[#sections + 1] =
				{ kind = kind, file = file, l1 = tonumber(l1), l2 = tonumber(l2), key = key, first = row }
		end
	end
	for index, section in ipairs(sections) do
		local next_section = sections[index + 1]
		section.last = last_non_blank_row(lines, section.first, (next_section and next_section.first or #lines + 1) - 1)
	end
	return sections
end

function M.read(path)
	local lines = read_lines(path, loaded_buf(path))
	return parse(lines), lines
end

local function append(lines, title, kind, at, rev, body)
	local new = {}
	if #lines == 0 then
		new = { title, TYPES, "" }
	elseif lines[#lines] ~= "" then
		new[1] = ""
	end
	new[#new + 1] = ("### [%s] %s:%d-%d h:%s @%s"):format(kind, at.file, at.l1, at.l2, at.key, rev)
	return #lines, vim.list_extend(new, body)
end

local function fence_longer_than_backticks_in(quote)
	local longest = 2
	for _, text in ipairs(quote) do
		for run in text:gmatch("`+") do
			longest = math.max(longest, #run)
		end
	end
	return ("`"):rep(longest + 1)
end

function M.add_comment(path, title, at, rev, quote, filetype)
	local code_fence = fence_longer_than_backticks_in(quote)
	local body = vim.list_extend(vim.list_extend({ code_fence .. filetype }, quote), { code_fence, "" })
	local row
	edit_review_file(path, function(lines)
		local at_row, new = append(lines, title, "note", at, rev, body)
		row = at_row + #new
		return at_row, new
	end, true)
	return row
end

function M.counts(path)
	local counts = {}
	local sections, lines = M.read(path)
	for _, section in ipairs(sections) do
		local hunk_counts = counts[section.key] or { c = 0, q = 0 }
		counts[section.key] = hunk_counts
		if section.kind ~= "question" then
			hunk_counts.c = hunk_counts.c + 1
		else
			for row = section.first + 1, section.last do
				hunk_counts.q = hunk_counts.q + (lines[row]:find("^%*%*Q:%*%*") and 1 or 0)
			end
		end
	end
	return counts
end

return M
