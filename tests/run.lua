local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.rtp:prepend(root)
package.path = root .. "/?.lua;" .. package.path

local function isolate_from_user_git_config_and_path_tools()
	vim.env.GIT_CONFIG_GLOBAL = "/dev/null"
	vim.env.GIT_CONFIG_NOSYSTEM = "1"
	vim.env.PATH = root .. "/tests/bin:" .. vim.env.PATH
end

isolate_from_user_git_config_and_path_tools()

local H = require("tests.helpers")
require("insight").setup({ agent = { H.missing_agent } })

local function spec_files()
	local name = arg[1]
	if not name then
		return vim.fn.sort(vim.fn.glob(root .. "/tests/*_spec.lua", false, true))
	end
	if name:find("/", 1, true) or name:match("%.lua$") then
		return { name }
	end
	return { root .. "/tests/" .. name .. "_spec.lua" }
end

local total, failed = 0, 0
local function fail(label, err)
	failed = failed + 1
	print("FAIL " .. label .. "\n" .. tostring(err))
end

for _, file in ipairs(spec_files()) do
	H.tests = {}
	local ok, err = xpcall(dofile, debug.traceback, file)
	if not ok then
		fail(file, err)
	end
	for _, test in ipairs(H.tests) do
		total = total + 1
		local passed, test_error = xpcall(test.fn, debug.traceback)
		if passed then
			print("ok   " .. test.name)
		else
			fail(test.name, test_error)
		end
	end
end

print(("%d tests, %d failed"):format(total, failed))
os.exit(failed > 0 and 1 or 0)
