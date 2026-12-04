local git = require("insight.git")
local view = require("insight.view")

local M = {}

local function toplevel()
	local output = git.run({ "rev-parse", "--show-toplevel" }, vim.fn.getcwd())
	return output and vim.trim(output)
end

function M.open(arg)
	local root = toplevel()
	if not root then
		return vim.notify("insight: not a git repository", vim.log.levels.ERROR)
	end
	local target, err = git.resolve(arg, root)
	if not target then
		return vim.notify("insight: " .. err, vim.log.levels.ERROR)
	end
	view.open(target, root)
end

function M.close()
	view.close()
end

return M
