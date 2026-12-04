local H = require("tests.helpers")
local git = require("insight.git")
local render = require("insight.render")

local function unit_of(repo, arg)
	local unit = assert(git.resolve(arg, repo.dir)).units[1]
	git.hunks(unit, repo.dir)
	return unit
end

local function hunks_of(unit, file)
	return vim.tbl_filter(function(hunk)
		return hunk.file == file
	end, unit.hunks)
end

local function rows_with(buf, key, value)
	local rows = {}
	for _, extmark in ipairs(vim.api.nvim_buf_get_extmarks(buf, render.ns, 0, -1, { details = true })) do
		if extmark[4][key] ~= nil and (value == nil or extmark[4][key] == value) then
			rows[#rows + 1] = extmark[2]
		end
	end
	return rows
end

local function mark_at(buf, row, key)
	for _, extmark in ipairs(vim.api.nvim_buf_get_extmarks(buf, render.ns, { row, 0 }, { row, -1 }, { details = true })) do
		if extmark[4][key] ~= nil then
			return extmark[4]
		end
	end
end

H.test("worktree file opens as the real buffer", function()
	local repo = H.fixture()
	repo:write("a.lua", "l1\nl2\nNEW\nl3\nX\nl5\nl7\nL8\n")
	local unit = unit_of(repo, "")
	local buf, kind, deleted = render.buffer(unit, "a.lua", repo.dir)
	H.eq({ "real", false }, { kind, deleted })
	H.eq(vim.fs.normalize(repo.dir .. "/a.lua"), vim.fs.normalize(vim.api.nvim_buf_get_name(buf)))
	H.eq("", vim.bo[buf].buftype)
	render.draw(buf, hunks_of(unit, "a.lua"))
	H.eq({ 4 }, rows_with(buf, "line_hl_group", "InsightAdd"))
	local virt = mark_at(buf, 4, "virt_lines")
	H.eq("- l4", virt.virt_lines[1][1][1])
	H.eq(true, virt.virt_lines_above)
end)

H.test("an old commit opens as a read-only insight:// buffer", function()
	local repo = H.fixture()
	local unit = unit_of(repo, repo.c2)
	local buf, kind = render.buffer(unit, "a.lua", repo.dir)
	H.eq("scratch", kind)
	H.eq("insight://" .. repo.c2:sub(1, 7) .. "/a.lua", vim.api.nvim_buf_get_name(buf):match("insight://.*"))
	H.eq(false, vim.bo[buf].modifiable)
	H.eq("lua", vim.bo[buf].filetype)
	H.eq({ "l1", "l2", "NEW", "l3", "l4", "l5", "l7", "l8" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
	H.eq(buf, (render.buffer(unit, "a.lua", repo.dir)), "the scratch buffer is reused")
	render.draw(buf, hunks_of(unit, "a.lua"))
	H.eq({ 2 }, rows_with(buf, "line_hl_group", "InsightAdd"))
	local virt = mark_at(buf, 6, "virt_lines")
	H.eq({ "- l6", "InsightDelete" }, virt.virt_lines[1][1])
	H.eq(true, virt.virt_lines_above)
	H.eq({ "real" }, { (select(2, render.buffer(unit, "new.txt", repo.dir))) }, "unchanged since c2: real")
end)

H.test("a deleted file is a scratch buffer with the old lines marked", function()
	local repo = H.fixture()
	local unit = unit_of(repo, repo.c3)
	local buf, kind, deleted = render.buffer(unit, "gone.txt", repo.dir)
	H.eq({ "scratch", true }, { kind, deleted })
	H.eq({ "g1", "g2" }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
	render.draw(buf, hunks_of(unit, "gone.txt"), { deleted = true })
	H.eq({ 0, 1 }, rows_with(buf, "line_hl_group", "InsightDelete"))
end)

H.test("a deletion after the last line hangs below it", function()
	local repo = H.repo()
	repo:write("f.txt", "a\nb\nc\n")
	repo:commit("one")
	repo:write("f.txt", "a\nb\n")
	local unit = unit_of(repo, "")
	local buf = render.buffer(unit, "f.txt", repo.dir)
	render.draw(buf, unit.hunks)
	local virt = mark_at(buf, 1, "virt_lines")
	H.eq({ "- c", "InsightDelete" }, virt.virt_lines[1][1])
	H.eq(false, virt.virt_lines_above)
end)

H.test("current, reviewed, note and count marks", function()
	local repo = H.fixture()
	local unit = unit_of(repo, repo.c3)
	local hunk = hunks_of(unit, "a.lua")[1]
	local buf = render.buffer(unit, "a.lua", repo.dir)
	render.draw(buf, { hunk }, {
		current = hunk,
		reviewed = { [hunk.key] = true },
		notes = { [hunk.key] = "why" },
		counts = { [hunk.key] = { c = 2, q = 1 } },
	})
	H.eq({ 7 }, rows_with(buf, "number_hl_group", "InsightCurrent"))
	local eol = {}
	for _, extmark in ipairs(vim.api.nvim_buf_get_extmarks(buf, render.ns, 0, -1, { details = true })) do
		for _, chunk in ipairs(extmark[4].virt_text or {}) do
			eol[#eol + 1] = chunk[1]
		end
	end
	table.sort(eol)
	H.eq({ " C2", " Q1", " why", " ✓" }, eol)
end)

H.test("clear empties the namespace", function()
	local repo = H.fixture()
	local unit = unit_of(repo, repo.c3)
	local buf = render.buffer(unit, "a.lua", repo.dir)
	render.draw(buf, unit.hunks, { current = unit.hunks[1] })
	H.eq(true, #vim.api.nvim_buf_get_extmarks(buf, render.ns, 0, -1, {}) > 0)
	render.clear(buf)
	H.eq(0, #vim.api.nvim_buf_get_extmarks(buf, render.ns, 0, -1, {}))
end)
