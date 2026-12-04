local git = require("insight.git")
local view = require("insight.view")

local M = {}

M.config = { agent = { "claude", "-p" }, max_prompt_lines = 1500 }

function M.setup(opts)
	M.config = vim.tbl_extend("force", M.config, opts or {})
end

local function toplevel()
	local output = git.run({ "rev-parse", "--show-toplevel" }, vim.fn.getcwd())
	return output and vim.trim(output)
end

function M.open(arg)
	if vim.trim(arg or "") == "agent-doc" then
		return vim.cmd.tabedit(vim.fn.fnameescape(vim.api.nvim_get_runtime_file("doc/insight-agent.md", false)[1]))
	end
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

function M.complete(lead)
	local root = toplevel()
	local refs = root and git.run({ "for-each-ref", "--format=%(refname:short)" }, root) or ""
	local words = vim.list_extend({ "pr", "agent-doc" }, vim.split(refs, "\n", { trimempty = true }))
	return vim.tbl_filter(function(word)
		return vim.startswith(word, lead)
	end, words)
end

return M
