local H = require("tests.helpers")

local function read(path)
	return table.concat(vim.fn.readfile(path), "\n")
end

H.test("trivial spec passes", function()
	H.eq(2, 1 + 1)
end)

H.test("repo builder makes a git repo with commits", function()
	local repo = H.repo()
	repo:write("f.txt", "one\n")
	local sha = repo:commit("first")
	H.eq(sha, repo:git("rev-parse", "HEAD"))
	H.eq(false, vim.startswith(repo.dir, H.root), "repo is outside the plugin dir")
end)

H.test("fake agent saves stdin and prints the fixture", function()
	local dir = vim.fn.tempname()
	vim.fn.mkdir(dir, "p")
	vim.fn.writefile({ "fixture out" }, dir .. "/out")
	local result = vim.system({ H.fake_agent }, {
		stdin = "the prompt",
		text = true,
		env = { FAKE_AGENT_STDIN = dir .. "/in", FAKE_AGENT_OUT = dir .. "/out" },
	}):wait()
	H.eq(0, result.code)
	H.eq("fixture out\n", result.stdout)
	H.eq("the prompt", read(dir .. "/in"))
end)

H.test("gh shim serves PR json", function()
	local file = vim.fn.tempname()
	vim.fn.writefile({ '{"title":"T"}' }, file)
	local result = vim.system({ "gh", "pr", "view", "7" }, { text = true, env = { GH_PR_JSON = file } }):wait()
	H.eq('{"title":"T"}\n', result.stdout)
end)

H.test("a failing spec makes the runner exit non-zero", function()
	local spec = vim.fn.tempname() .. "_spec.lua"
	vim.fn.writefile(
		{ 'local H = require("tests.helpers")', 'H.test("boom", function() assert(false, "boom") end)' },
		spec
	)
	local result = vim.system(
		{ vim.v.progpath, "--headless", "-u", "NONE", "-l", H.root .. "/tests/run.lua", spec },
		{ text = true }
	):wait()
	H.eq(true, result.code ~= 0)
	H.eq(true, (result.stdout .. result.stderr):find("FAIL boom", 1, true) ~= nil)
end)
