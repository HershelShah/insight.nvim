local H = { tests = {} }

H.root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")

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

return H
