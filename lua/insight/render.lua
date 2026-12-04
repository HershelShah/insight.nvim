local git = require("insight.git")

local M = {}

M.ns = vim.api.nvim_create_namespace("insight")

local scratch_buffers_by_name = {}

for group, link in pairs({
	InsightAdd = "DiffAdd",
	InsightDelete = "DiffDelete",
	InsightCurrent = "CursorLineNr",
	InsightReviewed = "DiagnosticOk",
	InsightNote = "Comment",
}) do
	vim.api.nvim_set_hl(0, group, { link = link, default = true })
end

local function line_after_pure_deletion(hunk)
	return hunk.new_start + 1
end

function M.line_of(hunk)
	return hunk.new_count > 0 and hunk.new_start or line_after_pure_deletion(hunk)
end

function M.last_of(hunk)
	return M.line_of(hunk) + math.max(hunk.new_count, 1) - 1
end

local function is_deleted(unit, file, root)
	if unit.head == git.WORKTREE then
		return not vim.uv.fs_stat(root .. "/" .. file)
	end
	return git.run({ "cat-file", "-e", unit.head .. ":" .. file }, root) == nil
end

local function delete_unloaded_buffer_that_still_holds_its_name(buf)
	if buf and vim.api.nvim_buf_is_valid(buf) then
		vim.api.nvim_buf_delete(buf, { force = true })
	end
end

local function scratch(name, rev, file, root)
	local buf = scratch_buffers_by_name[name]
	if buf and vim.api.nvim_buf_is_loaded(buf) then
		return buf
	end
	delete_unloaded_buffer_that_still_holds_its_name(buf)
	buf = vim.api.nvim_create_buf(false, true)
	local text = assert(git.run({ "show", rev .. ":" .. file }, root))
	local lines = vim.split(text, "\n", { plain = true })
	if lines[#lines] == "" then
		table.remove(lines)
	end
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	vim.api.nvim_buf_set_name(buf, name)
	vim.bo[buf].modifiable = false
	vim.bo[buf].filetype = vim.filetype.match({ filename = file }) or ""
	pcall(vim.treesitter.start, buf)
	scratch_buffers_by_name[name] = buf
	return buf
end

function M.buffer(unit, file, root)
	if is_deleted(unit, file, root) then
		return scratch("insight://" .. unit.base:sub(1, 7) .. "/" .. file, unit.base, file, root), "scratch", true
	elseif git.blob_matches(unit, file, root) then
		local buf = vim.fn.bufadd(root .. "/" .. file)
		vim.fn.bufload(buf)
		return buf, "real", false
	end
	return scratch("insight://" .. unit.head:sub(1, 7) .. "/" .. file, unit.head, file, root), "scratch", false
end

function M.wipe()
	for _, buf in pairs(scratch_buffers_by_name) do
		if vim.api.nvim_buf_is_valid(buf) then
			vim.api.nvim_buf_delete(buf, { force = true })
		end
	end
	scratch_buffers_by_name = {}
end

function M.clear(buf)
	if vim.api.nvim_buf_is_valid(buf) then
		vim.api.nvim_buf_clear_namespace(buf, M.ns, 0, -1)
	end
end

function M.draw(buf, hunks, opts)
	opts = opts or {}
	M.clear(buf)
	local last = vim.api.nvim_buf_line_count(buf)
	local function mark(row, extmark_opts)
		extmark_opts.strict = false
		vim.api.nvim_buf_set_extmark(buf, M.ns, math.min(row, last - 1), 0, extmark_opts)
	end
	if opts.deleted then
		for row = 0, last - 1 do
			mark(row, { line_hl_group = "InsightDelete" })
		end
		return
	end
	for _, hunk in ipairs(hunks) do
		local first = M.line_of(hunk)
		local final = M.last_of(hunk)
		for line = hunk.new_start, hunk.new_start + hunk.new_count - 1 do
			mark(line - 1, { line_hl_group = "InsightAdd", sign_text = "▎", sign_hl_group = "InsightAdd" })
		end
		if #hunk.removed > 0 then
			local removed_lines = vim.tbl_map(function(text)
				return { { "- " .. text, "InsightDelete" } }
			end, hunk.removed)
			local deletion_after_last_line = first > last
			mark(
				deletion_after_last_line and last - 1 or first - 1,
				{ virt_lines = removed_lines, virt_lines_above = not deletion_after_last_line }
			)
		end
		if hunk == opts.current then
			for line = first, final do
				mark(line - 1, { number_hl_group = "InsightCurrent" })
			end
		end
		if opts.reviewed and opts.reviewed[hunk.key] then
			mark(final - 1, { virt_text = { { " ✓", "InsightReviewed" } }, virt_text_pos = "eol" })
		end
		local chunks = {}
		local note, counts = opts.notes and opts.notes[hunk.key], opts.counts and opts.counts[hunk.key]
		if note then
			chunks[#chunks + 1] = { " " .. note, "InsightNote" }
		end
		if counts and counts.c > 0 then
			chunks[#chunks + 1] = { " C" .. counts.c, "InsightNote" }
		end
		if counts and counts.q > 0 then
			chunks[#chunks + 1] = { " Q" .. counts.q, "InsightNote" }
		end
		if #chunks > 0 then
			mark(first - 1, { virt_text = chunks, virt_text_pos = "eol" })
		end
	end
end

return M
