local M = {}

function M.check()
	local health = vim.health
	health.start("insight")
	if vim.fn.has("nvim-0.10") == 1 then
		health.ok("Neovim 0.10 or later")
	else
		health.error("Neovim 0.10 or later is required")
	end
	if vim.fn.executable("git") == 1 then
		health.ok("git found")
	else
		health.error("git not found")
	end
	local agent = require("insight").config.agent[1]
	if vim.fn.executable(agent) == 1 then
		health.ok("agent command found: " .. agent)
	else
		health.warn(
			"agent command not found: " .. agent,
			{ "Reviews still open, in file order and without explanations." }
		)
	end
	if vim.fn.executable("gh") == 1 then
		health.ok("gh found")
	else
		health.info("gh not found. Only `:Insight pr <N>` needs it.")
	end
end

return M
