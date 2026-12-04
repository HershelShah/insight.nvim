if vim.g.loaded_insight then
	return
end
vim.g.loaded_insight = 1

vim.api.nvim_create_user_command("Insight", function(command)
	require("insight").open(command.args)
end, {
	nargs = "*",
	complete = function(lead)
		return require("insight").complete(lead)
	end,
})
