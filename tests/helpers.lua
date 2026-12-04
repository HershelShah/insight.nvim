local H = { tests = {} }

H.root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
H.fake_agent = H.root .. "/tests/fake_agent.sh"
H.missing_agent = "insight-no-such-agent"

function H.test(name, body)
	table.insert(H.tests, { name = name, fn = body })
end

function H.eq(expected, actual, msg)
	if not vim.deep_equal(expected, actual) then
		error(
			("%sexpected %s\ngot      %s"):format(
				msg and (msg .. ": ") or "",
				vim.inspect(expected),
				vim.inspect(actual)
			),
			2
		)
	end
end

local Repo = {}
Repo.__index = Repo

function Repo:git(...)
	local result = vim.system(vim.list_extend({ "git" }, { ... }), { cwd = self.dir, text = true }):wait()
	assert(result.code == 0, ("git %s: %s"):format(table.concat({ ... }, " "), result.stderr))
	return vim.trim(result.stdout)
end

function Repo:write(path, text)
	local full = self.dir .. "/" .. path
	vim.fn.mkdir(vim.fs.dirname(full), "p")
	local file = assert(io.open(full, "wb"))
	file:write(text)
	file:close()
end

function Repo:commit(message)
	self:git("add", "-A")
	self:git("commit", "-q", "-m", message)
	return self:git("rev-parse", "HEAD")
end

function H.repo()
	local self = setmetatable({ dir = vim.fn.tempname() }, Repo)
	vim.fn.mkdir(self.dir, "p")
	self:git("init", "-q", "-b", "main")
	self:git("config", "user.name", "Test")
	self:git("config", "user.email", "test@example.com")
	self:git("config", "commit.gpgsign", "false")
	return self
end

local function write_initial_files(repo, top)
	repo:write("a.lua", top .. "l1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\n")
	repo:write("old.txt", "alpha\nbeta\ngamma\ndelta\n")
	repo:write("nonl.txt", "x\ny")
	repo:write("gone.txt", "g1\ng2\n")
end

local function commit_added_line_deleted_line_rename_with_edit_and_edit_without_final_newline(repo, top, added)
	repo:write("a.lua", top .. "l1\nl2\n" .. added .. "\nl3\nl4\nl5\nl7\nl8\n")
	repo:git("mv", "old.txt", "new.txt")
	repo:write("new.txt", "alpha\nBETA\ngamma\ndelta\n")
	repo:write("nonl.txt", "x\nz")
	return repo:commit("c2 main change\n\nbody of c2")
end

local function commit_line_edit_and_file_deletion(repo, top, added)
	repo:write("a.lua", top .. "l1\nl2\n" .. added .. "\nl3\nl4\nl5\nl7\nL8\n")
	vim.fn.delete(repo.dir .. "/gone.txt")
	return repo:commit("c3 small edit")
end

local function push_to_bare_origin_with_pull_request_seven(repo)
	local origin = vim.fn.tempname()
	vim.fn.mkdir(origin, "p")
	vim.system({ "git", "init", "-q", "--bare", origin }):wait()
	repo:git("remote", "add", "origin", origin)
	repo:git("push", "-q", "origin", "main")
	repo:git("push", "-q", "origin", "feat:refs/pull/7/head")
	repo:git("remote", "set-head", "origin", "main")
end

function H.fixture(opts)
	opts = opts or {}
	local top, added = opts.top or "", opts.added or "NEW"
	local repo = H.repo()
	write_initial_files(repo, top)
	local c1 = repo:commit("c1 initial")
	repo:git("checkout", "-q", "-b", "feat")
	local c2 = commit_added_line_deleted_line_rename_with_edit_and_edit_without_final_newline(repo, top, added)
	local c3 = commit_line_edit_and_file_deletion(repo, top, added)
	push_to_bare_origin_with_pull_request_seven(repo)
	repo.c1, repo.c2, repo.c3 = c1, c2, c3
	return repo
end

function H.with_agent(env, opts, body)
	local insight = require("insight")
	insight.setup(vim.tbl_extend("force", { agent = { H.fake_agent } }, opts or {}))
	for name, value in pairs(env) do
		vim.env[name] = value
	end
	local ok, err = xpcall(body, debug.traceback)
	insight.setup({ agent = { H.missing_agent }, max_prompt_lines = 1500 })
	for name in pairs(env) do
		vim.env[name] = nil
	end
	if not ok then
		error(err, 0)
	end
end

function H.review(body, setup, arg)
	local repo = H.fixture()
	if setup then
		setup(repo)
	end
	vim.fn.chdir(repo.dir)
	require("insight").open(arg or "")
	local view = require("insight.view")
	local ok, err = xpcall(body, debug.traceback, view.session, repo)
	require("insight").close()
	if not ok then
		error(err, 0)
	end
end

function H.tmpfile(text)
	local path = vim.fn.tempname()
	vim.fn.writefile(vim.split(text, "\n", { plain = true }), path)
	return path
end

function H.notices(body)
	local seen, real_notify = {}, vim.notify
	vim.notify = function(msg)
		seen[#seen + 1] = msg
	end
	local ok, err = xpcall(body, debug.traceback, seen)
	vim.notify = real_notify
	if not ok then
		error(err, 0)
	end
	return seen
end

function H.press(keys)
	vim.api.nvim_feedkeys(vim.keycode(keys), "x", false)
end

function H.wait(condition, msg)
	H.eq(true, vim.wait(5000, condition, 20), msg or "timed out")
end

local function buffer_text(buf)
	return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
end

function H.outline_text(session)
	return buffer_text(session.outline_buf)
end

function H.context_text(session)
	return buffer_text(session.context_buf)
end

function H.key_of(session)
	local position = session.entries[session.entry_index]
	return session.walks[position.unit_index].steps[position.step_index].hunks[position.hunk_index].hunk.key
end

function H.mark_texts(buf)
	local texts = {}
	for _, extmark in
		ipairs(vim.api.nvim_buf_get_extmarks(buf, require("insight.render").ns, 0, -1, { details = true }))
	do
		for _, chunk in ipairs(extmark[4].virt_text or {}) do
			texts[#texts + 1] = chunk[1]
		end
	end
	return table.concat(texts)
end

function H.cache_files(repo)
	return vim.fn.glob(require("insight.git").insight_dir(repo.dir) .. "/cache/*.json", false, true)
end

vim.g.mapleader = ","

return H
