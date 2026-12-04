local H = require("tests.helpers")

H.test(":Insight agent-doc opens the convention in a buffer", function()
	local tabs = #vim.api.nvim_list_tabpages()
	require("insight").open("agent-doc")
	H.eq(tabs + 1, #vim.api.nvim_list_tabpages())
	H.eq("insight-agent.md", vim.fn.expand("%:t"))
	H.eq(true, vim.api.nvim_buf_get_lines(0, 0, -1, false)[1]:find("walkthrough", 1, true) ~= nil)
	vim.cmd("tabclose!")
end)

H.test("agent-doc is offered by completion", function()
	H.eq({ "agent-doc" }, require("insight").complete("ag"))
end)

H.test(":checkhealth insight reports git and the agent command", function()
	local insight = require("insight")
	local saved = insight.config
	insight.setup({ agent = { "no-such-agent-binary" } })
	vim.cmd("checkhealth insight")
	local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
	H.eq(true, text:find("git found", 1, true) ~= nil)
	H.eq(true, text:find("agent command not found: no-such-agent-binary", 1, true) ~= nil)
	insight.config = saved
	vim.cmd("bwipeout!")
end)
