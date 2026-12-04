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

H.test(":helptags runs without errors", function()
	local dir = vim.fn.tempname()
	vim.fn.mkdir(dir .. "/doc", "p")
	vim.fn.writefile(vim.fn.readfile(H.root .. "/doc/insight.txt"), dir .. "/doc/insight.txt")
	vim.cmd("helptags " .. vim.fn.fnameescape(dir .. "/doc"))
	H.eq(1, vim.fn.filereadable(dir .. "/doc/tags"))
	H.eq(true, table.concat(vim.fn.readfile(dir .. "/doc/tags"), "\n"):find(":Insight", 1, true) ~= nil)
end)

local function read(path)
	return table.concat(vim.fn.readfile(H.root .. "/" .. path), "\n")
end

H.test("the docs give the setup of both agents and the empty-tree base", function()
	for _, path in ipairs({ "docs/agents.md", "doc/insight.txt" }) do
		local text = read(path)
		H.eq(true, text:find('"kiro-cli", "chat", "--no-interactive"', 1, true) ~= nil, path)
		H.eq(true, text:find('"claude", "-p"', 1, true) ~= nil, path)
		H.eq(true, text:find("CLAUDE.md", 1, true) ~= nil and text:find("AGENTS.md", 1, true) ~= nil, path)
	end
	H.eq(true, read("README.md"):find('"claude", "-p"', 1, true) ~= nil)
	H.eq(true, read("README.md"):find('"kiro-cli", "chat", "--no-interactive"', 1, true) ~= nil)
	H.eq(true, read("doc/insight-agent.md"):find("4b825dc642cb6eb9a060e54bf8d69288fbee4904", 1, true) ~= nil)
end)

H.test("every relative link in the Markdown docs resolves to a file", function()
	local files =
		vim.list_extend({ "README.md", "doc/insight-agent.md" }, vim.fn.globpath(H.root, "docs/*.md", false, true))
	for _, file in ipairs(files) do
		local path = file:sub(1, 1) == "/" and file or (H.root .. "/" .. file)
		for target in table.concat(vim.fn.readfile(path), "\n"):gmatch("%]%(([^)]+)%)") do
			if not target:match("^%a+://") then
				local relative = target:gsub("#.*$", "")
				local resolved = vim.fs.normalize(
					vim.fs.dirname(path) .. "/" .. (relative == "" and vim.fs.basename(path) or relative)
				)
				H.eq(1, vim.fn.filereadable(resolved), file .. " -> " .. target)
			end
		end
	end
end)

H.test("the health check reports git and a missing agent command", function()
	local insight = require("insight")
	local saved_config, saved_health = insight.config, vim.health
	local reports = {}
	local function collect(level)
		return function(message)
			reports[#reports + 1] = level .. ": " .. message
		end
	end
	insight.setup({ agent = { "no-such-agent-binary" } })
	vim.health = {
		start = collect("start"),
		ok = collect("ok"),
		warn = collect("warn"),
		error = collect("error"),
		info = collect("info"),
	}
	local ok, err = pcall(require("insight.health").check)
	insight.config, vim.health = saved_config, saved_health
	assert(ok, err)
	H.eq(true, vim.tbl_contains(reports, "ok: git found"))
	H.eq(true, vim.tbl_contains(reports, "warn: agent command not found: no-such-agent-binary"))
end)
