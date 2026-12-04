local git = require("insight.git")

local M = {}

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

return M
